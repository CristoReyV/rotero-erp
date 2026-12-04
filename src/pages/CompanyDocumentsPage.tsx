import { useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import { type CompanyFile, downloadCompanyFile } from '@/services/companyDelivery.service';
import { useAuthStore } from '@/store/authStore';
import { hasCompanyCapability } from '@/store/companyStore';
import { companyDocumentSources, type DocumentParent } from '@/services/companyDocuments.service';
import { CompanyDocumentManager } from '@/components/company/CompanyDocumentManager';
import { PageHeader } from '@/components/PageHeader';
import { Button } from '@/components/ui/Button';
import { Card, Feedback } from '@/components/ui/Surface';

export default function CompanyDocumentsPage() {
    const tenant = useAuthStore((state) => state.activeTenant);
    const [search, setSearch] = useState('');
    const [cursor, setCursor] = useState<string | null>(null);
    const [data, setData] = useState<
        { items: CompanyFile[]; total: number; next_cursor: string | null } | null
    >(null);
    const [error, setError] = useState('');
    const [sourceQuery, setSourceQuery] = useState('');
    const [sources, setSources] = useState<Array<{ kind: DocumentParent; id: string; label: string }>>([]);
    const [source, setSource] = useState('');
    const allowed = hasCompanyCapability('billing.document.read');
    const upload = hasCompanyCapability('documents.upload');
    useEffect(() => {
        if (!tenant || !upload) return;
        let active = true;
        void companyDocumentSources(tenant, sourceQuery).then((rows) => { if (active) setSources(rows); }, () => { if (active) setError('No fue posible consultar los expedientes autorizados.'); });
        return () => { active = false; };
    }, [tenant, upload, sourceQuery]);
    useEffect(() => {
        if (!tenant || !allowed) return;
        let active = true;
        setData(null);
        setError('');
        void supabase.rpc('rpc_delivery_files_page', {
            p_tenant_id: tenant,
            p_search: search,
            p_after_id: cursor,
            p_limit: 50,
        })
            .then(({ data, error }) => {
                if (!active) return;
                if (error || data?.error || !Array.isArray(data?.items)) {
                    setError('No fue posible verificar el expediente documental.');
                } else setData(data);
            });
        return () => {
            active = false;
        };
    }, [tenant, allowed, search, cursor]);
    const download = async (id: string) => {
        if (!tenant) return;
        try {
            const { blob, name } = await downloadCompanyFile(tenant, id);
            const url = URL.createObjectURL(blob);
            const link = document.createElement('a');
            link.href = url;
            link.download = name;
            link.click();
            URL.revokeObjectURL(url);
        } catch {
            setError('Archivo no disponible o descarga no autorizada.');
        }
    };
    if (!allowed) return <Feedback error>Sin capacidad documental para esta empresa.</Feedback>;
    return (
        <div className='space-y-5'>
            <PageHeader title='Documentos' />
            {upload && <section className='erp-card space-y-3 p-4'>
                <h2 className='font-bold'>Administrar expediente</h2>
                <div className='grid gap-3 md:grid-cols-2'>
                <input aria-label='Buscar expediente' value={sourceQuery} onChange={(e) => setSourceQuery(e.target.value)} placeholder='Referencia de operación o documento' className='erp-field w-full rounded-xl border bg-surface-card p-2.5' />
                <select aria-label='Expediente autorizado' value={source} onChange={(e) => setSource(e.target.value)} className='erp-field w-full rounded-xl border bg-surface-card p-2.5'>
                    <option value=''>Seleccionar expediente</option>
                    {sources.map((s) => <option key={`${s.kind}:${s.id}`} value={`${s.kind}:${s.id}`}>{s.kind === 'operation' ? 'Operación' : 'Financiero'} · {s.label}</option>)}
                </select>
                </div>
                {source && <CompanyDocumentManager key={source} entityType={source.split(':')[0] as DocumentParent} entityId={source.split(':')[1]} />}
            </section>}
            <input
                aria-label='Buscar documentos'
                value={search}
                onChange={(event) => {
                    setSearch(event.target.value);
                    setCursor(null);
                }}
                placeholder='Nombre del archivo'
                className='erp-field w-full rounded-xl border bg-surface-card p-3'
            />
            {error && <Feedback error>{error}</Feedback>}
            {data
                ? (
                    <>
                        <p>{data.total} archivos autorizados en este alcance</p>
                        <Card className='divide-y'>
                            {data.items.map((file) => (
                                <div key={file.id} className='flex items-center justify-between gap-3 p-4'>
                                    <p className='min-w-0 text-sm [overflow-wrap:anywhere]'>{file.file_name}</p>
                                    <Button className='shrink-0'
                                        onClick={() =>
                                            void download(file.id)}
                                    >
                                        Descargar
                                    </Button>
                                </div>
                            ))}
                        </Card>
                        <div className='erp-toolbar'>
                            <Button disabled={!cursor} onClick={() => setCursor(null)}>Primera página</Button>
                            <Button disabled={!data.next_cursor} onClick={() => setCursor(data.next_cursor)}>
                                Siguiente página
                            </Button>
                        </div>
                    </>
                )
                : !error && <Feedback>Cargando…</Feedback>}
        </div>
    );
}
