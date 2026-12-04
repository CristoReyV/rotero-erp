import assert from 'node:assert/strict';
import test from 'node:test';
import { invoiceFromSource } from '../_shared/facturama-executor.ts';
import { canonical } from '../_shared/facturama.ts';
import { createFiscalProductionHandler, isProductionRuntime } from './handler.ts';

const base = 'https://api.facturama.mx';
const testOrigin = 'https://wls.example.test';
const tenant = '10000000-0000-4000-8000-000000000000';
const company = '20000000-0000-4000-8000-000000000000';
const original = '30000000-0000-4000-8000-000000000000';
const replacement = '31000000-0000-4000-8000-000000000000';
const complement = '32000000-0000-4000-8000-000000000000';
const uuidA = '40000000-0000-4000-8000-000000000000';
const uuidB = '41000000-0000-4000-8000-000000000000';
const uuidP = '42000000-0000-4000-8000-000000000000';
const lease = '50000000-0000-4000-8000-000000000000';
const issuer = { Rfc: 'AAA010101AAA', Name: 'EMISOR SINTÉTICO', FiscalRegime: '601' };
const receiver = { Rfc: 'BBB010101BBB', Name: 'RECEPTOR SINTÉTICO', FiscalRegime: '601', TaxZipCode: '86991' };
const date = '2026-11-30T12:00:00';
type Json = Record<string, any>;

function invoice(folio: string, prior?: string): Json {
    return {
        ...invoiceFromSource({ serie: 'QATEST', folio, currency: 'MXN', subtotal: 100, total: 116,
            fiscal_input: { concepts: [{ description: 'Transporte sintético', amount: 100 }] } }, date),
        Serie: 'E', Issuer: issuer, Receiver: { ...receiver, CfdiUse: 'G03' },
        ...(prior ? { Relations: { Type: '04', Cfdis: [{ Uuid: prior }] } } : {}),
    };
}
function payment(): Json {
    const applied = (uuid: string, partial: number, before: number, amount: number, remaining: number, taxBase: number) => ({
        Uuid: uuid, Currency: 'MXN', TaxObject: '02', PartialityNumber: partial,
        PreviousBalanceAmount: before, AmountPaid: amount, ImpSaldoInsoluto: remaining,
        Taxes: [{ Name: 'IVA', Rate: 0.16, Base: taxBase, Total: amount - taxBase, IsRetention: false }],
    });
    return {
        NameId: '14', CfdiType: 'P', Serie: 'PMT', Folio: '70', Date: date, ExpeditionPlace: '42501',
        Issuer: issuer, Receiver: { ...receiver, CfdiUse: 'CP01' },
        Complemento: { Payments: [{
            Date: date, PaymentForm: '03', Currency: 'MXN', Amount: 87,
            RelatedDocuments: [applied(uuidA, 1, 116, 58, 58, 50), applied(uuidB, 2, 29, 29, 0, 25)],
        }] },
    };
}
function fiscalXml(p: Json, uuid: string) {
    const related = p.Relations
        ? `<c:CfdiRelacionados TipoRelacion="04"><c:CfdiRelacionado UUID="${p.Relations.Cfdis[0].Uuid}"/></c:CfdiRelacionados>`
        : '';
    const pago = p.Complemento?.Payments[0];
    const applications = pago?.RelatedDocuments.map((r: Json) =>
        `<p:DoctoRelacionado IdDocumento="${r.Uuid}" MonedaDR="${r.Currency}" ObjetoImpDR="02" NumParcialidad="${r.PartialityNumber}" ImpSaldoAnt="${r.PreviousBalanceAmount}" ImpPagado="${r.AmountPaid}" ImpSaldoInsoluto="${r.ImpSaldoInsoluto}"/>`
    ).join('');
    const rep = pago
        ? `<p:Pagos xmlns:p="http://www.sat.gob.mx/Pagos20" Version="2.0"><p:Pago FechaPago="${date}" FormaDePagoP="03" MonedaP="MXN" Monto="${pago.Amount}">${applications}</p:Pago></p:Pagos>`
        : '';
    const amounts = pago ? 'Moneda="XXX" SubTotal="0" Total="0"' :
        'Moneda="MXN" MetodoPago="PPD" SubTotal="100" Total="116"';
    return `<c:Comprobante xmlns:c="http://www.sat.gob.mx/cfd/4" Version="4.0" Serie="${p.Serie}" Folio="${p.Folio}" Fecha="${p.Date}" TipoDeComprobante="${p.CfdiType}" ${amounts} Sello="fixture" Certificado="fixture">${related}<c:Emisor Rfc="${issuer.Rfc}" Nombre="${issuer.Name}"/><c:Receptor Rfc="${receiver.Rfc}" Nombre="${receiver.Name}"/><c:Complemento>${rep}<t:TimbreFiscalDigital xmlns:t="http://www.sat.gob.mx/TimbreFiscalDigital" Version="1.1" UUID="${uuid}" SelloSAT="fixture" FechaTimbrado="${date}"/></c:Complemento></c:Comprobante>`;
}

test('production transport requires the approved project, never staging or defaults', () => {
    const url = 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co';
    assert.ok(!isProductionRuntime(undefined, url, url));
    assert.ok(!isProductionRuntime('true', url, 'https://bbbbbbbbbbbbbbbbbbbb.supabase.co'));
    const staging = 'https://mxpmgihuheagrcowwbia.supabase.co';
    assert.ok(!isProductionRuntime('true', staging, staging));
    assert.ok(isProductionRuntime('true', url, url));
});

test('ambiguous issue and replacement cancellation only reconcile, with REP and private verified XML', async () => {
    const documents = [
        { cfdi: original, provider: 'provider-a', uuid: uuidA, payload: invoice('1'), phase: '', cancelled: false, identified: false },
        { cfdi: replacement, provider: 'provider-b', uuid: uuidB, payload: invoice('2', uuidA), phase: '', cancelled: false, identified: false },
        { cfdi: complement, provider: 'provider-p', uuid: uuidP, payload: payment(), phase: '', cancelled: false, identified: false },
    ];
    const files = new Map<string, Uint8Array>();
    const calls: string[] = [];
    const published = new Map<string, (typeof documents)[number]>();
    const endpoint = createFiscalProductionHandler({
        origin: testOrigin,
        authenticate: async (authorization) => authorization === 'Bearer fixture' ? 'authorized' : undefined,
        credentials: () => ({ username: 'synthetic', password: 'synthetic' }),
        upload: async (path, bytes) => { files.set(path, bytes); },
        worker: async (args, action, data = {}) => {
            if (args.company !== company) return { error: 'fiscal_forbidden' };
            const d = documents.find((doc) => doc.cfdi === args.cfdi)!;
            if (action === 'config') return { payload: d.payload, issuer, secret_prefix: 'FACTURAMA_PROD_QA', expedition_place: '42501' };
            if (action === 'identified') { assert.equal(data.provider_id, d.provider); d.identified = true; return { ok: true }; }
            if (action === 'verified') { assert.equal(data.uuid, d.uuid); d.phase = 'stamped'; return { ok: true }; }
            if (action === 'cancelled') { d.phase = 'cancelled'; return { ok: true }; }
            if (action === 'release') return { ok: true };
            let send = false;
            if (action === 'issue' && !d.phase) { d.phase = 'stamp_uncertain'; send = true; }
            if (action === 'cancel' && d.phase === 'stamped') {
                assert.equal(documents[1].phase, 'stamped');
                d.phase = 'cancel_uncertain'; send = true;
            }
            if (['stamped', 'cancelled'].includes(d.phase)) return { status: d.phase };
            return {
                lease, phase: d.phase, send_remote: send, provider_id: d.identified ? d.provider : null,
                fiscal_uuid: d.phase === 'cancel_uncertain' ? d.uuid : null,
                motive: '01', replacement_uuid: uuidB,
            };
        },
        fetch: async (input, init) => {
            const url = new URL(String(input)), method = init?.method;
            assert.equal(url.origin, base);
            assert.equal(init?.redirect, 'manual');
            calls.push(method + ' ' + url.pathname);
            if (method === 'POST') {
                const payload = JSON.parse(String(init.body));
                const d = documents.find((doc) => canonical(doc.payload) === canonical(payload))!;
                assert.ok(d && !published.has(d.provider));
                published.set(d.provider, d);
                if (d.cfdi === original) throw new Error('simulated timeout after acceptance');
                return Response.json({ Id: d.provider, Complement: { TaxStamp: { Uuid: d.uuid } } });
            }
            if (url.pathname === '/cfdi') {
                return Response.json([...published.values()].map((d) => ({ Id: d.provider })));
            }
            const d = published.get(url.pathname.split('/').at(-1)!)!;
            if (method === 'DELETE') {
                assert.equal(url.searchParams.get('motive'), '01');
                assert.equal(url.searchParams.get('uuidReplacement'), uuidB);
                d.cancelled = true;
                throw new Error('simulated timeout after confirmed cancellation');
            }
            if (url.pathname.includes('/xml/')) {
                return Response.json({ ContentEncoding: 'base64', Content: Buffer.from(fiscalXml(d.payload, d.uuid)).toString('base64') });
            }
            return Response.json({
                Id: d.provider, Folio: d.payload.Folio, Serie: d.payload.Serie, Date: date, Issuer: issuer,
                Status: d.cancelled ? 'canceled' : 'active', Complement: { TaxStamp: { Uuid: d.uuid } },
            });
        },
    });
    const action = (cfdi: string, name: string, target = company) => endpoint(new Request(testOrigin + '/fiscal', {
        method: 'POST', headers: { authorization: 'Bearer fixture', origin: testOrigin },
        body: JSON.stringify({ tenant, company: target, cfdi, action: name }),
    }));
    assert.equal((await action(original, 'issue', tenant)).status, 403);
    assert.equal(calls.length, 0);
    assert.equal((await action(original, 'issue')).status, 503);
    assert.equal((await (await action(original, 'issue')).json()).status, 'stamped');
    assert.equal((await (await action(complement, 'issue')).json()).status, 'stamped');
    assert.equal((await (await action(replacement, 'issue')).json()).status, 'stamped');
    assert.equal((await action(original, 'cancel')).status, 503);
    assert.equal((await (await action(original, 'cancel')).json()).status, 'cancelled');
    assert.equal((await (await action(original, 'status')).json()).status, 'cancelled');
    assert.equal(calls.filter((entry) => entry.startsWith('POST ')).length, 3);
    assert.equal(calls.filter((entry) => entry.startsWith('DELETE ')).length, 1);
    assert.equal(files.size, 3);
});
