import { hasCompanyCapability, useCompanyStore } from '@/store/companyStore';
import { BadgeDollarSign, Building2, Database, FilePlus2, FileSearch, Landmark, Search, Truck, Upload, Wallet, X } from 'lucide-react';
import { useEffect, useMemo, useRef, useState, type KeyboardEvent as ReactKeyboardEvent } from 'react';
import { useNavigate } from 'react-router-dom';
import { createPortal } from 'react-dom';
import type { ProductRole } from '@/constants/roles';
import { globalSearch } from '@/services/executive.service';
import { searchCompliance } from '@/services/compliance.service';
import { searchClaims } from '@/services/claims.service';

interface Action { id: string; label: string; subtitle: string; route: string; icon: typeof Search }
const adminActions: Action[] = [
    { id: 'quote', label: 'Nueva cotización', subtitle: 'Abrir Commercial 360', route: '/commercial?view=quotes&action=new-quote', icon: FilePlus2 },
    { id: 'customer', label: 'Nuevo cliente', subtitle: 'Directorio comercial', route: '/commercial?view=clients&action=new-customer', icon: Building2 },
    { id: 'provider', label: 'Nuevo proveedor', subtitle: 'Red operativa', route: '/commercial?view=providers&action=new-provider', icon: Truck },
    { id: 'buy-rate', label: 'Nueva tarifa proveedor', subtitle: 'BUY · precio contratado', route: '/commercial?view=rates&action=new-buy-rate', icon: BadgeDollarSign },
    { id: 'sell-rate', label: 'Nueva tarifa cliente', subtitle: 'SELL · precio negociado', route: '/commercial?view=rates&action=new-sell-rate', icon: BadgeDollarSign },
    { id: 'rates', label: 'Buscar tarifas', subtitle: 'Carriles y versiones vigentes', route: '/commercial?view=rates', icon: Search },
    { id: 'compliance', label: 'Cumplimiento y contratos', subtitle: 'Matriz, vencimientos y Partner360', route: '/commercial?view=compliance', icon: FileSearch },
    { id: 'new-claim', label: 'Nueva reclamación', subtitle: 'Claims & Customer Service 360', route: '/claims?action=new', icon: FilePlus2 },
    { id: 'search-claims', label: 'Buscar reclamación', subtitle: 'Folio, operación, cliente o proveedor', route: '/claims', icon: Search },
    { id: 'critical-claims', label: 'Reclamaciones críticas', subtitle: 'Atención inmediata Admin', route: '/claims?view=critical', icon: FileSearch },
    { id: 'open-customer', label: 'Abrir cliente', subtitle: 'Partner 360 comercial', route: '/commercial?view=clients', icon: Building2 },
    { id: 'open-provider', label: 'Abrir proveedor', subtitle: 'Partner 360 comercial', route: '/commercial?view=providers', icon: Truck },
    { id: 'ar', label: 'Nueva AR', subtitle: 'Cuenta por cobrar', route: '/finance?view=ar&action=new', icon: Landmark },
    { id: 'ap', label: 'Nueva AP', subtitle: 'Cuenta por pagar', route: '/finance?view=ap&action=new', icon: Wallet },
    { id: 'operations', label: 'Operations', subtitle: 'Control Center', route: '/operations', icon: Truck },
    { id: 'documents', label: 'Documents', subtitle: 'Expediente 360', route: '/documents', icon: FileSearch },
    { id: 'import-customers', label: 'Importar clientes', subtitle: 'CSV seguro · Data Operations', route: '/data?view=import&entity=customers', icon: Upload },
    { id: 'import-providers', label: 'Importar proveedores', subtitle: 'CSV seguro · Data Operations', route: '/data?view=import&entity=providers', icon: Upload },
    { id: 'import-operations', label: 'Importar operaciones', subtitle: 'Siempre Planeada · ejecución contratada', route: '/data?view=import&entity=operations', icon: Upload },
    { id: 'export-data', label: 'Exportar datos', subtitle: 'Centro de exportación paginada', route: '/data?view=export', icon: Database },
];
const financeActions: Action[] = [
    { id: 'ar', label: 'Nueva AR', subtitle: 'Cuenta por cobrar', route: '/finance?view=ar&action=new', icon: Landmark },
    { id: 'ap', label: 'Nueva AP', subtitle: 'Cuenta por pagar', route: '/finance?view=ap&action=new', icon: Wallet },
    { id: 'collection', label: 'Registrar cobro', subtitle: 'Selecciona una AR', route: '/finance?view=ar', icon: Landmark },
    { id: 'payment', label: 'Registrar pago', subtitle: 'Selecciona una AP', route: '/finance?view=ap', icon: Wallet },
    { id: 'due', label: 'Vencimientos', subtitle: 'Cobros y pagos próximos', route: '/finance?view=due', icon: FileSearch },
];

export function GlobalCommandPalette({ tenantId, role, open, onOpenChange }: {
    tenantId: string | null;
    role: ProductRole | null;
    open: boolean;
    onOpenChange: (open: boolean) => void;
}) {
    const navigate = useNavigate(); const [query, setQuery] = useState(''); const [results, setResults] = useState<Array<{ type: string; id: string; primary_label: string; secondary_label?: string; status?: string; route: string }>>([]); const [active, setActive] = useState(0); const [loading, setLoading] = useState(false); const input = useRef<HTMLInputElement>(null); const searchRequest = useRef(0);
    const company = useCompanyStore((state) => state.phase === 'ready');
    const epoch = useCompanyStore((state) => state.epoch);
    const [resultEpoch, setResultEpoch] = useState(epoch);
    const [searchError, setSearchError] = useState('');
    const legacyActions = role === 'admin' ? adminActions : role === 'finance' ? financeActions : [];
    const actions = company ? legacyActions.filter((action) =>
        action.id === 'operations' ? hasCompanyCapability('operations.read') :
            action.id === 'documents' ? hasCompanyCapability('billing.document.read') :
                action.id === 'due' ? hasCompanyCapability('financial.full.read') : false) : legacyActions;
    useEffect(() => { ++searchRequest.current; onOpenChange(false); setResults([]); setQuery(''); setSearchError(''); }, [epoch, onOpenChange]);
    useEffect(() => {
        const key = (event: KeyboardEvent) => {
            if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'k' &&
                !event.defaultPrevented && !document.querySelector('dialog[open], .erp-dialog[aria-modal="true"]')) {
                event.preventDefault();
                onOpenChange(true);
            }
        };
        document.addEventListener('keydown', key);
        return () => document.removeEventListener('keydown', key);
    }, [onOpenChange]);
    const dialog = useRef<HTMLDivElement>(null);
    const list = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (!open) { setQuery(''); setResults([]); setActive(0); return; }
        const previousOverflow = document.body.style.overflow;
        const previous = document.activeElement;
        document.body.style.overflow = 'hidden';
        input.current?.focus();
        return () => {
            document.body.style.overflow = previousOverflow;
            if (previous instanceof HTMLElement && previous !== document.body && previous.isConnected) {
                previous.focus({ preventScroll: true });
                if (document.activeElement !== previous) window.requestAnimationFrame(() => {
                    window.requestAnimationFrame(() => previous.isConnected && previous.focus({ preventScroll: true }));
                });
            }
        };
    }, [open]);
    useEffect(() => { const request = ++searchRequest.current; if (!open || !tenantId || query.trim().length < 2) { setResults([]); setLoading(false); return; } const timer = window.setTimeout(async () => { setLoading(true); try { const [base, compliance, claims] = await Promise.all([globalSearch(tenantId, query.trim()), !company && role === 'admin' ? searchCompliance(tenantId, query.trim()) : Promise.resolve([]), !company && role === 'admin' ? searchClaims(tenantId, query.trim()) : Promise.resolve([])]); if (request !== searchRequest.current) return; setResultEpoch(epoch); setSearchError(''); setResults([...base, ...compliance, ...claims.map(item => ({ type: 'claim', id: item.id, primary_label: item.claim_number, secondary_label: item.subject, status: item.status, route: item.route }))]); setActive(0); } catch { if (request === searchRequest.current) { setResults([]); setSearchError('No fue posible consultar este alcance.'); } } finally { if (request === searchRequest.current) setLoading(false); } }, 250); return () => { window.clearTimeout(timer); ++searchRequest.current; }; }, [open, query, tenantId, role, epoch, company]);
    const choices = useMemo(() => [
        ...actions.map(action => ({ key: `action-${action.id}`, label: action.label, subtitle: action.subtitle, route: action.route, kind: 'Acción' })),
        ...(resultEpoch === epoch ? results : []).map(result => ({ key: `result-${result.type}-${result.id}`, label: result.primary_label, subtitle: result.secondary_label || result.status, route: result.route, kind: result.type })),
    ], [actions, results, resultEpoch, epoch]);
    const go = (route: string) => { onOpenChange(false); navigate(route); };
    useEffect(() => {
        if (open) list.current?.querySelector<HTMLElement>(`[data-choice-index="${active}"]`)?.scrollIntoView({ block: 'nearest' });
    }, [open, active, choices.length]);
    const onKey = (event: ReactKeyboardEvent) => { if (event.key === 'ArrowDown') { event.preventDefault(); setActive(v => Math.max(0, Math.min(v + 1, choices.length - 1))); } if (event.key === 'ArrowUp') { event.preventDefault(); setActive(v => Math.max(v - 1, 0)); } if (event.key === 'Enter' && choices[active]) { event.preventDefault(); go(choices[active].route); } };
    const trapFocus = (event: ReactKeyboardEvent) => {
        if (event.key === 'Escape') {
            event.stopPropagation();
            event.preventDefault();
            onOpenChange(false);
            return;
        }
        if (event.key !== 'Tab') return;
        const controls = dialog.current?.querySelectorAll<HTMLElement>('input, button');
        if (!controls?.length) return;
        const first = controls[0];
        const last = controls[controls.length - 1];
        if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last.focus(); }
        else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus(); }
    };
    return open ? createPortal(
            <div className="erp-dialog fixed inset-0 z-[100] flex items-start justify-center overflow-hidden bg-slate-950/55"
                style={{ paddingTop: 'max(env(safe-area-inset-top), min(10dvh, 4rem))', paddingBottom: 'max(env(safe-area-inset-bottom), 1rem)', paddingLeft: 'max(env(safe-area-inset-left), 1rem)', paddingRight: 'max(env(safe-area-inset-right), 1rem)' }}
                onMouseDown={(event) => { if (event.currentTarget === event.target) { event.preventDefault(); onOpenChange(false); } }}>
                <div ref={dialog} role="dialog" aria-modal="true" aria-label="Búsqueda global y acciones" onKeyDown={trapFocus}
                    className="flex min-w-0 max-h-full w-full max-w-2xl flex-col overflow-hidden rounded-2xl border bg-surface-card shadow-2xl">
                    <span className="sr-only" role="status" aria-live="polite">{choices[active]?.label}</span>
                    <div className="flex shrink-0 items-center gap-3 border-b px-4">
                        <Search size={19} className="shrink-0 text-slate-400" />
                        <input ref={input} aria-label="Buscar operaciones, documentos o cuentas" value={query} onChange={event => setQuery(event.target.value)} onKeyDown={onKey} placeholder="Busca operaciones, documentos, AR/AP…" className="h-14 min-w-0 flex-1 bg-transparent text-sm outline-none" />
                        <button type="button" aria-label="Cerrar búsqueda" onClick={() => onOpenChange(false)} className="shrink-0 p-2 text-slate-400"><X size={17} /></button>
                    </div>
                    <div ref={list} className="min-h-0 max-h-[60dvh] overflow-y-auto overscroll-contain p-2">
                        {searchError && <p role="alert" className="p-3 text-sm">{searchError}</p>}{loading && <p role="status" className="p-3 text-xs text-slate-400">Buscando…</p>}
                        {choices.map((choice, index) => <button type="button" key={choice.key} data-choice-index={index} onMouseEnter={() => setActive(index)} onClick={() => go(choice.route)} className={`flex w-full items-center gap-3 rounded-xl px-3 py-3 text-left ${active === index ? 'bg-primary text-on-primary' : 'hover:bg-surface'}`}>
                            <span className='shrink-0 text-[10px] font-semibold uppercase'>{choice.kind}</span>
                            <span className="min-w-0"><b className="block truncate text-sm">{choice.label}</b><span className={`block truncate text-xs ${active === index ? '' : 'text-text-muted'}`}>{choice.subtitle}</span></span>
                        </button>)}
                        {!loading && choices.length === 0 && <p className="p-8 text-center text-sm text-slate-400">Escribe al menos dos caracteres.</p>}
                    </div>
                    <footer className="flex shrink-0 flex-wrap gap-x-4 gap-y-1 border-t bg-surface px-4 py-2 text-xs font-semibold text-text-muted"><span>↑↓ navegar</span><span>Enter abrir</span><span>Esc cerrar</span></footer>
                </div>
            </div>, document.body
        ) : null;
}
