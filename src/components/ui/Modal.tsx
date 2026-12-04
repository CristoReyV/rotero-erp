import { useId, useLayoutEffect, useRef, type ReactNode } from 'react';
import { X } from 'lucide-react';

/** SMART Glass V1. Modal behavior adapted from SMART-SAE@b6a40de and SMART-DENTAL@3c9cc51. */
export function Modal({ title, description, onClose, children }: {
    title: string;
    description?: string;
    onClose: () => void;
    children: ReactNode;
}) {
    const ref = useRef<HTMLDialogElement>(null);
    const titleId = useId();
    const descriptionId = useId();
    useLayoutEffect(() => {
        const dialog = ref.current;
        const previous = document.activeElement;
        dialog?.showModal();
        return () => {
            dialog?.close();
            if (previous instanceof HTMLElement && previous.isConnected) previous.focus({ preventScroll: true });
        };
    }, []);

    return <dialog ref={ref} aria-labelledby={titleId} aria-describedby={description ? descriptionId : undefined}
        className="erp-dialog erp-modal rounded-2xl border bg-surface-card"
        onCancel={event => { event.preventDefault(); onClose(); }}
        onClick={event => { if (event.target === event.currentTarget) onClose(); }}>
        <div className="p-4 sm:p-6">
            <header className="mb-4 flex items-start justify-between gap-3">
                <div>
                    <h2 id={titleId} className="text-base font-bold sm:text-lg">{title}</h2>
                    {description && <p id={descriptionId} className="mt-1 text-xs text-text-muted">{description}</p>}
                </div>
                <button type="button" aria-label="Cerrar" onClick={onClose} className="grid size-9 shrink-0 place-items-center rounded-lg hover:bg-surface">
                    <X size={17} />
                </button>
            </header>
            {children}
        </div>
    </dialog>;
}
