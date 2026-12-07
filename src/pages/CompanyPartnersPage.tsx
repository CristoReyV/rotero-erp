import { type FormEvent, useEffect, useId, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { supabase } from '@/lib/supabase';
import { useAuthStore } from '@/store/authStore';
import { hasCompanyCapability, scopedResponse, useCompanyStore } from '@/store/companyStore';
import { formatOperatingMargin } from '@/components/operations/operation360';

type Contact = { name: string; email?: string; phone?: string };
type PartnerRow = { id: string; label: string; kind: 'customer' | 'provider' };
type Draft = { revision: number; contacts: Contact[]; notes: string; follow_up: string };
type Detail = {
    label: string; revision: number; contacts: Contact[]; notes: string | null; follow_up: string | null;
    history: { revision: number; changed_at: string; actor: string | null; actor_id: string; fields: string[] }[];
    history_more: boolean;
    margins: { reference_code: string; created_at: string; percentage: number | null }[];
};
type Listing = { rows: PartnerRow[]; has_more: boolean };
const fieldNames: Record<string, string> = { contacts: 'Contactos', notes: 'Notas', follow_up: 'Seguimiento' };

async function partnerRpc<T>(method: string, args: Record<string, unknown>): Promise<T> {
    return scopedResponse(async () => {
        const { data, error } = await supabase.rpc(method, args);
        if (error || !data) throw new Error('request_failed');
        if (data.error) throw new Error(data.error);
        return data as T;
    });
}

function PartnerDetail({ tenant, company, id }: { tenant: string; company: string; id: string }) {
    const allowedToEdit = hasCompanyCapability('partners.write');
    const formId = useId();
    const [detail, setDetail] = useState<Detail | null>(null);
    const [draft, setDraft] = useState<Draft | null>(null);
    const [page, setPage] = useState(0);
    const [loadKey, setLoadKey] = useState(0);
    const [busy, setBusy] = useState(false);
    const requestPending = useRef(false);
    const [problem, setProblem] = useState('');
    const [notice, setNotice] = useState('');
    const [conflict, setConflict] = useState(false);

    useEffect(() => {
        let active = true;
        void partnerRpc<Detail>('rpc_wls_partner_detail', {
            p_tenant: tenant, p_company: company, p_partner: id, p_history_offset: page * 50,
        }).then(data => {
            if (!active) return;
            setDetail(data);
            setProblem('');
        }, () => { if (active) setProblem('La ficha solicitada no está disponible en esta empresa.'); });
        return () => { active = false; };
    }, [tenant, company, id, page, loadKey]);

    const submit = async (event: FormEvent) => {
        event.preventDefault();
        if (!detail || !draft || requestPending.current || conflict) return;
        requestPending.current = true;
        setBusy(true);
        setProblem('');
        setNotice('');
        try {
            const patch = { notes: draft.notes, follow_up: draft.follow_up, contacts: draft.contacts.map(contact => ({
                name: contact.name.trim(), email: contact.email?.trim() || null, phone: contact.phone?.trim() || null,
            })) };
            await partnerRpc('rpc_wls_partner_update', {
                p_tenant: tenant, p_company: company, p_partner: id, p_revision: draft.revision, p_patch: patch,
            });
            setDraft(null);
            setDetail(null);
            setPage(0);
            setLoadKey(key => key + 1);
            setNotice('Cambios guardados.');
        } catch (error) {
            const stale = error instanceof Error && error.message === 'revision_conflict';
            setConflict(stale);
            setProblem(stale
                ? 'Otra persona editó esta ficha. Conservamos tu borrador. Copia lo que quieras rescatar y carga la versión vigente antes de editar de nuevo.'
                : 'No se pudieron guardar los cambios. Verifica los permisos y los campos de contacto.');
        } finally {
            requestPending.current = false;
            setBusy(false);
        }
    };

    const discardDraft = () => {
        setDraft(null);
        setConflict(false);
        setProblem('');
        setPage(0);
        setLoadKey(key => key + 1);
    };
    const updateContact = (index: number, field: keyof Contact, value: string) => {
        setDraft(current => current && ({
            ...current, contacts: current.contacts.map((contact, i) => i === index ? { ...contact, [field]: value } : contact),
        }));
    };

    if (!detail) return <p role={problem ? 'alert' : 'status'}>{problem || 'Cargando ficha…'}</p>;
    return (
        <section className="erp-card min-w-0 space-y-4 rounded-xl border p-4" aria-label="Ficha de cliente o proveedor">
            <h2 className="break-words text-xl font-semibold">{detail.label}</h2>
            {problem && <p role="alert" className="text-red-700 dark:text-red-300">{problem}</p>}
            {notice && <p role="status">{notice}</p>}
            {draft ? (
                <form onSubmit={submit} className="space-y-3">
                    <fieldset disabled={busy}>
                        <legend className="font-semibold">Contactos</legend>
                        {draft.contacts.map((contact, index) => (
                            <div key={index} className="my-2 grid gap-2 rounded-lg border p-2 sm:grid-cols-2">
                                <label>Nombre {index + 1}<input required maxLength={160} value={contact.name} onChange={e => updateContact(index, 'name', e.target.value)} className="erp-field w-full rounded border p-2" /></label>
                                <label>Correo {index + 1}<input type="email" maxLength={254} value={contact.email ?? ''} onChange={e => updateContact(index, 'email', e.target.value)} className="erp-field w-full rounded border p-2" /></label>
                                <label>Teléfono {index + 1}<input type="tel" maxLength={60} value={contact.phone ?? ''} onChange={e => updateContact(index, 'phone', e.target.value)} className="erp-field w-full rounded border p-2" /></label>
                                <button type="button" className="justify-self-start underline" aria-label={`Quitar contacto ${index + 1}`} onClick={() => setDraft({ ...draft, contacts: draft.contacts.filter((_, i) => i !== index) })}>Quitar</button>
                            </div>
                        ))}
                        <button type="button" disabled={draft.contacts.length >= 30} className="my-2 underline" onClick={() => setDraft({ ...draft, contacts: [...draft.contacts, { name: '' }] })}>Agregar contacto</button>
                        <label htmlFor={`${formId}-notes`} className="block">Notas</label><textarea id={`${formId}-notes`} maxLength={4000} value={draft.notes} onChange={e => setDraft({ ...draft, notes: e.target.value })} className="erp-field block w-full rounded border p-2" />
                        <label htmlFor={`${formId}-follow-up`} className="block">Seguimiento</label><textarea id={`${formId}-follow-up`} maxLength={4000} value={draft.follow_up} onChange={e => setDraft({ ...draft, follow_up: e.target.value })} className="erp-field block w-full rounded border p-2" />
                    </fieldset>
                    <div className="flex flex-wrap gap-3">
                        <button className="rounded bg-primary px-3 py-2 text-on-primary disabled:opacity-50" disabled={busy || conflict}>Guardar cambios</button>
                        <button type="button" className="underline" disabled={busy} onClick={discardDraft}>{conflict ? 'Cargar versión vigente y descartar borrador' : 'Cancelar edición'}</button>
                    </div>
                </form>
            ) : (
                <div className="space-y-2">
                    <h3 className="font-semibold">Contactos</h3>
                    {detail.contacts.length
                        ? <ul>{detail.contacts.map((contact, index) => <li key={index} className="break-words">{[contact.name, contact.email, contact.phone].filter(Boolean).join(' · ')}</li>)}</ul>
                        : <p>Sin contactos registrados.</p>}
                    <h3 className="font-semibold">Notas</h3>
                    <p className="whitespace-pre-wrap break-words">{detail.notes || 'Sin notas.'}</p>
                    <h3 className="font-semibold">Seguimiento</h3>
                    <p className="whitespace-pre-wrap break-words">{detail.follow_up || 'Sin seguimiento.'}</p>
                    {allowedToEdit && <button type="button" className="underline" onClick={() => {
                        setNotice('');
                        setDraft({ revision: detail.revision, contacts: detail.contacts, notes: detail.notes || '', follow_up: detail.follow_up || '' });
                    }}>Editar ficha</button>}
                </div>
            )}
            <section aria-label="Margen operativo">
                <h3 className="font-semibold">Margen operativo</h3>
                {detail.margins.length ? <ul>{detail.margins.map(item => (
                    <li key={item.reference_code}>{item.reference_code} · {formatOperatingMargin(item.percentage)}</li>
                ))}</ul> : <p>No disponible</p>}
            </section>
            <section aria-label="Historial de cambios">
                <h3 className="font-semibold">Historial de cambios</h3>
                {detail.history.length ? <ol>{detail.history.map(change => (
                    <li key={change.revision} className="py-1 text-sm">
                        {change.actor ?? change.actor_id} · <time dateTime={change.changed_at}>{new Date(change.changed_at).toLocaleString('es-MX')}</time>
                        {' · '}{change.fields.map(field => fieldNames[field] ?? field).join(', ')}
                    </li>
                ))}</ol> : <p>Sin ediciones registradas.</p>}
                <div className="flex gap-3">
                    {page > 0 && <button type="button" className="underline" disabled={!!draft} onClick={() => setPage(value => value - 1)}>Cambios recientes</button>}
                    {detail.history_more && <button type="button" className="underline" disabled={!!draft} onClick={() => setPage(value => value + 1)}>Cambios anteriores</button>}
                </div>
            </section>
        </section>
    );
}

export default function CompanyPartnersPage() {
    const tenant = useAuthStore(state => state.activeTenant);
    const company = useCompanyStore(state => state.mode === 'company' ? state.selectedIds[0] : undefined);
    const [params, setParams] = useSearchParams();
    const id = params.get('partner');
    const [searchInput, setSearchInput] = useState('');
    const [search, setSearch] = useState('');
    const [page, setPage] = useState(0);
    const [listing, setListing] = useState<Listing | null>(null);
    const [error, setError] = useState(false);

    useEffect(() => {
        if (!tenant || !company || !hasCompanyCapability('partners.read')) return;
        let active = true;
        void partnerRpc<Listing>('rpc_wls_partner_list', {
            p_tenant: tenant, p_company: company, p_search: search, p_offset: page * 50,
        }).then(result => { if (active) setListing(result); }, () => { if (active) setError(true); });
        return () => { active = false; };
    }, [tenant, company, search, page]);

    if (!tenant || !company || !hasCompanyCapability('partners.read')) return <p role="alert">Selecciona una empresa autorizada para Clientes y proveedores.</p>;
    const changePage = (next: number) => { setListing(null); setError(false); setPage(next); };
    return (
        <div className="space-y-4">
            <h1 className="text-2xl font-semibold">Clientes y proveedores</h1>
            <form className="flex flex-wrap items-end gap-2" onSubmit={event => {
                event.preventDefault();
                const next = searchInput.trim();
                if (next === search && page === 0) return;
                changePage(0); setSearch(next);
            }}>
                <label>Nombre<input value={searchInput} onChange={event => setSearchInput(event.target.value)} maxLength={100} className="erp-field block rounded border p-2" /></label>
                <button className="rounded bg-primary px-3 py-2 text-on-primary">Buscar</button>
            </form>
            <div className="grid min-w-0 gap-4 lg:grid-cols-[minmax(12rem,1fr)_2fr]">
                <div className="erp-card rounded-xl border p-3">
                    {error ? <p role="alert">No se pudo consultar la cartera.</p>
                        : !listing ? <p role="status">Cargando cartera…</p>
                            : listing.rows.length === 0 ? <p>No hay registros para esta búsqueda.</p>
                                : <ul>{listing.rows.map(row => <li key={row.id}>
                                    <button type="button" aria-current={row.id === id ? 'true' : undefined} className="w-full break-words p-2 text-left underline" onClick={() => setParams({ partner: row.id })}>
                                        {row.label} · {row.kind === 'customer' ? 'Cliente' : 'Proveedor'}
                                    </button>
                                </li>)}</ul>}
                    <div className="flex gap-3">
                        {page > 0 && <button type="button" className="underline" onClick={() => changePage(page - 1)}>Anterior</button>}
                        {listing?.has_more && <button type="button" className="underline" onClick={() => changePage(page + 1)}>Siguiente</button>}
                    </div>
                </div>
                {id && <div key={id}><PartnerDetail tenant={tenant} company={company} id={id} /></div>}
            </div>
        </div>
    );
}
