import { ChevronDown, KeyRound, LogOut, Moon, Search, Settings, Sun } from 'lucide-react';
import { useLocation, useNavigate } from 'react-router-dom';
import { NotificationCenter } from '@/components/productivity/NotificationCenter';
import { ROUTE_TITLES } from '@/constants/nav';
import { useTheme } from '@/hooks/useTheme';
import { authService } from '@/services/auth.service';
import { useAuthStore } from '@/store/authStore';
import { CompanySelector } from '@/components/company/CompanyBoundary';
import { ActionMenu } from '@/components/ui/ActionMenu';
import { canAccessRoteroModule } from '@/constants/roles';

export const Topbar = ({ onOpenSearch, searchOpen }: { onOpenSearch: () => void; searchOpen: boolean }) => {
    const { pathname } = useLocation();
    const navigate = useNavigate();
    const { context, getRole, activeTenant } = useAuthStore();
    const role = getRole();
    const { isDark, toggle } = useTheme();
    const title = ROUTE_TITLES[pathname] || 'ROTERO ERP';
    const membership = context?.memberships.find((item) => item.tenant_id === activeTenant);
    const tenantName = membership?.tenant_name || 'Sin tenant';
    const userName = context?.email?.split('@')[0] || 'Usuario';
    const signOut = () => authService.signOut();
    return (
        <header className='erp-glass-bar relative z-30 flex min-h-16 shrink-0 items-center gap-2 border-b px-2 py-2 sm:gap-3 sm:px-4 lg:px-6'>
            <div className='flex min-w-0 flex-1 items-center gap-3'>
                <h2 className='hidden whitespace-nowrap text-sm font-black text-primary xl:block'>{title}</h2>
                <CompanySelector />
                <button type="button" aria-label="Buscar o ejecutar una acción" aria-haspopup="dialog"
                    aria-expanded={searchOpen} onClick={event => { event.currentTarget.focus(); onOpenSearch(); }}
                    className="erp-button erp-button-secondary hidden min-w-0 flex-1 gap-2 px-3 text-text-muted lg:flex">
                    <Search size={16} className="shrink-0" aria-hidden="true" />
                    <span className="min-w-0 truncate">Buscar o ejecutar una acción…</span>
                    <kbd className="shrink-0 rounded border px-1.5 py-0.5 text-xs">Ctrl K</kbd>
                </button>
            </div>
            <div className='flex shrink-0 items-center gap-0.5 sm:gap-2'>
                <div className='hidden items-center gap-2 rounded-xl border bg-surface px-3 py-2 sm:flex'>
                    <span className='h-2 w-2 rounded-full bg-emerald-500' />
                    <span className='max-w-36 truncate text-xs font-bold text-slate-600'>{tenantName}</span>
                    <ChevronDown size={12} className='text-slate-400' />
                </div>
                <NotificationCenter tenantId={activeTenant} />
                <button
                    onClick={toggle}
                    type='button'
                    className='grid size-9 place-items-center rounded-xl text-slate-400 hover:bg-primary-50 hover:text-primary'
                    aria-label={isDark ? 'Modo claro' : 'Modo oscuro'}
                >
                    {isDark ? <Sun size={18} /> : <Moon size={18} />}
                </button>
                <ActionMenu label={`Menú de cuenta de ${userName}`} actions={[
                    ...(canAccessRoteroModule(role, 'security') ? [{ label: 'Configuración', icon: <Settings size={15} />, run: () => navigate('/security/settings') }] : []),
                    { label: 'Cambiar mi contraseña', icon: <KeyRound size={15} />, run: () => navigate('/cuenta/contrasena') },
                    { label: 'Cerrar sesión', icon: <LogOut size={15} />, run: () => void signOut(), danger: true },
                ]} trigger={<>
                        <span aria-hidden='true' className='flex h-9 w-9 items-center justify-center rounded-xl bg-primary text-xs font-bold text-on-primary'>
                            {userName.slice(0, 2).toUpperCase()}
                        </span>
                        <span className='hidden pr-2 text-left md:block'>
                            <b className='block max-w-28 truncate text-xs text-slate-700'>{userName}</b>
                            <span className='block text-[9px] font-bold uppercase text-slate-400'>
                                {role}
                            </span>
                        </span>
                </>} />
            </div>
        </header>
    );
};
