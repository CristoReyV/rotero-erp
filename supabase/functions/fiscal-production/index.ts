import { createClient } from '@supabase/supabase-js';
import { FiscalFailure, sha256 } from '../_shared/facturama.ts';
import { createFiscalProductionHandler, isProductionRuntime } from './handler.ts';

Deno.serve((req) => {
    const url = Deno.env.get('SUPABASE_URL');
    const origin = Deno.env.get('FACTURAMA_PRODUCTION_APP_ORIGIN');
    const publicKey = Deno.env.get('SUPABASE_ANON_KEY');
    const serverKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    if (!isProductionRuntime(Deno.env.get('FACTURAMA_PRODUCTION_ENABLED'), url, Deno.env.get('FACTURAMA_PRODUCTION_PROJECT_URL')) ||
        !url || !origin || !publicKey || !serverKey || !/^https:\/\/[a-z0-9.-]+$/i.test(origin) || /rotero-erp-staging\.netlify\.app$/i.test(origin)) {
        return Response.json({ error: 'fiscal_production_disabled' }, { status: 503, headers: { 'Cache-Control': 'no-store' } });
    }
    const options = { auth: { persistSession: false, autoRefreshToken: false } };
    const admin = createClient(url, serverKey, options);
    return createFiscalProductionHandler({
        origin,
        authenticate: async (authorization) => {
            const user = createClient(url, publicKey, {
                ...options, global: { headers: { Authorization: authorization } },
            });
            const { data, error } = await user.auth.getUser();
            return error ? undefined : data.user?.id;
        },
        worker: async (args, action, data = {}) => {
            const result = await admin.rpc('rpc_wls_fiscal_production_work', {
                p_tenant: args.tenant, p_company: args.company, p_cfdi: args.cfdi, p_actor: args.actor,
                p_identity_issuer: url + '/auth/v1', p_action: action, p_data: data,
            });
            if (result.error) throw new FiscalFailure(result.error.code === '42501' ? 'fiscal_forbidden' : 'fiscal_store_failed');
            return result.data;
        },
        credentials: (prefix) => ({
            username: Deno.env.get(prefix + '_USER') ?? '',
            password: Deno.env.get(prefix + '_PASSWORD') ?? '',
        }),
        upload: async (path, bytes) => {
            const storage = admin.storage.from('tenant-documents');
            const { error } = await storage.upload(path, bytes, { contentType: 'application/xml', upsert: false });
            if (error) {
                const old = await storage.download(path);
                if (old.error || !old.data || await sha256(new Uint8Array(await old.data.arrayBuffer())) !== await sha256(bytes)) {
                    throw new FiscalFailure('artifact_store_failed');
                }
            }
        },
    })(req);
});
