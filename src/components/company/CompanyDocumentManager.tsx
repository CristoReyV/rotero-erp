import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { downloadCompanyFile } from '@/services/companyDelivery.service';
import { cancelCompanyDocument, companyDocumentHistory, uploadCompanyDocument, type CompanyDocument, type DocumentParent } from '@/services/companyDocuments.service';
import { hasCompanyCapability } from '@/store/companyStore';
import { useAuthStore } from '@/store/authStore';
import { Button } from '@/components/ui/Button';
import { Feedback } from '@/components/ui/Surface';

export function CompanyDocumentManager({ entityType, entityId, onChanged }: { key?: string; entityType: DocumentParent; entityId: string; onChanged?: () => Promise<void> }) {
    const tenant = useAuthStore((s) => s.activeTenant);
    const role = useAuthStore((s) => s.getRole());
    const [items, setItems] = useState<CompanyDocument[]>([]);
    const [error, setError] = useState('');
    const [loading, setLoading] = useState(true);
    const [busy, setBusy] = useState(false);
    const [file, setFile] = useState<File | null>(null);
    const [reason, setReason] = useState('');
    const [previous, setPrevious] = useState<CompanyDocument | null>(null);
    const [cancelling, setCancelling] = useState<CompanyDocument | null>(null);
    const [classification, setClassification] = useState<'operational' | 'financial'>(entityType === 'operation' ? 'operational' : 'financial');
    const allowed = hasCompanyCapability('billing.document.read');
    const financialWrite = hasCompanyCapability('financial.full.read') && hasCompanyCapability('finance.write') && ['admin', 'finance'].includes(role ?? '');
    const operationalWrite = entityType === 'operation' && hasCompanyCapability('operations.evidence.write') && ['admin', 'operator'].includes(role ?? '');
    const upload = hasCompanyCapability('documents.upload') && (financialWrite || operationalWrite);
    const manage = upload && hasCompanyCapability('documents.manage');
    const load = useCallback(async () => {
        if (!tenant || !allowed) { setLoading(false); return; }
        setLoading(true);
        try { setItems(await companyDocumentHistory(tenant, entityType, entityId)); }
        finally { setLoading(false); }
    }, [tenant, allowed, entityType, entityId]);
    useEffect(() => { let active = true; void load().catch(() => { if (active) setError('No fue posible verificar el expediente.'); }); return () => { active = false; }; }, [load]);
    const save = async (event: FormEvent) => {
        event.preventDefault(); if (!tenant || busy) return;
        setBusy(true); setError('');
        try {
            if (cancelling) await cancelCompanyDocument(tenant, cancelling.id, reason);
            else if (file) await uploadCompanyDocument(tenant, entityType, entityId, file, previous?.access_class ?? (entityType === 'operation' && !operationalWrite ? 'financial' : classification), previous?.id, reason);
            else return;
            setFile(null); setPrevious(null); setCancelling(null); setReason(''); await load(); await onChanged?.();
        } catch (cause) { setError(cause instanceof Error ? cause.message : 'No fue posible guardar el archivo.'); }
        finally { setBusy(false); }
    };
    const download = async (id: string) => {
        if (!tenant) return;
        try {
            const result = await downloadCompanyFile(tenant, id); const url = URL.createObjectURL(result.blob);
            const link = document.createElement('a'); link.href = url; link.download = result.name; link.click(); URL.revokeObjectURL(url);
        } catch { setError('Archivo no disponible o descarga no autorizada.'); }
    };
    if (!allowed) return <Feedback>Sin capacidad documental para esta empresa.</Feedback>;
    return <section className='erp-card space-y-4 p-4'>
        <h3 className='font-bold'>Expediente y versiones</h3>
        {error && <Feedback error>{error}</Feedback>}
        {upload && <form onSubmit={(event) => void save(event)} className='erp-card erp-card-inset space-y-3 p-3'>
            <p>{cancelling ? `Cancelar ${cancelling.file_name}` : previous ? `Sustituir ${previous.file_name}` : 'Agregar archivo privado'}</p>
            {!cancelling && <>
                <input className='min-w-0 max-w-full text-sm' aria-label='Archivo privado' type='file' disabled={busy} onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
                {entityType === 'operation' && financialWrite && operationalWrite && !previous && <label className='grid gap-1 text-sm'>Clasificación<select className='erp-field w-full rounded-xl border bg-surface-card p-2.5' aria-label='Clasificación documental' value={classification} onChange={(e) => setClassification(e.target.value as typeof classification)}>
                    <option value='operational'>Operacional</option><option value='financial'>Financiera restringida</option>
                </select></label>}
            </>}
            <label className='grid gap-1 text-sm'>Motivo {previous || cancelling ? '(obligatorio)' : '(opcional)'}<input aria-label='Motivo documental' value={reason} maxLength={1000} required={!!(previous || cancelling)} minLength={previous || cancelling ? 3 : undefined} onChange={(e) => setReason(e.target.value)} className='erp-field w-full rounded-xl border bg-surface-card p-2.5' /></label>
            <div className='erp-toolbar'>
                <Button type='submit' variant='primary' disabled={busy || (!cancelling && !file)}>{busy ? 'Guardando…' : cancelling ? 'Confirmar cancelación documental' : 'Guardar archivo'}</Button>
                {(previous || cancelling) && <Button disabled={busy} onClick={() => { setPrevious(null); setCancelling(null); setReason(''); }}>Volver a alta</Button>}
            </div>
        </form>}
        {loading ? <Feedback>Consultando expediente…</Feedback> : !items.length ? <Feedback>No hay archivos clasificados disponibles.</Feedback> : items.map((item) => <article key={item.id} className='erp-card space-y-2 p-3'>
            <p className='[overflow-wrap:anywhere]'>{item.file_name} · {item.status} · {item.access_class === 'financial' ? 'Financiero' : 'Operacional'}</p>
            <p className='text-xs'>{new Date(item.created_at).toLocaleString()} · {item.size_bytes} bytes</p>
            {item.status === 'active' && <div className='erp-toolbar'>
                <Button onClick={() => void download(item.id)}>Descargar {item.file_name}</Button>
                {manage && (item.access_class === 'operational' ? operationalWrite : financialWrite) && <>
                    <Button disabled={busy} onClick={() => { setPrevious(item); setCancelling(null); setReason(''); }}>Sustituir {item.file_name}</Button>
                    <Button disabled={busy} onClick={() => { setCancelling(item); setPrevious(null); setReason(''); }}>Cancelar {item.file_name}</Button>
                </>}
            </div>}
            {!!item.events.length && <details><summary>Historial de versiones</summary>{item.events.map((event) => <p className='text-xs' key={event.id}>{event.action} · {new Date(event.created_at).toLocaleString()}</p>)}</details>}
        </article>)}
    </section>;
}
