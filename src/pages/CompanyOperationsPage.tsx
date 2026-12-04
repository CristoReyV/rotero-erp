import { useSearchParams } from 'react-router-dom';
import { useEffect, useRef, useState } from 'react';
import { supabase } from '@/lib/supabase';
import { OperationsTable } from '@/components/operations/OperationsTable';
import { Operation360Panel } from '@/components/operations/Operation360Panel';
import { CompanyOperationHistory } from '@/components/operations/CompanyOperationHistory';
import { deliveryCsv, type DeliveryPage, deliveryPage } from '@/services/companyDelivery.service';
import { type DbOperation, mapDbOperationToUI } from '@/services/operationsContracts';
import { useAuthStore } from '@/store/authStore';
import { hasCompanyCapability } from '@/store/companyStore';
import { downloadCsvContent } from '@/utils/csv';
import type { Operation } from '@/types/operations';
import { AssignmentDrawer } from '@/components/operations/AssignmentDrawer';
import { getOperation, transitionOperationStatus } from '@/services/operations.service';
import { SmartSegmentedControl } from '@/components/ui/SmartSegmentedControl';
import { PageHeader } from '@/components/PageHeader';
import { Button } from '@/components/ui/Button';
import { Card, Feedback } from '@/components/ui/Surface';

const views = [
    { value: 'active', label: 'Operaciones activas' },
    { value: 'historical', label: 'Histórico' },
] as const;

export default function CompanyOperationsPage() {
    const [historical, setHistorical] = useState(false);
    return (
        <div className="space-y-4">
            <Card className="p-2">
                <SmartSegmentedControl label="Vistas de Operaciones" value={historical ? 'historical' : 'active'}
                    options={views} onChange={view => setHistorical(view === 'historical')} />
            </Card>
            {historical ? <CompanyOperationHistory /> : <ActiveCompanyOperations />}
        </div>
    );
}

function ActiveCompanyOperations() {
    const [params, setParams] = useSearchParams();
    const deepLink = params.get('operation_id') ?? params.get('operationId');
    const tenant = useAuthStore((state) => state.activeTenant);
    const role = useAuthStore((state) => state.getRole());
    const [search, setSearch] = useState('');
    const [cursor, setCursor] = useState<string | null>(null);
    const [page, setPage] = useState<DeliveryPage | null>(null);
    const [selected, setSelected] = useState<Operation | null>(null);
    const [assigning, setAssigning] = useState<Operation | null>(null);
    const [error, setError] = useState('');
    const [loading, setLoading] = useState(false);
    const [revision, setRevision] = useState(0);
    const createRequest = useRef(crypto.randomUUID());
    const [creating, setCreating] = useState(false);
    const [busy, setBusy] = useState(false);
    const allowed = hasCompanyCapability('operations.read');
    const capture = (role === 'admin' || role === 'operator') && hasCompanyCapability('operations.capture');
    const manage = (role === 'admin' || role === 'operator') &&
        ['operations.edit', 'operations.plan', 'operations.assign', 'operations.transition', 'operations.evidence.write']
            .some(hasCompanyCapability);
    useEffect(() => {
        if (!tenant || !allowed) return;
        let active = true;
        setLoading(true);
        setPage(null);
        setError('');
        void deliveryPage(tenant, 'operations', search, cursor).then((result) => {
            if (active) setPage(result);
        }, () => {
            if (active) setError('No fue posible cargar las operaciones autorizadas.');
        })
            .finally(() => {
                if (active) setLoading(false);
            });
        return () => {
            active = false;
        };
    }, [tenant, allowed, search, cursor, revision]);
    useEffect(() => {
        if (!tenant || !allowed || !deepLink) return;
        let active = true;
        void getOperation(deepLink).then((operation) => { if (active) setSelected(operation); }, () => { if (active) setError('La operación solicitada no está disponible en este alcance.'); });
        return () => { active = false; };
    }, [tenant, allowed, deepLink]);
    const select = (operation: Operation | null) => {
        setSelected(operation);
        const next = new URLSearchParams(params);
        next.delete('operationId');
        if (operation?.db_id) next.set('operation_id', operation.db_id); else { next.delete('operation_id'); next.delete('tab'); }
        setParams(next, { replace: true });
    };
    const exportCsv = async () => {
        if (!tenant) return;
        try {
            downloadCsvContent(await deliveryCsv(tenant, 'operations', search), 'operaciones-empresa.csv');
        } catch (cause) {
            setError(cause instanceof Error ? cause.message : 'No fue posible exportar.');
        }
    };
    const create = async (form: HTMLFormElement) => {
        if (!tenant || busy) return;
        const fields = new FormData(form);
        setBusy(true);
        setError('');
        try {
            const { data, error: failure } = await supabase.rpc('rpc_delivery_create_operation_once', {
                p_request_id: createRequest.current,
                p_tenant_id: tenant,
                p_reference: fields.get('reference'),
                p_route: fields.get('route'),
                p_customer: fields.get('customer'),
                p_destination_city: fields.get('destination'),
            });
            if (failure || data?.error) throw new Error('capture_failed');
            createRequest.current = crypto.randomUUID();
            setCreating(false);
            setCursor(null);
            setRevision((value) => value + 1);
        } catch {
            setError('No se pudo confirmar la operación. Actualiza el listado antes de reintentar.');
        } finally {
            setBusy(false);
        }
    };
    if (!allowed) return <Feedback error>Sin capacidad de lectura operativa para esta empresa.</Feedback>;
    return (
        <div className='space-y-5'>
            <PageHeader title='Operaciones'
                subtitle='Sólo registros con empresa resuelta. Los históricos pendientes de conciliación quedan fuera de estos totales.'
                actions={<>
                    <Button onClick={() => setRevision((value) => value + 1)}>Actualizar</Button>
                    {hasCompanyCapability('export.operational') && (
                        <Button onClick={() => void exportCsv()}>
                            Exportar CSV
                        </Button>
                    )}
                    {capture && (
                        <Button variant='primary' aria-expanded={creating} onClick={() => setCreating((value) => !value)}>Nueva operación</Button>
                    )}
                </>}
            />
            <input
                aria-label='Buscar operaciones'
                placeholder='Referencia, ruta, cliente o proveedor'
                value={search}
                onChange={(event) => {
                    setSearch(event.target.value);
                    setCursor(null);
                    setSelected(null);
                }}
                className='w-full rounded-xl border bg-surface-card p-3'
            />
            {loading && <Feedback>Cargando…</Feedback>}
            {error && <Feedback error>{error}</Feedback>}
            {creating && (
                <form
                    className='erp-card space-y-3 p-4 sm:p-5'
                    onChange={() => { createRequest.current = crypto.randomUUID(); }}
                    onSubmit={(event) => {
                        event.preventDefault();
                        void create(event.currentTarget);
                    }}
                >
                    <h2 className='font-bold'>Nueva operación planeada</h2>
                    <div className='grid gap-3 sm:grid-cols-2'>
                        {[['reference', 'Referencia', true], ['customer', 'Cliente', false], [
                            'route',
                            'Ruta',
                            false,
                        ], ['destination', 'Ciudad destino', false]].map(([name, label, required]) => (
                            <label key={String(name)} className='text-sm'>
                                {label}
                                <input
                                    name={String(name)}
                                    disabled={busy}
                                    required={Boolean(required)}
                                    maxLength={name === 'route' ? 500 : 160}
                                    className='erp-field mt-1 block w-full rounded-xl border bg-surface-card p-2.5'
                                />
                            </label>
                        ))}
                    </div>
                    <Button
                        variant='primary'
                        type='submit'
                        disabled={busy}
                    >
                        Guardar operación
                    </Button>
                </form>
            )}
            {page && (
                <>
                    <p className='text-sm'>{page.total} operaciones en este alcance</p>
                    <OperationsTable
                        operations={page.items.map((item) => mapDbOperationToUI(item as DbOperation))}
                        selectedId={selected?.id ?? null}
                        onSelect={select}
                    />
                    <div className='erp-toolbar'>
                        <Button disabled={!cursor} onClick={() => setCursor(null)}>Primera página</Button>
                        <Button disabled={!page.next_cursor} onClick={() => setCursor(page.next_cursor)}>
                            Siguiente página
                        </Button>
                    </div>
                </>
            )}
            {selected && (
                <div key={selected.db_id}>
                    <Operation360Panel
                        operation={selected}
                        canManage={manage}
                        canManageTracking={false}
                        isAdmin={false}
                        refreshKey={revision}
                        initialTab={params.get('tab')}
                        onClose={() => select(null)}
                        onAssign={() => {
                            if (!selected.db_id) return;
                            void getOperation(selected.db_id).then(setAssigning).catch(() => setError('Actualiza la ficha antes de asignar.'));
                        }}
                        onGenerateTokens={async () => undefined}
                        onTransition={async (status, expectedRevision) => {
                            if (!selected.db_id) return;
                            await transitionOperationStatus(selected.db_id, status, expectedRevision);
                            setRevision((value) => value + 1);
                        }}
                        onOverrideCancel={() => undefined}
                        onOperationsRefresh={async () => setRevision((value) => value + 1)}
                    />
                </div>
            )}
            <AssignmentDrawer isOpen={Boolean(assigning)} operation={assigning}
                onClose={() => setAssigning(null)}
                onAssigned={() => { setAssigning(null); setRevision((value) => value + 1); }} />
        </div>
    );
}
