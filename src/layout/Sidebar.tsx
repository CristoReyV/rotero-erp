import { HelpCircle, PanelLeftClose, PanelLeftOpen } from 'lucide-react';
import { useState } from 'react';
import type { NavItem } from '@/constants/nav';
import { SidebarItem } from './SidebarItem';

export function Sidebar({ items, onHelp }: { items: readonly NavItem[]; onHelp: () => void }) {
    const [expanded, setExpanded] = useState(true);

    return (
        <aside aria-label="Navegación principal" id="main-sidebar"
            className={'hidden shrink-0 flex-col bg-sidebar transition-[width] duration-300 lg:flex ' +
                (expanded ? 'w-[260px]' : 'w-[72px]')}>
            <div className="flex items-center gap-3 px-5 py-5">
                <div className="gradient-accent flex size-9 shrink-0 items-center justify-center rounded-xl text-lg font-black text-white">R</div>
                {expanded && <span className="whitespace-nowrap text-base font-extrabold text-white">ROTERO ERP</span>}
            </div>
            <nav aria-label="Módulos de ROTERO" className="erp-sidebar-links min-h-0 flex-1 space-y-0.5 overflow-y-auto py-2">
                {items.map(item => <SidebarItem key={item.path} icon={item.icon} label={item.label}
                    to={item.path} collapsed={!expanded} />)}
            </nav>
            <div className="space-y-2 px-3 py-3">
                <button type="button" aria-label="Ayuda" onClick={onHelp}
                    className="flex min-h-10 w-full items-center justify-center gap-3 rounded-xl px-2 text-sm text-slate-500 hover:bg-white/5">
                    <HelpCircle size={18} />
                    {expanded && <span>Ayuda</span>}
                </button>
                <button type="button" onClick={() => setExpanded(value => !value)}
                    aria-label={expanded ? 'Colapsar menú' : 'Expandir menú'} aria-expanded={expanded}
                    aria-controls="main-sidebar"
                    className="flex min-h-10 w-full items-center justify-center rounded-xl text-slate-500 hover:bg-white/5">
                    {expanded ? <PanelLeftClose size={18} /> : <PanelLeftOpen size={18} />}
                </button>
            </div>
        </aside>
    );
}
