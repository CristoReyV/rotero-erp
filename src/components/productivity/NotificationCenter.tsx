import { AlertTriangle, Bell, Bot, CheckCheck, FileText, RefreshCw, Wallet, X } from 'lucide-react';
import { useEffect, useId, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { dismissInternalNotification, listInternalNotifications, markInternalNotificationsRead } from '@/services/executive.service';
import { createNotificationCenter } from '@/services/notificationCenter';
import type { InternalNotification } from '@/types/executive';
import { isRoteroEnabledRole } from '@/constants/roles';
import { useAuthStore } from '@/store/authStore';

const icons={operations:AlertTriangle,commercial:FileText,documents:FileText,finance:Wallet} as const;
type NotificationFilter='all'|'critical'|'operations'|'finance'|'documents'|'commercial'|'automated';

export function NotificationCenter({ tenantId }: { tenantId:string|null }) {
    const { context, activeTenant, getRole } = useAuthStore();
    const role = getRole();
    const navigate = useNavigate();
    const { pathname } = useLocation();
    const [open, setOpen] = useState(false);
    const [filter, setFilter] = useState<NotificationFilter>('all');
    const ref = useRef<HTMLDivElement>(null);
    const trigger = useRef<HTMLButtonElement>(null);
    const panelId = useId();
    const controller = useMemo(() => createNotificationCenter({
        list: listInternalNotifications, markRead: markInternalNotificationsRead, dismiss: dismissInternalNotification,
    }), []);
    const snapshot = useSyncExternalStore(controller.subscribe, controller.getSnapshot);
    const matches = context?.user_id === snapshot.scope?.userId
        && tenantId === snapshot.scope?.tenantId && activeTenant === tenantId && role === snapshot.scope?.role;
    const items = matches ? snapshot.items : [];
    const unread = matches ? snapshot.unread : 0;
    const nextCursor = matches ? snapshot.nextCursor : null;
    const loading = matches && snapshot.loading;
    const busy = matches && snapshot.busy;
    const error = matches ? snapshot.error : null;

    useEffect(() => {
        const syncScope = () => {
            const auth = useAuthStore.getState();
            const currentRole = auth.getRole();
            const scope = auth.context?.user_id && auth.activeTenant === tenantId
                && tenantId && isRoteroEnabledRole(currentRole)
                ? { userId: auth.context.user_id, tenantId, role: currentRole } : null;
            if (controller.setScope(scope)) {
                setOpen(false);
                setFilter('all');
                if (scope) void controller.automatic('mount');
            }
        };
        syncScope();
        const unsubscribe = useAuthStore.subscribe(syncScope);
        return () => { unsubscribe(); controller.setScope(null); };
    }, [controller, tenantId]);
    useEffect(() => { void controller.automatic('navigation'); }, [controller, pathname]);
    useEffect(() => {
        const onFocus = () => { void controller.automatic('focus'); };
        const onOnline = () => { void controller.automatic('online'); };
        window.addEventListener('focus', onFocus);
        window.addEventListener('online', onOnline);
        return () => { window.removeEventListener('focus', onFocus); window.removeEventListener('online', onOnline); };
    }, [controller]);
    useEffect(() => {
        const close = (event: MouseEvent) => { if (ref.current && !ref.current.contains(event.target as Node)) setOpen(false); };
        document.addEventListener('mousedown', close);
        return () => document.removeEventListener('mousedown', close);
    }, []);
    const openItem = async (item: InternalNotification) => {
        const route = await controller.openItem(item);
        if (route) { setOpen(false); navigate(route); }
    };
    const markAll = () => controller.markAll();
    const dismiss = (id: string) => controller.dismiss(id);
    const filters:Array<{value:NotificationFilter;label:string}>=[
        {value:'all',label:'Todo'},{value:'critical',label:'Crítico'},
        {value:'operations',label:'Operaciones'},{value:'finance',label:'Finanzas'},
        {value:'documents',label:'Documentos'},
        ...(role==='admin'?[{value:'commercial' as const,label:'Comercial'}]:[]),
        {value:'automated',label:'Automatizadas'},
    ];
    const visibleItems=items.filter(item=>filter==='all'
        ||(filter==='critical'&&item.priority==='critical')
        ||(filter==='automated'&&item.is_automated)
        ||item.module===filter);
    return (
        <div className="relative shrink-0" ref={ref} onKeyDown={event => {
            if (open && event.key === 'Escape') {
                event.stopPropagation();
                setOpen(false);
                trigger.current?.focus();
            }
        }}>
            <button ref={trigger} type="button" onClick={() => setOpen(value => !value)}
                className="relative grid size-9 place-items-center rounded-xl text-slate-400 hover:bg-primary-50 hover:text-primary"
                aria-label="Abrir notificaciones" aria-expanded={open} aria-controls={panelId}>
                <Bell size={18} />
                {unread > 0 && <span className="absolute right-0 top-0 min-w-4 rounded-full bg-red-700 px-1 text-center text-[10px] font-bold text-white">{Math.min(unread, 99)}</span>}
            </button>
            {open && <section id={panelId} aria-label="Notificaciones"
                className="erp-glass-popover fixed inset-x-2 top-[4.25rem] z-50 flex max-h-[calc(100dvh-5rem)] flex-col overflow-hidden rounded-2xl border md:absolute md:inset-x-auto md:right-0 md:top-full md:mt-2 md:w-96">
                <header className="flex shrink-0 flex-wrap items-center justify-between gap-2 border-b px-3 py-2.5">
                    <div><b className="text-sm">Notificaciones</b><p className="text-xs text-text-muted">{unread} sin leer</p></div>
                    <div className="flex gap-1">
                        <button type="button" onClick={() => void controller.load()} aria-label="Actualizar listado de notificaciones" className="grid size-9 place-items-center rounded-lg text-text-muted hover:bg-surface">
                            <RefreshCw size={15} className={loading ? 'animate-spin' : ''} />
                        </button>
                        {unread > 0 && <button type="button" disabled={busy} onClick={() => void markAll()} aria-label="Marcar todas las notificaciones como leídas" className="grid size-9 place-items-center rounded-lg text-text-muted hover:bg-surface">
                            <CheckCheck size={15} />
                        </button>}
                    </div>
                </header>
                <div className="flex shrink-0 flex-wrap gap-1 border-b px-3 py-2">
                    {filters.map(option => <button type="button" key={option.value} aria-pressed={filter === option.value}
                        onClick={() => setFilter(option.value)}
                        className={`min-h-8 rounded-lg px-2 text-xs font-semibold ${filter === option.value ? 'bg-primary text-on-primary' : 'bg-surface text-text-muted'}`}>
                        {option.label}
                    </button>)}
                </div>
                <div className="min-h-0 max-h-[min(54dvh,26rem)] divide-y overflow-y-auto overscroll-contain bg-surface-card">
                    {error && <p role="alert" className="p-3 text-xs text-red-700">{error}</p>}
                    {visibleItems.length === 0 ? <p className="p-6 text-center text-sm text-text-muted">Sin notificaciones relevantes.</p> : visibleItems.map(item => {
                        const Icon = icons[item.module];
                        return <div key={item.id} className={`flex items-start gap-2 p-3 ${item.read_at ? 'bg-surface-card' : 'bg-surface'}`}>
                            <button type="button" disabled={busy} onClick={() => void openItem(item)} className="flex min-w-0 flex-1 items-start gap-2 text-left">
                                <span className="shrink-0 rounded-lg bg-surface p-2 text-slate-600">{item.is_automated ? <Bot size={14} /> : <Icon size={14} />}</span>
                                <span className="min-w-0 break-words">
                                    <b className="block text-sm">{item.title}</b>
                                    <span className="mt-0.5 block text-xs text-text-muted">{item.body}</span>
                                    <span className="mt-1 block text-xs text-text-muted">{item.priority} · {new Date(item.occurred_at).toLocaleString('es-MX')}{item.is_automated ? ` · automática L${item.escalation_level}` : ''}</span>
                                </span>
                            </button>
                            <button type="button" disabled={busy} onClick={() => void dismiss(item.id)} aria-label="Descartar notificación"
                                className="grid size-9 shrink-0 place-items-center rounded-lg text-text-muted hover:bg-surface">
                                <X size={15} />
                            </button>
                        </div>;
                    })}
                    {nextCursor && <button type="button" disabled={loading} onClick={() => void controller.load(true)} className="w-full p-3 text-sm font-semibold text-primary disabled:opacity-50">
                        {loading ? 'Cargando…' : 'Cargar más'}
                    </button>}
                </div>
            </section>}
        </div>
    );

}
