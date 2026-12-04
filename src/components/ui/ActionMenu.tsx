import { useEffect, useId, useRef, useState, type KeyboardEvent, type ReactNode } from 'react';

/** SMART Glass V1. Focus and Escape behavior adapted from SMART-SAE@b6a40de and SMART-DENTAL@3c9cc51. */
export function ActionMenu({ label, trigger, actions }: {
    label: string;
    trigger: ReactNode;
    actions: readonly { label: string; icon: ReactNode; run: () => void; danger?: boolean }[];
}) {
    const id = useId();
    const root = useRef<HTMLDivElement>(null);
    const button = useRef<HTMLButtonElement>(null);
    const menu = useRef<HTMLDivElement>(null);
    const [open, setOpen] = useState(false);
    useEffect(() => {
        if (!open) return;
        menu.current?.querySelector<HTMLButtonElement>('button')?.focus();
        const dismiss = (event: PointerEvent) => {
            if (event.target instanceof Node && !root.current?.contains(event.target)) setOpen(false);
        };
        document.addEventListener('pointerdown', dismiss);
        return () => document.removeEventListener('pointerdown', dismiss);
    }, [open]);
    const closeAndFocus = () => {
        setOpen(false);
        button.current?.focus();
    };
    return <div ref={root} className="relative shrink-0" onBlur={(event) => {
        if (event.relatedTarget instanceof Node && !event.currentTarget.contains(event.relatedTarget)) setOpen(false);
    }}>
        <button ref={button} type="button" aria-label={label} aria-haspopup="menu" aria-expanded={open} aria-controls={id}
            className="flex min-h-9 items-center gap-2 rounded-xl hover:bg-surface"
            onClick={() => setOpen(value => !value)}
            onKeyDown={event => { if (event.key === 'ArrowDown') { event.preventDefault(); setOpen(true); } }}>
            {trigger}
        </button>
        {open && <div ref={menu} id={id} role="menu" aria-label={label}
            className="erp-glass-popover absolute right-0 top-full z-10 mt-2 w-52 max-w-[calc(100vw-1rem)] rounded-xl border p-1"
            onKeyDown={(event: KeyboardEvent<HTMLDivElement>) => {
                if (event.key === 'Escape') {
                    event.preventDefault();
                    event.stopPropagation();
                    closeAndFocus();
                    return;
                }
                const items = [...event.currentTarget.querySelectorAll<HTMLButtonElement>('button')];
                const index = items.findIndex(item => item === document.activeElement);
                const next = ({
                    ArrowDown: (index + 1) % items.length,
                    ArrowUp: (index + items.length - 1) % items.length,
                    Home: 0,
                    End: items.length - 1,
                } as Record<string, number | undefined>)[event.key];
                if (next !== undefined) { event.preventDefault(); items[next]?.focus(); }
            }}>
            {actions.map(action => <button key={action.label} role="menuitem" type="button" tabIndex={-1}
                className={`flex min-h-10 w-full items-center gap-2 rounded-lg px-3 py-2 text-left text-sm hover:bg-surface ${action.danger ? 'text-red-700' : 'text-slate-700'}`}
                onClick={() => { closeAndFocus(); action.run(); }}>
                {action.icon}{action.label}
            </button>)}
        </div>}
    </div>;
}
