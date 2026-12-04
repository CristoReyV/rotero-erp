import { supabase } from '@/lib/supabase';
import { scopedResponse } from '@/store/companyStore';

export interface IssuedIncomeContext {
    xml_file_id: string;
    revision: number;
    links: { folio: string; operation_id: string }[];
}

export interface IncomeReview {
    revision: number;
    results: IncomeFolioReview[];
}

export interface IncomeAccountingReview {
    pending: boolean;
    reason?: string;
    replacement_cfdi_id?: string;
    annex_revisions: number[];
}

export type IncomeFolioReview =
    | { folio: string; operation_id: string; status: 'ready' | 'already_linked'; reason: null }
    | { folio: string; operation_id: null; status: 'rejected'; reason: string };

const messages: Record<string, string> = {
    unauthorized: 'No tienes autorización vigente para vincular en esta empresa.',
    invoice_not_issued: 'La factura seleccionada no está emitida y vigente.',
    verified_xml_required: 'La factura no tiene un XML fiscal verificable registrado.',
    xml_integrity_mismatch: 'El archivo no coincide con el XML registrado de esta factura.',
    invalid_xml: 'El archivo debe ser un XML fiscal válido.',
    income_xml_mismatch: 'El XML no corresponde al CFDI de ingreso seleccionado.',
    income_document_required: 'La factura no tiene un documento de ingreso vigente e inequívoco.',
    single_receivable_required: 'Se necesita una sola cuenta por cobrar vigente que coincida con la factura.',
    folio_not_available: 'El folio no está disponible en la empresa seleccionada.',
    invoice_customer_mismatch: 'El cliente facturable y el receptor fiscal no coinciden.',
    invoice_issuer_mismatch: 'El emisor fiscal no corresponde a esta empresa.',
    operation_customer_mismatch: 'El folio corresponde a un cliente distinto del receptor de esta factura.',
    operation_not_delivered: 'La operación todavía no está entregada.',
    billing_link_conflict: 'La operación tiene un registro de facturación incompatible con este vínculo.',
    stale_multifolio_revision: 'Los vínculos cambiaron. Vuelve a revisar la factura.',
    multifolio_under_review: 'Este expediente requiere revisión de Contabilidad.',
    replacement_not_verified: 'El XML de la factura nueva no acredita la sustitución de este CFDI.',
    replacement_receivable_unreconciled: 'Contabilidad debe conciliar la cuenta por cobrar antes de registrar la sustitución.',
    review_not_found: 'Este expediente no tiene una revisión de Contabilidad abierta.',
    annex_not_available: 'Todavía no existe un anexo de folios para esta factura.',
    annex_generation_failed: 'No se generó el PDF. El vínculo se conserva. Puedes volver a descargar el anexo.',
    invalid_payload: 'Verifica el XML y los folios indicados antes de continuar.',
};

export function incomeLinkMessage(code: string): string {
    return Object.hasOwn(messages, code) ? messages[code] : 'No fue posible verificar esta acción.';
}

export async function encodeIncomeXml(file: Blob): Promise<string> {
    if (file.size < 1 || file.size > 2_000_000) {
        throw new Error('Selecciona el XML original de la factura, de hasta 2 MB.');
    }
    const bytes = new Uint8Array(await file.arrayBuffer());
    const chunks = [];
    for (let offset = 0; offset < bytes.length; offset += 8192) {
        chunks.push(String.fromCharCode(...bytes.subarray(offset, offset + 8192)));
    }
    return btoa(chunks.join(''));
}

async function call<T>(rpc: string, args: Record<string, unknown>): Promise<T> {
    return scopedResponse(async () => {
        const { data, error } = await supabase.rpc(rpc, args);
        if (error || !data) {
            const message = error?.code === '40001'
                ? 'La facturación cambió mientras confirmabas. Vuelve a revisar los folios.'
                : 'No se pudo confirmar la respuesta. Vuelve a consultar la factura antes de reintentar.';
            throw new Error(message);
        }
        if (typeof data.error === 'string') throw new Error(incomeLinkMessage(data.error));
        return data as T;
    });
}

export function loadIssuedIncomeContext(tenantId: string, cfdiId: string): Promise<IssuedIncomeContext> {
    return call('rpc_delivery_review_issued_income', { p_tenant_id: tenantId, p_cfdi_id: cfdiId });
}

export function reviewIssuedIncome(
    tenantId: string, cfdiId: string, folios: string[], xml: string,
): Promise<IncomeReview> {
    return call('rpc_delivery_review_issued_income', {
        p_tenant_id: tenantId, p_cfdi_id: cfdiId, p_folios: folios, p_xml_base64: xml,
    });
}

export async function linkIssuedIncome(
    tenantId: string, cfdiId: string, operationIds: string[], xml: string, revision: number,
): Promise<number> {
    const data = await call<{ success: boolean; linked_count: number }>('rpc_delivery_confirm_income_links', {
        p_tenant_id: tenantId, p_cfdi_id: cfdiId, p_operation_ids: operationIds, p_xml_base64: xml,
        p_expected_revision: revision,
    });
    return data.linked_count;
}

export function correctIssuedIncome(
    tenantId: string, cfdiId: string, operationId: string, replacementIds: string[],
    reason: string, xml: string, revision: number,
): Promise<{ under_review?: boolean }> {
    return call('rpc_delivery_correct_income_link', {
        p_tenant_id: tenantId, p_cfdi_id: cfdiId, p_operation_id: operationId,
        p_replace_operation_ids: replacementIds, p_reason: reason, p_xml_base64: xml,
        p_expected_revision: revision,
    });
}

export function getIncomeAccountingReview(tenantId: string, cfdiId: string): Promise<IncomeAccountingReview> {
    return call('rpc_delivery_income_accounting_review', { p_tenant_id: tenantId, p_cfdi_id: cfdiId });
}

export function findIncomeReplacement(tenantId: string, cfdiId: string, fiscalUuid: string):
    Promise<{ id: string; xml_file_id: string }> {
    return call('rpc_delivery_find_income_replacement', {
        p_tenant_id: tenantId, p_cfdi_id: cfdiId, p_fiscal_uuid: fiscalUuid,
    });
}

export async function resolveIncomeAccountingReview(
    tenantId: string, cfdiId: string, note: string, replacementId: string | null, xml: string | null,
): Promise<void> {
    await call('rpc_delivery_resolve_income_review', {
        p_tenant_id: tenantId, p_cfdi_id: cfdiId, p_replacement_cfdi_id: replacementId,
        p_xml_base64: xml, p_note: note,
    });
}

export async function downloadIncomeAnnex(tenantId: string, cfdiId: string, revision?: number): Promise<void> {
    const data = await call<{ revision: number; pdf_base64: string }>('rpc_delivery_download_income_annex', {
        p_tenant_id: tenantId, p_cfdi_id: cfdiId, p_revision: revision ?? null,
    });
    const bytes = Uint8Array.from(atob(data.pdf_base64), (character) => character.charCodeAt(0));
    const objectUrl = URL.createObjectURL(new Blob([bytes], { type: 'application/pdf' }));
    const link = document.createElement('a');
    link.href = objectUrl;
    link.download = `anexo-interno-folios-v${data.revision}.pdf`;
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(objectUrl), 1000);
}
