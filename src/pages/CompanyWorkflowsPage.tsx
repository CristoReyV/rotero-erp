import { useEffect, useState, type FormEvent, type ReactNode } from 'react';
import { supabase } from '@/lib/supabase';
import { useAuthStore } from '@/store/authStore';
import { hasCompanyCapability, scopedResponse, useCompanyStore } from '@/store/companyStore';
import { PageHeader } from '@/components/PageHeader';
import { Button } from '@/components/ui/Button';
import { Feedback } from '@/components/ui/Surface';

export type CompanyWorkflow = 'commercial' | 'claims' | 'inventory' | 'customs';
type Choice = { id: string; label: string };
type Row = Choice & {
    status: string; sku?: string; lot_code?: string; qty_on_hand?: number; unit?: string;
    reference?: string; description?: string; operation_id?: string; price?: number; currency?: string;
};
type Page = { rows: Row[]; choices?: Choice[]; shipments?: Choice[]; has_more?: boolean; total?: number };
type Command = { action: string; record: string | null; request: string; payload: Record<string, string> };
type CustomsDetail = { descargos: Array<{ id: string; sku: string; qty: number; unit: string }> };

const workflows = {
    commercial: { title: 'Comercial', read: 'pipeline.read', write: 'pipeline.write', create: 'Crear cotización' },
    claims: { title: 'Reclamaciones', read: 'claims.read', write: 'claims.write', create: 'Registrar reclamación' },
    inventory: { title: 'Inventarios', read: 'inventory.read', write: 'inventory.write', create: 'Crear lote' },
    customs: { title: 'Aduanas', read: 'customs.read', write: 'customs.write', create: 'Registrar pedimento' },
} as const;
const statuses: Record<string, string> = {
    draft: 'Borrador', in_review: 'En revisión', approved: 'Aprobada', rejected: 'Rechazada', converted: 'Convertida',
    open: 'Abierta', triage: 'En clasificación', investigating: 'En investigación',
    awaiting_customer: 'En espera del cliente', awaiting_provider: 'En espera del proveedor',
    action_in_progress: 'Acción en curso', resolved: 'Resuelta', closed: 'Cerrada', cancelled: 'Cancelada',
    available: 'Disponible', depleted: 'Sin existencias', blocked: 'Bloqueado',
};
const transitions: Record<string, string[]> = {
    open: ['triage', 'cancelled'],
    triage: ['investigating', 'awaiting_customer', 'awaiting_provider', 'action_in_progress', 'resolved', 'cancelled'],
    investigating: ['awaiting_customer', 'awaiting_provider', 'action_in_progress', 'resolved', 'cancelled'],
    awaiting_customer: ['investigating', 'action_in_progress', 'resolved', 'cancelled'],
    awaiting_provider: ['investigating', 'action_in_progress', 'resolved', 'cancelled'],
    action_in_progress: ['investigating', 'awaiting_customer', 'awaiting_provider', 'resolved', 'cancelled'], resolved: ['closed'],
};
const errors: Record<string, string> = {
    invalid_module_data: 'Revisa los campos y la cantidad de la acción.',
    financial_authorization_required: 'Se requiere autorización financiera para registrar o transferir importes.',
    unauthorized: 'Tu cuenta no tiene permiso para esta acción en la empresa.',
    not_found_or_unauthorized: 'El registro no está disponible en esta empresa.',
    request_conflict: 'El reintento contiene datos distintos de la solicitud original.',
    duplicate_reference: 'Ya existe una referencia registrada con ese valor.',
    shipment_already_linked: 'Esa salida ya tiene un descargo.',
    invalid_shipment: 'La salida seleccionada no es compatible con el lote y la empresa.',
    invalid_transition: 'La transición no está permitida desde este estado.',
    customs_classification_pending: 'El pedimento tiene descargos pendientes de clasificación.',
    reason_required: 'Indica el motivo de la transición.',
    lot_status_conflict: 'El lote ya cambió de disponibilidad. Actualiza el listado.',
    missing_commercial_data: 'Completa el importe de la cotización con una cuenta autorizada antes de enviarla a revisión.',
};
const field = 'erp-field min-h-10 w-full rounded-xl border bg-surface-card px-3 py-2 text-sm';
const button = 'erp-button erp-button-secondary';

function message(error: unknown) {
    return error instanceof Error && errors[error.message] || 'No se pudo completar la acción. Revisa los datos o reinténtala.';
}

function Input({ name, label, type = 'text', required = true }: {
    name: string; label: string; type?: string; required?: boolean;
}) {
    return <label className='flex min-w-0 flex-col gap-1 text-sm font-medium'>
        {label}<input name={name} type={type} required={required} className={field} />
    </label>;
}

function Select({ name, label, choices }: { name: string; label: string; choices: Choice[] }) {
    return <label className='flex min-w-0 flex-col gap-1 text-sm font-medium'>
        {label}<select name={name} aria-label={label} required defaultValue='' className={field}>
            <option value='' disabled>Seleccionar</option>
            {choices.map((choice) => <option key={choice.id} value={choice.id}>{choice.label}</option>)}
        </select>
    </label>;
}

function CreateFields({ module, choices, priced }: { module: CompanyWorkflow; choices: Choice[]; priced: boolean }) {
    switch (module) {
        case 'commercial': {
            const countries = [{ id: 'MX', label: 'México' }, { id: 'US', label: 'Estados Unidos' }];
            return <>
                <Input name='label' label='Nombre de la cotización' />
                <Select name='customer_id' label='Cliente' choices={choices} />
                <Input name='service_type' label='Servicio' />
                <Input name='origin' label='Municipio de origen' /><Input name='origin_state' label='Estado de origen' />
                <Select name='origin_country' label='País de origen' choices={countries} />
                <Input name='destination' label='Municipio de destino' /><Input name='destination_state' label='Estado de destino' />
                <Select name='destination_country' label='País de destino' choices={countries} />
                <Input name='window_start' label='Inicio de ventana' type='datetime-local' />
                <Input name='window_end' label='Fin de ventana' type='datetime-local' />
                <Input name='cargo' label='Descripción de carga' />
                {priced && <>
                    <Input name='price' label='Precio acordado' required={false} />
                    <Select name='currency' label='Moneda' choices={[{ id: 'MXN', label: 'MXN' }, { id: 'USD', label: 'USD' }]} />
                </>}
            </>;
        }
        case 'claims':
            return <>
                <Select name='operation_id' label='Operación' choices={choices} />
                <Input name='label' label='Asunto' /><Input name='description' label='Descripción' />
                <Select name='claim_type' label='Tipo de reclamación' choices={[
                    { id: 'delay', label: 'Retraso' }, { id: 'damage', label: 'Daño' }, { id: 'shortage', label: 'Faltante' },
                    { id: 'loss', label: 'Pérdida' }, { id: 'documentation', label: 'Documentación' }, { id: 'billing', label: 'Facturación' },
                    { id: 'service_quality', label: 'Servicio' }, { id: 'provider_performance', label: 'Proveedor' },
                    { id: 'compliance', label: 'Cumplimiento' }, { id: 'other', label: 'Otra' },
                ]} />
            </>;
        case 'inventory':
            return <>
                <Input name='label' label='SKU' /><Input name='lot_code' label='Lote' />
                <Input name='unit' label='Unidad' /><Input name='warehouse' label='Almacén' />
            </>;
        case 'customs':
            return <>
                <Select name='operation_id' label='Operación' choices={choices} />
                <Input name='label' label='Número de pedimento' />
                <Input name='aduana' label='Aduana' /><Input name='regimen' label='Régimen' />
            </>;
    }
}

function RowActions({ module, row, writable, page, busy, submit, detail }: {
    module: CompanyWorkflow; row: Row; writable: boolean; page: Page; busy: boolean;
    submit: (action: string, record: string | null, event?: FormEvent<HTMLFormElement>) => void;
    detail?: CustomsDetail;
}) {
    const form = (action: string, label: string, fields: ReactNode) => (
        <form onSubmit={(event) => submit(action, row.id, event)}>
            <fieldset disabled={busy} className='erp-toolbar'>
                {fields}<button className={button}>{label}</button>
            </fieldset>
        </form>
    );
    if (module === 'commercial') {
        const approval = hasCompanyCapability('pipeline.approve');
        return <>
            {writable && row.status === 'draft' && hasCompanyCapability('financial.full.read') && hasCompanyCapability('finance.write') &&
                form('price', 'Guardar precio', <>
                    <Input name='price' label='Nuevo precio' />
                    <Select name='currency' label='Moneda del precio' choices={[{ id: 'MXN', label: 'MXN' }, { id: 'USD', label: 'USD' }]} />
                </>)}
            {writable && row.status === 'draft' &&
                <button disabled={busy} className={button} onClick={() => submit('submit', row.id)}>Enviar a revisión</button>}
            {approval && row.status === 'in_review' && <>
                {form('approve', 'Aprobar cotización', <Input name='reason' label='Nota de aprobación' required={false} />)}
                {form('reject', 'Rechazar cotización', <Input name='reason' label='Motivo de rechazo' />)}
            </>}
            {writable && hasCompanyCapability('operations.capture') && row.status === 'approved' &&
                <button disabled={busy} className={button} onClick={() => submit('convert', row.id)}>Convertir en operación</button>}
        </>;
    }
    if (module === 'claims' && writable && transitions[row.status]?.length) {
        return form('transition', 'Guardar estado', <>
            <Select name='status' label='Nuevo estado' choices={transitions[row.status].map((id) => ({ id, label: statuses[id] }))} />
            <Input name='reason' label='Motivo del cambio' />
        </>);
    }
    if (module === 'inventory' && writable) {
        return <>
            {row.status !== 'blocked' && form('move', 'Registrar movimiento', <>
            <input type='hidden' name='unit' value={row.unit} />
            <Select name='kind' label='Tipo de movimiento' choices={[
                { id: 'receipt', label: 'Entrada' }, { id: 'shipment', label: 'Salida' }, { id: 'adjustment', label: 'Ajuste' },
            ]} />
            <Input name='delta' label='Cantidad' /><Input name='reason' label='Motivo del movimiento' />
            </>)}
            {form(row.status === 'blocked' ? 'unblock_lot' : 'block_lot', row.status === 'blocked' ? 'Desbloquear lote' : 'Bloquear lote',
                <Input name='reason' label='Motivo de disponibilidad' />)}
        </>;
    }
    if (module === 'customs') {
        return <>
            {detail?.descargos.length
                ? <ul className='list-inside list-disc'>{detail.descargos.map((line) =>
                    <li key={line.id}>{line.sku} · {line.qty} {line.unit}</li>)}</ul>
                : detail && <p className='text-sm'>Sin descargos registrados</p>}
            {writable && detail && Boolean(page.shipments?.length) && !['closed', 'blocked'].includes(row.status) &&
                form('discharge', 'Registrar descargo', <Select name='movement_id' label='Salida de inventario' choices={page.shipments ?? []} />)}
            {writable && Boolean(detail?.descargos.length) && !['closed', 'blocked'].includes(row.status) &&
                form('close_record', 'Cerrar expediente interno', <Input name='reason' label='Motivo del cierre interno' />)}
        </>;
    }
    return null;
}

function Workspace({ tenant, company, module }: { tenant: string; company: string; module: CompanyWorkflow }) {
    const config = workflows[module];
    const writable = hasCompanyCapability(config.write);
    const [page, setPage] = useState<Page | null>(null);
    const [selected, setSelected] = useState('');
    const [query, setQuery] = useState('');
    const [offset, setOffset] = useState(0);
    const [refresh, setRefresh] = useState(0);
    const [detail, setDetail] = useState<CustomsDetail>();
    const [error, setError] = useState('');
    const [readError, setReadError] = useState('');
    const [detailError, setDetailError] = useState('');
    const [notice, setNotice] = useState('');
    const [busy, setBusy] = useState(false);
    const [last, setLast] = useState<Command>();
    const row = page?.rows.find((entry) => entry.id === selected);

    useEffect(() => {
        let active = true;
        void scopedResponse(async () => {
            const { data, error } = await supabase.rpc('rpc_wls_module_list', {
                p_tenant_id: tenant, p_company_id: company, p_module: module, p_query: query, p_offset: offset,
            });
            if (error || data?.error || !Array.isArray(data?.rows)) throw new Error(data?.error);
            return data as Page;
        }).then((data) => { if (active) { setPage(data); setReadError(''); } }, (cause) => {
            if (active) { setPage(null); setReadError(message(cause)); }
        });
        return () => { active = false; };
    }, [tenant, company, module, query, offset, refresh]);

    useEffect(() => {
        if (module !== 'customs' || !selected) return;
        let active = true;
        void scopedResponse(async () => {
            const { data, error } = await supabase.rpc('rpc_wls_customs_pedimento', {
                p_tenant_id: tenant, p_company_id: company, p_pedimento_id: selected,
            });
            if (error || data?.error || !Array.isArray(data?.descargos)) throw new Error(data?.error);
            return data as CustomsDetail;
        }).then((data) => { if (active) { setDetail(data); setDetailError(''); } }, (cause) => {
            if (active) { setDetail(undefined); setDetailError(message(cause)); }
        });
        return () => { active = false; };
    }, [tenant, company, module, selected, refresh]);

    const run = async (command: Command) => {
        setLast(command);
        setBusy(true);
        setError('');
        setNotice('');
        try {
            await scopedResponse(async () => {
                const { data, error } = await supabase.rpc('rpc_wls_module_action', {
                    p_tenant_id: tenant, p_company_id: company, p_module: module, p_action: command.action,
                    p_record_id: command.record, p_request_id: command.request, p_payload: command.payload,
                });
                if (error || !data || data.error) throw new Error(data?.error);
            });
            setNotice('Acción guardada.');
            setRefresh((value) => value + 1);
        } catch (cause) {
            setError(message(cause));
        } finally {
            setBusy(false);
        }
    };
    const submit = (action: string, record: string | null, event?: FormEvent<HTMLFormElement>) => {
        event?.preventDefault();
        if (busy) return;
        const values = event ? [...new FormData(event.currentTarget)].map(([key, value]) => [key, String(value).trim()]) : [];
        const payload = Object.fromEntries(values);
        if (module === 'inventory' && action === 'move' && payload.kind === 'shipment' && Number(payload.delta) > 0) {
            payload.delta = '-' + payload.delta;
        }
        if (module === 'commercial' && action === 'create') {
            for (const name of ['window_start', 'window_end']) {
                if (payload[name]) payload[name] = new Date(payload[name]).toISOString();
            }
        }
        const previous = !notice && last?.action === action && last.record === record &&
            JSON.stringify(last.payload) === JSON.stringify(payload);
        void run({ action, record, payload, request: previous ? last.request : crypto.randomUUID() });
    };
    return (
        <div className='mx-auto max-w-6xl space-y-5'>
            <PageHeader title={config.title} />
            {writable && page && <details className='erp-card p-4'>
                <summary className='cursor-pointer font-semibold'>{config.create}</summary>
                <form className='pt-4' onSubmit={(event) => submit('create', null, event)}>
                    <fieldset disabled={busy} className='grid gap-3 sm:grid-cols-2 lg:grid-cols-3'>
                        <CreateFields module={module} choices={page.choices ?? []}
                            priced={hasCompanyCapability('financial.full.read') && hasCompanyCapability('finance.write')} />
                        <div className='flex items-end'><Button type='submit' variant='primary'>Guardar registro</Button></div>
                    </fieldset>
                </form>
            </details>}
            <label className='erp-card flex flex-col gap-1 p-4 text-sm font-medium'>Buscar
                <input className={field} maxLength={100} value={query} onChange={(event) => {
                    setQuery(event.target.value); setOffset(0); setPage(null); setSelected('');
                }} />
            </label>
            {error && <Feedback error>{error}</Feedback>}
            {notice && <Feedback>{notice}</Feedback>}
            {last && <button disabled={busy} className={button} onClick={() => void run(last)}>Reenviar última acción</button>}
            {readError && <Feedback error>{readError}</Feedback>}
            {!page && !readError && <Feedback>Cargando registros…</Feedback>}
            {page && <ul className='erp-card divide-y'>
                {page.rows.map((item) =>
                    <li key={item.id} className='flex flex-wrap items-center justify-between gap-2 p-3 text-sm'>
                        <button type='button' className='min-w-0 text-left font-semibold text-primary underline [overflow-wrap:anywhere]' onClick={() => {
                            if (selected !== item.id) { setSelected(item.id); setDetail(undefined); setDetailError(''); }
                        }}>{item.label ?? item.sku}</button>
                        <span className='rounded-full border bg-surface px-2.5 py-1 text-xs font-semibold text-text-muted'>{item.sku && item.status !== 'blocked'
                            ? item.qty_on_hand + ' ' + (item.unit ?? '') : statuses[item.status] ?? item.status}</span>
                    </li>)}
                {!page.rows.length && <li className='p-4 text-sm'>Sin registros para esta búsqueda.</li>}
            </ul>}
            {page && (offset > 0 || page.has_more || (page.total ?? 0) > offset + 50) &&
                <div className='erp-toolbar'>
                    <button className={button} disabled={offset === 0} onClick={() => { setOffset(offset - 50); setSelected(''); }}>Anterior</button>
                    <button className={button} disabled={!page.has_more && (page.total ?? 0) <= offset + 50}
                        onClick={() => { setOffset(offset + 50); setSelected(''); }}>Siguiente</button>
                </div>}
            {row && page && <section aria-label='Detalle seleccionado' className='erp-card space-y-3 p-4'>
                <h2 className='font-semibold'>{row.label ?? row.sku}</h2>
                {row.reference && <p className='text-sm'>{row.reference}</p>}
                {row.description && <p className='text-sm'>{row.description}</p>}
                {row.operation_id && module === 'commercial' && <p className='text-sm'>Operación creada en esta empresa</p>}
                {row.price != null && <p className='text-sm'>{row.price} {row.currency}</p>}
                {detailError && <Feedback error>{detailError}</Feedback>}
                <RowActions module={module} row={row} writable={writable} page={page} busy={busy} submit={submit} detail={detail} />
            </section>}
        </div>
    );
}

export default function CompanyWorkflowsPage({ module }: { module: CompanyWorkflow }) {
    const tenant = useAuthStore((state) => state.activeTenant);
    const { mode, selectedIds } = useCompanyStore();
    const company = mode === 'company' ? selectedIds[0] : undefined;
    if (!tenant || !company || !hasCompanyCapability(workflows[module].read)) {
        return <Feedback error>Selecciona una empresa con permiso explícito para este módulo.</Feedback>;
    }
    return <Workspace tenant={tenant} company={company} module={module} />;
}
