import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent } from 'react';
import { AlertTriangle, Ban, Bell, FileOutput, Loader2, RefreshCw, X } from 'lucide-react';
import { getOperation360Data } from '@/services/operations.service';
import type { Operation, Operation360Data } from '@/types/operations';
import { OperationOverview } from './OperationOverview';
import { OperationExecution } from './OperationExecution';
import { OperationTimeline } from './OperationTimeline';
import { OperationIncidents } from './OperationIncidents';
import { OperationEvidence } from './OperationEvidence';
import { OperationCrossings } from './OperationCrossings';
import { formatOperatingMargin } from './operation360';
import { OperationEconomics } from './OperationEconomics';
import { OperationReadiness } from './OperationReadiness';
import { getOperationStatus } from './operationsControl';
import { Badge } from '@/components/Badge';
import { hasCompanyCapability } from '@/store/companyStore';
import { CompanyOperationalDocuments } from '@/components/company/CompanyOperationalDocuments';
import { CompanyEvidence } from '@/components/company/CompanyEvidence';
import { CompanyOperationEditor } from '@/components/company/CompanyOperationEditor';
import { CompanyTrackingLinks } from '@/components/company/CompanyTrackingLinks';
import { companyWorkflowActive } from '@/services/companyWorkflow.service';

type Tab =
    | 'overview'
    | 'execution'
    | 'timeline'
    | 'incidents'
    | 'documents'
    | 'evidence'
    | 'crossings'
    | 'economics';
const BASE_TABS: { value: Tab; label: string }[] = [
    { value: 'overview', label: 'Resumen' },
    { value: 'execution', label: 'EjecuciÃ³n' },
    { value: 'timeline', label: 'Timeline' },
    { value: 'incidents', label: 'Incidencias' },
    { value: 'documents', label: 'Documentos' },
    { value: 'evidence', label: 'Evidencias' },
    { value: 'economics', label: 'EconomÃ­a' },
];

export function Operation360Panel(
    {
        operation,
        canManage,
        canManageTracking,
        isAdmin,
        refreshKey,
        initialTab,
        onTabChange,
        onClose,
        onAssign,
        onGenerateTokens,
        onTransition,
        onOverrideCancel,
        onOperationsRefresh,
    }: {
        operation: Operation;
        canManage: boolean;
        canManageTracking: boolean;
        isAdmin: boolean;
        refreshKey: number;
        initialTab?: string | null;
        onTabChange?: (tab: Tab) => void;
        onClose: () => void;
        onAssign: () => void;
        onGenerateTokens: () => Promise<void>;
        onTransition: (status: string, expectedRevision?: number) => Promise<void>;
        onOverrideCancel: () => void;
        onOperationsRefresh: () => Promise<void>;
    },
) {
    const [tab, setTab] = useState<Tab>('overview');
    const [data, setData] = useState<Operation360Data | null>(null);
    const [loading, setLoading] = useState(true);
    const [actionLoading, setActionLoading] = useState(false);
    const [error, setError] = useState<string | null>(null);
    const closeButton = useRef<HTMLButtonElement>(null);
    useLayoutEffect(() => {
        const trigger = document.activeElement;
        closeButton.current?.focus();
        return () => {
            if (trigger instanceof HTMLElement && trigger.isConnected) trigger.focus({ preventScroll: true });
        };
    }, []);
    const financial = hasCompanyCapability('financial.full.read');
    const tabs = useMemo(() => {
        const result = BASE_TABS.filter((item) => item.value !== 'economics' || financial);
        if (operation.operation_scope === 'international') {
            result.push({ value: 'crossings', label: 'Cruces' });
        }
        return result;
    }, [operation.operation_scope, financial]);
    useEffect(() => {
        if (initialTab && tabs.some((item) => item.value === initialTab)) setTab(initialTab as Tab);
    }, [initialTab, tabs]);
    const load = useCallback(async (showSpinner = true) => {
        if (!operation.db_id) return;
        if (showSpinner) setLoading(true);
        setError(null);
        try {
            setData(await getOperation360Data(operation.db_id));
        } catch (cause) {
            setError(cause instanceof Error ? cause.message : 'No fue posible cargar Operation 360.');
        } finally {
            setLoading(false);
        }
    }, [operation.db_id]);
    useEffect(() => {
        void load();
    }, [load, refreshKey]);
    const refresh = async () => {
        await Promise.all([load(), onOperationsRefresh()]);
    };
    const transition = async (status: string) => {
        setActionLoading(true);
        setError(null);
        try {
            await onTransition(status, data?.operation.workflow_revision);
            await load();
        } catch (cause) {
            setError(cause instanceof Error ? cause.message : 'No fue posible cambiar el estado.');
        } finally {
            setActionLoading(false);
        }
    };
    const generate = async () => {
        setActionLoading(true);
        setError(null);
        try {
            await onGenerateTokens();
            await load();
        } catch (cause) {
            setError(cause instanceof Error ? cause.message : 'No fue posible generar las capabilities.');
        } finally {
            setActionLoading(false);
        }
    };
    const nextStatus: Record<string, string | undefined> = {
        draft: 'planned',
        planned: 'assigned',
        assigned: 'in_transit',
        in_transit: 'delivered',
        delivered: 'closed',
    };
    const status = getOperationStatus(data?.operation.status ?? operation.status);

    return (
        <div
            className='erp-dialog fixed inset-0 z-40 bg-slate-950/55 p-2 sm:p-4'
            role='dialog'
            aria-modal='true'
            aria-label={`Operation 360 ${operation.id}`}
            onKeyDown={(event: KeyboardEvent<HTMLDivElement>) => {
                if (event.key === 'Escape' && !event.defaultPrevented) { event.stopPropagation(); onClose(); }
                if (event.key !== 'Tab') return;
                const available = [...event.currentTarget.querySelectorAll<HTMLElement>(
                    'a[href], button:not(:disabled), input:not(:disabled):not([type=hidden]), select:not(:disabled), textarea:not(:disabled), [tabindex="0"]',
                )].filter(element => element.getClientRects().length > 0);
                const first = available[0];
                const last = available.at(-1);
                if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
                else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
            }}
        >
            <div className='erp-card ml-auto flex h-full w-full max-w-7xl flex-col overflow-hidden shadow-2xl'>
                <header className='flex flex-wrap items-center justify-between gap-2 border-b px-3 py-3 sm:px-5'>
                    <div className='min-w-0'>
                        <div className='flex flex-wrap items-center gap-2'>
                            <h2 className='min-w-0 break-words text-lg font-bold text-slate-900'>
                                Operation 360 Â· {operation.id}
                            </h2>
                            <Badge variant={status.variant}>{status.label}</Badge>
                        </div>
                        <p className='mt-1 text-xs text-slate-400'>
                            EjecuciÃ³n contratada y expediente operativo centralizado
                        </p>
                    </div>
                    <div className='flex items-center gap-2'>
                        <button
                            onClick={() => void refresh()}
                            className='rounded-lg border border-slate-200 p-2 text-slate-500'
                            title='Actualizar'
                        >
                            <RefreshCw size={16} />
                        </button>
                        <button
                            ref={closeButton}
                            onClick={onClose}
                            className='rounded-lg bg-slate-100 p-2 text-slate-600'
                            aria-label='Cerrar Operation 360'
                        >
                            <X size={18} />
                        </button>
                    </div>
                </header>
                <nav aria-label='Secciones de ficha operativa' className='erp-table-region flex shrink-0 gap-1 border-b px-3 py-2'>
                    {tabs.map((item) => (
                        <button
                            key={item.value}
                            aria-pressed={tab === item.value}
                            onClick={() => {
                                setTab(item.value);
                                onTabChange?.(item.value);
                            }}
                            className={`whitespace-nowrap rounded-lg px-3 py-2 text-xs font-bold ${tab === item.value
                                ? 'bg-primary text-on-primary'
                                : 'text-slate-500 hover:bg-slate-100'
                                }`}
                        >
                            {item.label}
                        </button>
                    ))}
                </nav>
                <div className='min-h-0 min-w-0 flex-1 overflow-y-auto overscroll-contain p-3 sm:p-6'>
                    {loading
                        ? (
                            <div className='flex h-full items-center justify-center gap-2 text-sm text-slate-400'>
                                <Loader2 className='animate-spin' />Cargando expediente operativoâ€¦
                            </div>
                        )
                        : error && !data
                            ? (
                                <div className='mx-auto max-w-xl rounded-2xl border border-red-200 bg-red-50 p-8 text-center'>
                                    <AlertTriangle className='mx-auto text-red-500' />
                                    <p className='mt-3 text-sm font-semibold text-red-700'>{error}</p>
                                    <button
                                        onClick={() => void load()}
                                        className='mt-4 rounded-lg bg-red-600 px-4 py-2 text-xs font-bold text-white'
                                    >
                                        Reintentar
                                    </button>
                                </div>
                            )
                            : data && (
                                <div className='space-y-5'>
                                    {error && (
                                        <div className='rounded-xl border border-red-200 bg-red-50 p-3 text-xs font-semibold text-red-700'>
                                            {error}
                                        </div>
                                    )}
                                    {tab === 'overview' && (
                                        <>
                                            <OperationOverview operation={data.operation} />
                                            <CompanyOperationEditor operation={data.operation} onRefresh={refresh} />
                                            <section className='border-t border-slate-100 pt-5'>
                                                <h3 className='mb-3 font-bold text-slate-800'>
                                                    Readiness de despacho y cierre
                                                </h3>
                                                <OperationReadiness
                                                    data={data}
                                                    canManageTracking={canManageTracking}
                                                    onGenerateTokens={() => void generate()}
                                                />
                                                {companyWorkflowActive() && data.operation.db_id && (
                                                    <CompanyTrackingLinks
                                                        operationId={data.operation.db_id}
                                                        onChange={() => load(false)}
                                                    />
                                                )}
                                            </section>
                                            {canManage && (!companyWorkflowActive() || hasCompanyCapability('operations.transition')) && (
                                                <div className='flex flex-wrap gap-2 border-t border-slate-100 pt-5'>
                                                    {nextStatus[data.operation.status] && (
                                                        <button
                                                            disabled={actionLoading}
                                                            onClick={() =>
                                                                void transition(
                                                                    nextStatus[data.operation.status]!,
                                                                )}
                                                            className='rounded-xl bg-primary px-4 py-2.5 text-xs font-bold text-white'
                                                        >
                                                            Avanzar a {getOperationStatus(
                                                                nextStatus[data.operation.status]!,
                                                            ).label}
                                                        </button>
                                                    )}
                                                    {isAdmin && data.operation.status !== 'cancelled' &&
                                                        data.operation.status !== 'closed' && (
                                                            <button
                                                                onClick={onOverrideCancel}
                                                                className='inline-flex items-center gap-2 rounded-xl bg-red-50 px-4 py-2.5 text-xs font-bold text-red-700'
                                                            >
                                                                <Ban size={14} />CancelaciÃ³n con motivo
                                                            </button>
                                                        )}
                                                </div>
                                            )}
                                            <div className='grid gap-3 border-t border-slate-100 pt-5 md:grid-cols-2'>
                                                <div className='rounded-xl border border-dashed border-slate-300 p-4'>
                                                    <div className='flex items-center gap-2'>
                                                        <Bell size={16} className='text-slate-500' />
                                                        <p className='text-xs font-bold text-slate-700'>
                                                            Notificaciones internas
                                                        </p>
                                                    </div>
                                                    <p className='mt-2 text-xs text-slate-500'>
                                                        Consulta las alertas de la empresa desde el centro de notificaciones.
                                                    </p>
                                                </div>
                                                <div className='rounded-xl border border-dashed border-slate-300 p-4'>
                                                    <div className='flex items-center gap-2'>
                                                        <FileOutput size={16} className='text-slate-500' />
                                                        <p className='text-xs font-bold text-slate-700'>
                                                            Expediente documental
                                                        </p>
                                                    </div>
                                                    <p className='mt-2 text-xs text-slate-500'>
                                                        Consulta los archivos autorizados, sus versiones y los requisitos de esta operaciÃ³n.
                                                    </p>
                                                </div>
                                            </div>
                                        </>
                                    )}
                                    {tab === 'execution' && (
                                        <OperationExecution
                                            data={data}
                                            canManage={canManage}
                                            onAssign={onAssign}
                                            onRefresh={refresh}
                                        />
                                    )}
                                    {tab === 'timeline' && <OperationTimeline data={data} />}
                                    {tab === 'incidents' && (
                                        <OperationIncidents
                                            data={data}
                                            canManage={canManage && (!companyWorkflowActive() || hasCompanyCapability('operations.edit'))}
                                            isAdmin={isAdmin}
                                            onRefresh={refresh}
                                        />
                                    )}
                                    {tab === 'documents' && (
                                        <CompanyOperationalDocuments data={data} onRefresh={refresh} />
                                    )}
                                    {tab === 'evidence' && (
                                        companyWorkflowActive() ? <CompanyEvidence data={data} canManage={canManage && hasCompanyCapability('operations.evidence.write')} onRefresh={refresh} /> : <OperationEvidence
                                            data={data}
                                            canManage={canManage}
                                            onRefresh={refresh}
                                        />
                                    )}
                                    {tab === 'crossings' && (
                                        <OperationCrossings
                                            data={data}
                                            canManage={canManage && (!companyWorkflowActive() || hasCompanyCapability('operations.edit'))}
                                            onRefresh={refresh}
                                        />
                                    )}
                                    {tab === 'overview' && <p className='my-3 rounded-xl border p-3 text-sm'>Margen operativo Â· {formatOperatingMargin(data.operation.operating_margin_percent)}</p>}
                                    {tab === 'economics' && financial && <OperationEconomics data={data} />}
                                </div>
                            )}
                </div>
            </div>
        </div>
    );
}
