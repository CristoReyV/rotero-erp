import {
    type ApprovedFacturamaIdentity,
    FacturamaProduction,
    FiscalFailure,
    type Json,
    sha256,
    validatePayload,
    verifyXml,
} from '../_shared/facturama.ts';

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const cancelled = (status: unknown) => ['cancel', 'canceled', 'cancelled'].includes(String(status).toLowerCase());

export function isProductionRuntime(enabled: string | undefined, actual: string | undefined, approved: string | undefined) {
    return enabled === 'true' && actual === approved && Boolean(approved && /^https:\/\/[a-z]{20}\.supabase\.co$/.test(approved)) &&
        actual !== 'https://mxpmgihuheagrcowwbia.supabase.co';
}

interface Dependencies {
    origin: string;
    authenticate: (authorization: string) => Promise<string | undefined>;
    worker: (args: { tenant: string; company: string; cfdi: string; actor: string }, action: string, data?: Json) => Promise<Json>;
    credentials: (prefix: string) => { username: string; password: string };
    upload: (path: string, bytes: Uint8Array) => Promise<void>;
    fetch?: typeof fetch;
}

export function createFiscalProductionHandler(deps: Dependencies) {
    return async (req: Request) => {
        const origin = req.headers.get('origin');
        const sameOrigin = Boolean(origin && origin === deps.origin);
        const headers = {
            'Cache-Control': 'no-store',
            'Vary': 'Origin',
            ...(sameOrigin ? { 'Access-Control-Allow-Origin': deps.origin } : {}),
            'Access-Control-Allow-Methods': 'POST, OPTIONS',
            'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
        };
        const response = (data: Json, status = 200) => Response.json(data, { status, headers });
        if (origin && !sameOrigin) return response({ error: 'origin_forbidden' }, 403);
        if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers });
        if (req.method !== 'POST') return response({ error: 'method_not_allowed' }, 405);

        const authorization = req.headers.get('authorization') ?? '';
        if (!/^Bearer [A-Za-z0-9._-]+$/.test(authorization)) return response({ error: 'authentication_required' }, 401);
        let input: Json;
        try {
            const text = await req.text();
            if (text.length > 2048) return response({ error: 'request_too_large' }, 413);
            input = JSON.parse(text);
        } catch {
            return response({ error: 'invalid_action' }, 400);
        }
        if (!input || !uuid.test(input.tenant ?? '') || !uuid.test(input.company ?? '') ||
            !uuid.test(input.cfdi ?? '') || !['issue', 'cancel', 'status'].includes(input.action) ||
            Object.keys(input).some((key) => !['tenant', 'company', 'cfdi', 'action'].includes(key))) {
            return response({ error: 'invalid_action' }, 400);
        }

        let release: (() => Promise<unknown>) | undefined;
        try {
            const actor = await deps.authenticate(authorization);
            if (!actor) return response({ error: 'authentication_required' }, 401);
            const args = { tenant: input.tenant, company: input.company, cfdi: input.cfdi, actor };
            const work = async (action: string, data?: Json) => {
                const result = await deps.worker(args, action, data);
                if (result.error) throw new FiscalFailure(result.error);
                return result;
            };
            const config = await work('config', { action: input.action }), payload = config.payload;
            if (!/^FACTURAMA_PROD_[A-Z0-9]{1,24}$/.test(config.secret_prefix ?? '') ||
                !config.issuer || !payload?.Receiver || !config.expedition_place) {
                throw new FiscalFailure('fiscal_configuration_required');
            }
            const identity: ApprovedFacturamaIdentity = {
                issuer: config.issuer, receiver: payload.Receiver, expeditionPlace: config.expedition_place, series: payload.Serie,
            };
            validatePayload(payload, identity);
            const adapter = new FacturamaProduction(
                { ...deps.credentials(config.secret_prefix), environment: 'production' }, identity, deps.fetch,
            );
            const lane = await work(input.action);
            if (lane.busy || lane.status) return response(lane.busy ? { status: 'busy' } : { status: lane.status });
            if (!uuid.test(lane.lease ?? '')) throw new FiscalFailure('invalid_fiscal_lease');
            const save = (action: string, data: Json = {}) => work(action, { ...data, lease: lane.lease });
            release = () => save('release');
            let id = lane.provider_id;
            if (lane.phase === 'cancel_uncertain') {
                const proof = async () => {
                    const remote = await adapter.detail(id);
                    if (remote.Id !== id || remote.Issuer?.Rfc !== identity.issuer.Rfc ||
                        remote.Complement?.TaxStamp?.Uuid?.toLowerCase() !== lane.fiscal_uuid?.toLowerCase()) {
                        throw new FiscalFailure('fiscal_cancellation_mismatch');
                    }
                    return cancelled(remote.Status);
                };
                let confirmed = await proof();
                if (!confirmed && lane.send_remote === true) {
                    await adapter.cancelDocument(id, lane.motive, lane.replacement_uuid ?? undefined);
                    confirmed = await proof();
                }
                if (!confirmed) {
                    await release();
                    return response({ status: 'cancellation_pending' });
                }
                await save('cancelled', { uuid: lane.fiscal_uuid, provider_id: id });
                return response({ status: 'cancelled' });
            }
            if (lane.phase !== 'stamp_uncertain') throw new FiscalFailure('invalid_fiscal_lease');
            let stampedUuid: string | undefined;
            if (lane.send_remote === true) {
                const created = await adapter.create(payload);
                id = created.id;
                stampedUuid = created.uuid;
                await save('identified', { provider_id: id });
            } else if (!id) {
                id = await adapter.find(payload.Folio, payload.Date, identity.issuer.Rfc, identity.series);
                if (id) await save('identified', { provider_id: id });
            }
            if (!id) {
                await release();
                return response({ status: 'uncertain' });
            }
            const xml = await adapter.xml(id);
            const verified = verifyXml(xml, payload, stampedUuid ?? lane.fiscal_uuid ?? undefined);
            const path = `${args.tenant}/billing_cfdi/${args.cfdi}/fiscal-production/invoice.xml`;
            await deps.upload(path, xml);
            await save('verified', {
                provider_id: id, uuid: verified.uuid, stamped_at: verified.stampedAt, path,
                bytes: xml.length, sha256: await sha256(xml),
            });
            return response({ status: 'stamped' });
        } catch (cause) {
            await release?.().catch(() => undefined);
            const code = cause instanceof FiscalFailure ? cause.code : 'fiscal_service_failed';
            const safe = /^[a-z_]{1,65}$/.test(code) ? code : 'fiscal_service_failed';
            return response({ error: safe }, safe === 'fiscal_forbidden' ? 403 : release ? 503 : 409);
        }
    };
}
