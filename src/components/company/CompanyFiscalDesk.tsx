import { useEffect, useState } from 'react';
import { PageHeader } from '@/components/PageHeader';
import { Card, Feedback } from '@/components/ui/Surface';
import { supabase } from '@/lib/supabase';
import { hasCompanyCapability, scopedResponse, useCompanyStore } from '@/store/companyStore';

type FiscalDocument = {
    id: string; serie: string | null; folio: string | null; uuid: string | null; receptor_name: string | null;
    rfc_receptor: string | null; rfc_emisor: string | null; status: string; fiscal_status: string | null;
    issued_at: string | null; currency: string; total: number | null;
};
type Complement = {
    id: string; factura: string | null; payment_date: string; status: string; currency: string; amount: number | null;
};
type Workspace = { documents: FiscalDocument[]; complements: Complement[]; complements_allowed: boolean; has_more: boolean };
const formatDate = (date: string | null) => date ? new Date(date).toLocaleDateString('es-MX') : 'Pendiente';
const amount = (value: number | null, currency: string) => value == null ? 'No disponible' : `${value.toLocaleString('es-MX', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} ${currency}`;

export function CompanyFiscalDesk({ tenant }: { tenant: string | null }) {
    const company = useCompanyStore(state => state.mode === 'company' ? state.selectedIds[0] : null);
    const canRead = hasCompanyCapability('billing.document.read');
    const [offset, setOffset] = useState(0);
    const [workspace, setWorkspace] = useState<Workspace | null>(null);
    const [failed, setFailed] = useState(false);
    useEffect(() => {
        if (!tenant || !company || !canRead) return;
        let current = true;
        void scopedResponse(async () => {
            const { data, error } = await supabase.rpc('rpc_wls_billing_workspace', {
                p_tenant: tenant, p_company: company, p_offset: offset,
            });
            if (error || !Array.isArray(data?.documents) || !Array.isArray(data?.complements)) throw new Error('billing_workspace_unavailable');
            return data as Workspace;
        }).then(value => { if (current) setWorkspace(value); }, () => { if (current) setFailed(true); });
        return () => { current = false; };
    }, [tenant, company, canRead, offset]);
    const go = (next: number) => { setWorkspace(null); setFailed(false); setOffset(next); };
    return (
        <div className="space-y-4">
            <PageHeader title="Facturación" />
            {!canRead || !company ? <Feedback error>Selecciona una empresa con permiso de lectura de CFDI.</Feedback>
                : failed ? <Feedback error>No fue posible consultar los comprobantes de esta empresa.</Feedback>
                    : !workspace ? <p role="status">Cargando comprobantes…</p> : <>
                        <Card className="space-y-3 p-4">
                            <h2 className="font-semibold">CFDI de la empresa</h2>
                            {workspace.documents.length ? <ul className="divide-y">
                                {workspace.documents.map(row => <li className="space-y-1 break-words py-2 text-sm" key={row.id}>
                                    <strong>{[row.serie, row.folio].filter(Boolean).join(' ') || 'Borrador sin folio'}</strong>
                                    <p>{row.receptor_name || 'Receptor pendiente'} · {row.rfc_receptor || 'RFC pendiente'}</p>
                                    <p>Emisor {row.rfc_emisor || 'pendiente'} · {row.fiscal_status || row.status} · {formatDate(row.issued_at)}</p>
                                    <p>{amount(row.total, row.currency)} · UUID {row.uuid || 'pendiente'}</p>
                                </li>)}
                            </ul> : <p>No hay comprobantes en esta página.</p>}
                        </Card>
                        {workspace.complements_allowed && <Card className="space-y-3 p-4">
                            <h2 className="font-semibold">Complementos de pago</h2>
                            {workspace.complements.length ? <ul className="divide-y">
                                {workspace.complements.map(row => <li className="break-words py-2 text-sm" key={row.id}>
                                    {row.factura || 'Factura sin referencia'} · {formatDate(row.payment_date)} · {amount(row.amount,row.currency)} · {row.status}
                                </li>)}
                            </ul> : <p>No hay complementos en esta página.</p>}
                        </Card>}
                        <div className="flex gap-3">
                            {offset > 0 && <button type="button" className="underline" onClick={() => go(offset - 50)}>Anterior</button>}
                            {workspace.has_more && <button type="button" className="underline" onClick={() => go(offset + 50)}>Siguiente</button>}
                        </div>
                    </>}
        </div>
    );
}
