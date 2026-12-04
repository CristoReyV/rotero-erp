import type { ReactNode } from 'react';

interface PageHeaderProps {
    title: string;
    subtitle?: string;
    actions?: ReactNode;
}

export const PageHeader = ({ title, subtitle, actions }: PageHeaderProps) => (
    <header className="erp-card flex flex-col justify-between gap-3 p-4 sm:flex-row sm:items-center sm:p-5">
        <div className="min-w-0">
            <h1 className="break-words text-xl font-bold text-slate-800 sm:text-2xl">{title}</h1>
            {subtitle && <p className="mt-1 break-words text-sm text-text-muted">{subtitle}</p>}
        </div>
        {actions && <div className="flex min-w-0 flex-wrap items-center gap-2">{actions}</div>}
    </header>
);
