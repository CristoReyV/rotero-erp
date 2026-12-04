import type { ComponentPropsWithoutRef, ReactNode } from 'react';

/** Opaque card adapted from SMART-SAE@b6a40de, src/components/ui/Card.tsx. */
export function Card({ className = '', ...props }: ComponentPropsWithoutRef<'div'>) {
    return <div {...props} className={`erp-card ${className}`} />;
}

/** Scroll region adapted from SMART-SAE@b6a40de, src/components/ui/Table.tsx. */
export function TableRegion({ label, className = '', children }: {
    label: string;
    className?: string;
    children: ReactNode;
}) {
    return <div role="region" aria-label={label} tabIndex={0} className={`erp-table-region erp-card ${className}`}>
        {children}
    </div>;
}

/** Status or error surface adapted from SMART-SAE@b6a40de, src/components/ui/Alert.tsx. */
export function Feedback({ error = false, children }: { error?: boolean; children: ReactNode }) {
    return <div role={error ? 'alert' : 'status'} className={error ? 'erp-feedback erp-feedback-error' : 'erp-feedback'}>
        {children}
    </div>;
}
