import { formatOperatingMargin } from '@/components/operations/operation360';
import { lazy, Suspense, useEffect, useRef, useState, type FormEvent } from 'react';
import { PageHeader } from '@/components/PageHeader';
import { Button } from '@/components/ui/Button';
import { Card, Feedback } from '@/components/ui/Surface';
import { supabase } from '@/lib/supabase';
import { useAuthStore } from '@/store/authStore';
import { useCompanyStore } from '@/store/companyStore';
import { MONITOR_SOURCES, MONITOR_STATES, canOpenMonitoring, prepareMonitorReport, type MonitorSource, type MonitorState } from '@/services/trackingMonitoring';

const MonitoringMap = lazy(() => import('@/components/company/MonitoringMap'));
const fieldClass = 'w-full rounded-xl border border-control-border bg-surface px-3 py-2.5';
const PAGE_SIZE = 30;
const dateFormatter = new Intl.DateTimeFormat('es-MX', { dateStyle: 'medium', timeStyle: 'short' });
const timeZone = dateFormatter.resolvedOptions().timeZone;
const formatDate = (value: string) => dateFormatter.format(new Date(value));

type Scope = { p_tenant: string; p_company: string };
type OperationStub = { id: string; reference_code: string; route_summary: string | null; status: string; assignment_id?: string | null };
type Position = { lat: number | null; lng: number | null; accuracy_m: number | null; observed_at: string; location_text: string | null; source: MonitorSource };
type Report = Position & { id: string; published_at: string; travel_state: MonitorState; note: string | null; author: string };
type Page<T> = { items: T[]; has_more: boolean };
type Detail = {
    operation: OperationStub & { unit_reference: string | null }; history: Page<Report>; last_location: Position | null;
    operating_margin_percent?: number | null;
    assignment_id: string | null; monitor_user_id: string | null; can_publish: boolean; can_assign: boolean;
    candidates: Array<{ user_id: string; display_name: string }>;
};

const errors: Record<string, string> = {
    unauthorized: 'El envío no está disponible para tu empresa o tu asignación.',
    assignment_changed: 'La asignación cambió. Actualiza el envío antes de continuar.',
    ineligible_monitor: 'La persona seleccionada ya no tiene acceso vigente de Monitoreo a esta empresa.',
    invalid_report: 'Revisa la hora, la ubicación y la fuente del reporte.',
    request_conflict: 'La solicitud ya se usó con otros datos. Actualiza el historial antes de volver a publicar.',
    operation_inactive: 'El envío ya no admite cambios de Monitoreo.',
};

class MonitoringError extends Error {
    constructor(message: string, readonly code?: string) { super(message); }
}
async function monitorRpc<T>(name: string, input: Record<string, unknown>): Promise<T> {
    const { data, error } = await supabase.rpc(name, input);
    if (error || !data) throw new MonitoringError('No fue posible conectar con Monitoreo. Puedes reintentar.');
    if (data.error) throw new MonitoringError(errors[data.error] ?? 'No fue posible completar la acción.', data.error);
    return data as T;
}
const errorLabel = (cause: unknown) => cause instanceof MonitoringError ? cause.message : 'No fue posible completar la acción de Monitoreo.';

export default function CompanyMonitoringPage() {
    const tenant = useAuthStore(state => state.activeTenant);
    const role = useAuthStore(state => state.getRole());
    const scope = useCompanyStore(state => state.phase === 'ready' && state.mode === 'company'
        ? state.companies.find(company => company.id === state.selectedIds[0]) : undefined);
    const epoch = useCompanyStore(state => state.epoch);
    const allowed = canOpenMonitoring(role, scope?.capabilities);

    return <div className="space-y-4">
        <PageHeader title="Tracking · Monitoreo" subtitle="Consulta los envíos a tu cargo y comparte reportes con tu equipo." />
        {tenant && scope && allowed ? <div key={tenant + ':' + scope.id + ':' + epoch}>
            <MonitoringWorkspace scope={{ p_tenant: tenant, p_company: scope.id }} />
        </div> :
            <Feedback>Selecciona una empresa donde tengas acceso de Monitoreo o administración de Tracking.</Feedback>}
    </div>;
}

function PageButtons({ offset, more, onChange }: { offset: number; more: boolean; onChange: (offset: number) => void }) {
    if (!offset && !more) return null;
    return <div className="flex flex-wrap gap-2">
        <Button disabled={!offset} onClick={() => onChange(Math.max(0, offset - PAGE_SIZE))}>Anterior</Button>
        <Button disabled={!more} onClick={() => onChange(offset + PAGE_SIZE)}>Siguiente</Button>
    </div>;
}

function MonitoringWorkspace({ scope }: { scope: Scope }) {
    const [query, setQuery] = useState('');
    const [offset, setOffset] = useState(0);
    const [queue, setQueue] = useState<Page<OperationStub> | null>(null);
    const [selected, setSelected] = useState<string | null>(null);
    const [revision, setRevision] = useState(0);
    const [error, setError] = useState('');
    const { p_tenant, p_company } = scope;

    useEffect(() => {
        let current = true;
        setQueue(null);
        setError('');
        void monitorRpc<Page<OperationStub>>('rpc_wls_monitor_queue', { p_tenant, p_company, p_query: query, p_offset: offset })
            .then(page => { if (current) setQueue(page); }, cause => { if (current) setError(errorLabel(cause)); });
        return () => { current = false; };
    }, [p_tenant, p_company, query, offset, revision]);

    return <div className="grid min-w-0 items-start gap-4 xl:grid-cols-[minmax(240px,360px)_minmax(0,1fr)]">
        <Card className="min-w-0 space-y-3 p-4">
            <form className="space-y-2" onSubmit={event => {
                event.preventDefault();
                setQuery(String(new FormData(event.currentTarget).get('search') ?? ''));
                setOffset(0);
                setRevision(value => value + 1);
            }}>
                <label className="block font-semibold" htmlFor="monitoring-search">Buscar envío</label>
                <input id="monitoring-search" name="search" maxLength={100} className={fieldClass} placeholder="Folio o ruta" />
                <div className="flex flex-wrap gap-2">
                    <Button type="submit">Buscar</Button>
                    <Button onClick={() => setRevision(value => value + 1)}>Actualizar envíos</Button>
                </div>
            </form>
            {error ? <><Feedback error>{error}</Feedback><Button onClick={() => setRevision(value => value + 1)}>Reintentar</Button></> :
                !queue ? <p role="status">Cargando envíos…</p> :
                <>
                    {!queue.items.length && <p className="text-sm text-text-muted">No hay envíos para mostrar con este filtro.</p>}
                    <ul className="space-y-2">
                        {queue.items.map(op => <li key={op.id}>
                            <Button className="w-full text-left" aria-pressed={selected === op.id} onClick={() => setSelected(op.id)}>
                                <span className="block min-w-0 break-words">
                                    <strong className="block">{op.reference_code}</strong>
                                    <span className="block text-xs">{op.route_summary || 'Ruta por confirmar'}</span>
                                    {op.assignment_id === null && <span className="block text-xs">Sin responsable de Monitoreo</span>}
                                </span>
                            </Button>
                        </li>)}
                    </ul>
                    <PageButtons offset={offset} more={queue.has_more} onChange={setOffset} />
                </>}
        </Card>
        {selected ? <div key={selected} className="min-w-0"><ShipmentMonitoring scope={scope} operationId={selected}
            onAssignment={() => setRevision(value => value + 1)} /></div> :
            <Feedback>Selecciona un envío para consultar su historial.</Feedback>}
    </div>;
}

function ShipmentMonitoring({ scope, operationId, onAssignment }: { scope: Scope; operationId: string; onAssignment: () => void }) {
    const [detail, setDetail] = useState<Detail | null>(null);
    const [offset, setOffset] = useState(0);
    const [revision, setRevision] = useState(0);
    const [error, setError] = useState('');
    const [notice, setNotice] = useState('');
    const [refreshFailed, setRefreshFailed] = useState(false);
    const { p_tenant, p_company } = scope;

    function refresh() { setOffset(0); setRevision(value => value + 1); }

    useEffect(() => {
        let current = true;
        let inFlight = false;
        setDetail(null);
        setError('');
        setRefreshFailed(false);

        const load = async (initial: boolean) => {
            if (inFlight || (!initial && document.visibilityState !== 'visible')) return;
            inFlight = true;
            try {
                const result = await monitorRpc<Detail>('rpc_wls_monitor_detail', {
                    p_tenant, p_company, p_operation: operationId, p_offset: offset,
                });
                if (current) { setDetail(result); setRefreshFailed(false); setError(''); }
            } catch (cause) {
                if (!current) return;
                if (initial || (cause instanceof MonitoringError && cause.code === 'unauthorized')) {
                    setDetail(null);
                    setError(errorLabel(cause));
                } else setRefreshFailed(true);
            } finally { inFlight = false; }
        };
        void load(true);
        const recheck = () => void load(false);
        const poll = window.setInterval(recheck, 30000);
        document.addEventListener('visibilitychange', recheck);
        return () => {
            current = false;
            window.clearInterval(poll);
            document.removeEventListener('visibilitychange', recheck);
        };
    }, [p_tenant, p_company, operationId, offset, revision]);

    if (error) return <div className="space-y-2"><Feedback error>{error}</Feedback><Button onClick={refresh}>Reintentar</Button></div>;
    if (!detail) return <p role="status">Cargando reportes del envío…</p>;
    const base = { ...scope, p_operation: operationId };
    const location = detail.last_location;

    return <div className="min-w-0 space-y-4">
        <Card className="space-y-3 p-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="min-w-0"><h2 className="break-words text-lg font-bold">{detail.operation.reference_code}</h2>
                    <p className="break-words text-sm text-text-muted">{detail.operation.route_summary || 'Ruta por confirmar'}</p>
                    <p className="text-sm">Margen operativo · {formatOperatingMargin(detail.operating_margin_percent)}</p>
                    {detail.operation.unit_reference && <p className="break-words text-sm">Unidad: {detail.operation.unit_reference}</p>}</div>
                <Button onClick={refresh}>Actualizar</Button>
            </div>
            {location ? <LastPosition location={location} /> :
                <p className="text-sm text-text-muted">Todavía no hay una ubicación con coordenadas.</p>}
        </Card>
        {refreshFailed && <Feedback>No se pudo actualizar el historial. Se muestran los últimos datos recibidos.</Feedback>}
        {notice && <Feedback>{notice}</Feedback>}
        {detail.can_assign && <AssignmentForm detail={detail} base={base} onSaved={() => {
            setNotice('Asignación actualizada.'); onAssignment(); refresh();
        }} />}
        {detail.can_publish && offset === 0 && <div key={detail.assignment_id}><ReportForm detail={detail} base={base}
            onSaved={message => { setNotice(message); refresh(); }} /></div>}
        <Card className="space-y-3 p-4">
            <h3 className="font-semibold">Historial de Monitoreo</h3>
            {!detail.history.items.length && <p className="text-sm text-text-muted">Sin reportes en esta página.</p>}
            <ol className="space-y-3">
                {detail.history.items.map(item => <li key={item.id} className="min-w-0 space-y-1 rounded-xl border border-tech-border p-3">
                    <div className="flex flex-wrap items-center justify-between gap-1 text-sm">
                        <strong>{MONITOR_STATES[item.travel_state]}</strong>
                        <time dateTime={item.observed_at}>{formatDate(item.observed_at)}</time>
                    </div>
                    {item.location_text && <p className="break-words">{item.location_text}</p>}
                    {item.lat !== null && item.lng !== null && <p className="break-words text-sm tabular-nums">{item.lat}, {item.lng}</p>}
                    {item.note && <p className="whitespace-pre-wrap break-words text-sm">{item.note}</p>}
                    <p className="break-words text-xs text-text-muted">
                        {MONITOR_SOURCES[item.source]} · Publicó {item.author} el {formatDate(item.published_at)}
                    </p>
                </li>)}
            </ol>
            <PageButtons offset={offset} more={detail.history.has_more} onChange={setOffset} />
        </Card>
    </div>;
}

function LastPosition({ location }: { location: Position }) {
    const [showMap, setShowMap] = useState(false);
    if (location.lat === null || location.lng === null) return null;
    const supported = Math.abs(location.lat) <= 85.05112878;
    return <div className="space-y-2 border-t border-tech-border pt-3">
        <h3 className="font-semibold">Última posición con coordenadas</h3>
        <p className="break-words text-sm">{location.location_text || [location.lat, location.lng].join(', ')}</p>
        <p className="text-xs text-text-muted">
            Observada {formatDate(location.observed_at)} · {MONITOR_SOURCES[location.source]}
            {location.accuracy_m !== null ? ` · Precisión reportada: ±${location.accuracy_m} m` : ' · Precisión no informada'}
        </p>
        {supported && <Button aria-expanded={showMap} onClick={() => setShowMap(value => !value)}>
            {showMap ? 'Ocultar mapa' : 'Cargar mapa de la zona'}
        </Button>}
        {supported && showMap && <Suspense fallback={<p role="status">Cargando mapa…</p>}>
            <MonitoringMap coordinate={{ lat: location.lat, lng: location.lng }} accuracy={location.accuracy_m} />
        </Suspense>}
    </div>;
}

type OperationScope = Scope & { p_operation: string };

function AssignmentForm({ detail, base, onSaved }: { detail: Detail; base: OperationScope; onSaved: () => void }) {
    const [busy, setBusy] = useState(false);
    const [error, setError] = useState('');
    const locked = useRef(false);
    const current = detail.monitor_user_id;
    const submit = async (event: FormEvent<HTMLFormElement>) => {
        event.preventDefault();
        if (locked.current) return;
        const monitor = String(new FormData(event.currentTarget).get('monitor') ?? '') || null;
        setBusy(true); setError(''); locked.current = true;
        try {
            await monitorRpc('rpc_wls_monitor_assign', { ...base, p_expected_assignment: detail.assignment_id, p_monitor: monitor });
            onSaved();
        } catch (cause) { setError(errorLabel(cause)); }
        finally { setBusy(false); locked.current = false; }
    };
    return <Card className="space-y-2 p-4">
        <form className="space-y-2" onSubmit={submit}>
            <label className="block font-semibold" htmlFor="monitor-assignee">Responsable de Monitoreo</label>
            <select key={detail.assignment_id ?? 'none'} id="monitor-assignee" name="monitor" defaultValue={current ?? ''} className={fieldClass} disabled={busy}>
                <option value="">Sin asignar</option>
                {current && !detail.candidates.some(candidate => candidate.user_id === current) &&
                    <option value={current} disabled>Asignación actual sin acceso vigente</option>}
                {detail.candidates.map(candidate => <option key={candidate.user_id} value={candidate.user_id}>
                    {candidate.display_name} · {candidate.user_id.slice(-8)}
                </option>)}
            </select>
            {!detail.candidates.length && <p className="text-sm text-text-muted">No hay personas con permiso vigente de Monitoreo en esta empresa.</p>}
            <Button type="submit" disabled={busy}>{busy ? 'Guardando…' : 'Guardar asignación'}</Button>
        </form>
        {error && <Feedback error>{error}</Feedback>}
    </Card>;
}

function localNow() {
    const date = new Date();
    return new Date(date.getTime() - date.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
}
function ReportForm({ detail, base, onSaved }: { detail: Detail; base: OperationScope; onSaved: (message: string) => void }) {
    const [source, setSource] = useState<MonitorSource>('reported');
    const [busy, setBusy] = useState(false);
    const [error, setError] = useState('');
    const locked = useRef(false);
    const request = useRef<{ id: string; payload: ReturnType<typeof prepareMonitorReport> } | null>(null);

    const submit = async (event: FormEvent<HTMLFormElement>) => {
        event.preventDefault();
        if (locked.current || !detail.assignment_id) return;
        const values = new FormData(event.currentTarget);
        const field = (name: string) => String(values.get(name) ?? '');
        setError('');
        let payload: ReturnType<typeof prepareMonitorReport>;
        try {
            payload = prepareMonitorReport({
                observedAt: field('observed'), state: field('state'), source: field('source'),
                location: field('location'), note: field('note'),
                latitude: field('latitude'), longitude: field('longitude'), accuracy: field('accuracy'),
            });
        } catch (cause) { setError(cause instanceof Error ? cause.message : 'Revisa los datos del reporte.'); return; }
        if (request.current && JSON.stringify(payload) !== JSON.stringify(request.current.payload)) {
            setError('La publicación anterior quedó sin confirmar. Reintenta con los mismos datos o actualiza el historial antes de capturar otro reporte.');
            return;
        }
        request.current ??= { id: crypto.randomUUID(), payload };
        setBusy(true); locked.current = true;
        try {
            const result = await monitorRpc<{ duplicate: boolean }>('rpc_wls_monitor_publish', {
                ...base, p_assignment: detail.assignment_id, p_request: request.current.id, ...payload,
            });
            request.current = null;
            onSaved(result.duplicate ? 'El reporte ya estaba registrado.' : 'Reporte publicado para el equipo.');
        } catch (cause) {
            if (cause instanceof MonitoringError && cause.code && cause.code !== 'request_conflict') request.current = null;
            setError(errorLabel(cause));
        } finally { setBusy(false); locked.current = false; }
    };

    return <Card className="space-y-3 p-4">
        <h3 className="font-semibold">Publicar actualización</h3>
        <p className="text-sm text-text-muted">El reporte es interno y conserva la hora en que observaste el envío. No cambia su estado operativo.</p>
        <form onSubmit={submit}>
            <fieldset disabled={busy} className="grid min-w-0 gap-3 sm:grid-cols-2">
                <label className="min-w-0 text-sm">Estado reportado
                    <select className={fieldClass} name="state">{Object.entries(MONITOR_STATES).map(([value, label]) =>
                        <option key={value} value={value}>{label}</option>)}</select>
                </label>
                <label className="min-w-0 text-sm">Fuente
                    <select className={fieldClass} value={source} onChange={event => setSource(event.target.value as MonitorSource)} name="source">
                        {Object.entries(MONITOR_SOURCES).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
                    </select>
                </label>
                <label className="min-w-0 text-sm sm:col-span-2">Hora observada ({timeZone})
                    <input className={fieldClass} name="observed" type="datetime-local" defaultValue={localNow()} required />
                </label>
                <label className="text-sm sm:col-span-2">Lugar o referencia
                    <input className={fieldClass} name="location" maxLength={160} placeholder="Ej. En espera en el acceso a terminal" />
                </label>
                <label className="min-w-0 text-sm">Latitud (opcional)
                    <input className={fieldClass} name="latitude" inputMode="decimal" maxLength={24} placeholder="19.432608" />
                </label>
                <label className="min-w-0 text-sm">Longitud (opcional)
                    <input className={fieldClass} name="longitude" inputMode="decimal" maxLength={24} placeholder="-99.133209" />
                </label>
                {source === 'provider_gps' && <label className="text-sm sm:col-span-2">Precisión que reporta el GPS, en metros (opcional)
                    <input className={fieldClass} name="accuracy" inputMode="decimal" maxLength={14} />
                </label>}
                <label className="text-sm sm:col-span-2">Nota (opcional)
                    <textarea className={fieldClass} name="note" rows={3} maxLength={1000} />
                </label>
                <div className="sm:col-span-2"><Button type="submit" variant="primary">{busy ? 'Publicando…' : 'Publicar reporte'}</Button></div>
            </fieldset>
        </form>
        {error && <Feedback error>{error}</Feedback>}
    </Card>;
}
