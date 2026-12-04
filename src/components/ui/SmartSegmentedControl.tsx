import { useRef, type KeyboardEvent } from 'react';

/** SMART Glass V1. Adapted from SMART-SAE@b6a40de and SMART-DENTAL@3c9cc51. */
export function SmartSegmentedControl<T extends string>({ label, value, options, onChange }: {
    label: string;
    value: T;
    options: readonly { value: T; label: string }[];
    onChange: (value: T) => void;
}) {
    const buttons = useRef<Array<HTMLButtonElement | null>>([]);
    const move = (event: KeyboardEvent<HTMLButtonElement>, index: number) => {
        const count = options.length;
        const next = ({
            ArrowRight: (index + 1) % count,
            ArrowLeft: (index + count - 1) % count,
            Home: 0,
            End: count - 1,
        } as Record<string, number | undefined>)[event.key];
        if (next === undefined) return;
        event.preventDefault();
        onChange(options[next].value);
        buttons.current[next]?.focus();
    };

    return <div role="group" aria-label={label} className="erp-segmented grid min-w-0 grid-cols-2 gap-1.5 rounded-xl bg-surface p-1 sm:flex sm:flex-wrap">
        {options.map((option, index) => {
            const active = value === option.value;
            return <button
                key={option.value}
                type="button"
                ref={button => { buttons.current[index] = button; }}
                aria-pressed={active}
                tabIndex={active ? 0 : -1}
                onClick={() => onChange(option.value)}
                onKeyDown={event => move(event, index)}
                className={`min-h-9 rounded-lg border border-transparent px-3 py-1.5 text-xs font-semibold ${active
                    ? 'bg-primary text-on-primary' : 'text-text-muted hover:bg-surface-elevated'}`}
            >
                {option.label}
            </button>;
        })}
    </div>;
}
