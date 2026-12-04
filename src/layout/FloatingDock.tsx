import { HelpCircle, MoreHorizontal, Search } from 'lucide-react';
import { useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import { NavLink, useLocation } from 'react-router-dom';
import type { NavItem } from '@/constants/nav';

const shortcuts = [
    { path: '/dashboard', label: 'Tablero', shortLabel: 'Tablero' },
    { path: '/operations', label: 'Operaciones', shortLabel: 'Operar' },
    { path: '/documents', label: 'Documentos', shortLabel: 'Archivos' },
];

function isEditing(element: Element | null) {
    if (element instanceof HTMLElement && element.isContentEditable) return true;
    if (element instanceof HTMLTextAreaElement) return !element.readOnly && !element.disabled;
    return element instanceof HTMLInputElement && !element.readOnly && !element.disabled &&
        ['text', 'search', 'email', 'tel', 'url', 'password', 'number'].includes(element.type);
}

function useDockKeyboard(searchOpen: boolean) {
    const [hidden, setHidden] = useState(false);
    useEffect(() => {
        const viewport = window.visualViewport;
        const touch = window.matchMedia('(pointer: coarse)');
        const desktop = window.matchMedia('(min-width: 1024px)');
        let frame = 0;
        const update = () => {
            window.cancelAnimationFrame(frame);
            frame = window.requestAnimationFrame(() => {
                const keyboardResize = viewport && viewport.scale <= 1.05 && window.innerHeight - viewport.height > 120;
                setHidden(!desktop.matches && isEditing(document.activeElement) && (touch.matches || !!keyboardResize));
            });
        };
        document.addEventListener('focusin', update);
        document.addEventListener('focusout', update);
        window.addEventListener('resize', update);
        viewport?.addEventListener('resize', update);
        touch.addEventListener('change', update);
        desktop.addEventListener('change', update);
        update();
        return () => {
            window.cancelAnimationFrame(frame);
            document.removeEventListener('focusin', update);
            document.removeEventListener('focusout', update);
            window.removeEventListener('resize', update);
            viewport?.removeEventListener('resize', update);
            touch.removeEventListener('change', update);
            desktop.removeEventListener('change', update);
        };
    }, [searchOpen]);
    return hidden;
}

/**
 * SMART Glass V1. Adapted from SMART-SAE@b6a40de4edc963bbb3b9ef146e33b871bc5f6151
 * src/layout/FloatingDock.tsx. Original mobile capsule from SMART-DENTAL@3c9cc511.
 */
export function FloatingDock({ items, onSearch, onHelp, searchOpen }: {
    items: readonly NavItem[];
    onSearch: () => void;
    onHelp: () => void;
    searchOpen: boolean;
}) {
    const { pathname } = useLocation();
    const [open, setOpen] = useState(false);
    const hidden = useDockKeyboard(searchOpen);
    const popupId = useId();
    const root = useRef<HTMLDivElement>(null);
    const capsule = useRef<HTMLElement>(null);
    const popup = useRef<HTMLDivElement>(null);
    const more = useRef<HTMLButtonElement>(null);
    const search = useRef<HTMLButtonElement>(null);
    const restoreSearch = useRef(false);
    const currentInMore = items.some(item =>
        !shortcuts.some(shortcut => shortcut.path === item.path) &&
        (pathname === item.path || pathname.startsWith(item.path + '/')));

    useEffect(() => { setOpen(false); }, [pathname, items.length, hidden]);

    useLayoutEffect(() => {
        if (restoreSearch.current && !searchOpen && !hidden) {
            restoreSearch.current = false;
            search.current?.focus({ preventScroll: true });
        }
    }, [searchOpen, hidden]);

    useLayoutEffect(() => {
        const nav = capsule.current;
        const shell = nav?.closest<HTMLElement>('.erp-shell');
        if (!nav || !shell || typeof ResizeObserver === 'undefined') return;
        const resize = new ResizeObserver(([entry]) => {
            const height = entry.borderBoxSize?.[0]?.blockSize ?? nav.offsetHeight;
            if (height > 0) shell.style.setProperty('--erp-dock-height', `${Math.ceil(height)}px`);
        });
        resize.observe(nav);
        return () => {
            resize.disconnect();
            shell.style.removeProperty('--erp-dock-height');
        };
    }, []);

    useLayoutEffect(() => {
        if (!open) return;
        const first = popup.current?.querySelector<HTMLElement>('a[aria-current="page"]') ??
            popup.current?.querySelector<HTMLElement>('a, button');
        first?.focus();
        const outside = (event: PointerEvent) => {
            if (event.target instanceof Node && !root.current?.contains(event.target)) setOpen(false);
        };
        const desktop = window.matchMedia('(min-width: 1024px)');
        const closeOnDesktop = () => { if (desktop.matches) setOpen(false); };
        document.addEventListener('pointerdown', outside);
        desktop.addEventListener('change', closeOnDesktop);
        return () => {
            document.removeEventListener('pointerdown', outside);
            desktop.removeEventListener('change', closeOnDesktop);
        };
    }, [open]);

    const closeAndFocus = () => {
        setOpen(false);
        more.current?.focus();
    };
    const tab = ({ path, label, shortLabel }: (typeof shortcuts)[number]) => {
        const item = items.find(entry => entry.path === path);
        if (!item) return <span aria-hidden="true" />;
        return <NavLink to={path} aria-label={label} inert={open} className="erp-dock-item">
            <item.icon size={18} aria-hidden="true" />
            <span aria-hidden="true" className="sm:hidden">{shortLabel}</span>
            <span aria-hidden="true" className="hidden sm:inline">{label}</span>
        </NavLink>;
    };

    return <div ref={root} className="erp-dock-position lg:hidden" data-keyboard-hidden={hidden}
        onBlur={event => {
            if (event.relatedTarget instanceof Node && !event.currentTarget.contains(event.relatedTarget)) setOpen(false);
        }}
        onKeyDown={event => {
            if (open && event.key === 'Escape') {
                event.preventDefault();
                event.stopPropagation();
                closeAndFocus();
            }
        }}>
        <nav ref={capsule} aria-label="Navegación principal móvil" className="erp-glass-popover erp-dock-capsule">
            {tab(shortcuts[0])}
            {tab(shortcuts[1])}
            <button ref={search} type="button" aria-label="Buscar o ejecutar una acción" aria-haspopup="dialog" aria-expanded={searchOpen} inert={open}
                className="erp-dock-item erp-dock-search" onClick={() => {
                    restoreSearch.current = true;
                    search.current?.focus({ preventScroll: true });
                    onSearch();
                }}>
                <Search size={19} aria-hidden="true" />
                <span>Buscar</span>
            </button>
            {tab(shortcuts[2])}
            <button type="button" ref={more} className="erp-dock-item" aria-label="Más módulos"
                aria-expanded={open} aria-controls={open ? popupId : undefined}
                aria-current={currentInMore && !open ? 'location' : undefined}
                data-current={currentInMore} onClick={() => setOpen(value => !value)}>
                <MoreHorizontal size={20} aria-hidden="true" />
                <span>Más</span>
            </button>
        </nav>
        {open && <div ref={popup} id={popupId} role="navigation" aria-label="Más módulos de ROTERO"
            className="erp-glass-popover erp-dock-more space-y-1 rounded-2xl p-2">
            {items.map(item => <NavLink key={item.path} to={item.path}
                className="erp-dock-link" onClick={closeAndFocus}>
                <item.icon size={18} aria-hidden="true" />
                <span>{shortcuts.find(shortcut => shortcut.path === item.path)?.label ?? item.label}</span>
            </NavLink>)}
            <button type="button" className="erp-dock-link w-full border-t"
                onClick={() => { closeAndFocus(); onHelp(); }}>
                <HelpCircle size={18} aria-hidden="true" />
                Ayuda
            </button>
        </div>}
    </div>;
}
