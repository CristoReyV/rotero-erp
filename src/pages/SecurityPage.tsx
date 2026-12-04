import React from 'react';
import { Outlet, Link, useLocation } from 'react-router-dom';
import { Users, Settings, Activity, Bot } from 'lucide-react';
import { PageHeader } from '@/components/PageHeader';

const SecurityPage = () => {
    const { pathname } = useLocation();

    const tabs = [
        { id: 'users', label: 'Usuarios', icon: Users, path: '/security/users' },
        { id: 'audit', label: 'Auditoría', icon: Activity, path: '/security/audit' },
        { id: 'settings', label: 'Configuración', icon: Settings, path: '/security/settings' },
        { id: 'automations', label: 'Automatizaciones', icon: Bot, path: '/security/automations' },
    ];

    return (
        <div className="space-y-6">
            <PageHeader title="Administración" subtitle="Control de acceso, auditoría y parametrización del tenant" />

            {/* Navigation Tabs */}
            <nav aria-label="Administración" className="erp-table-region flex w-full gap-1 rounded-2xl border bg-surface-card p-1 shadow-sm sm:w-fit">
                {tabs.map((tab) => {
                    const Icon = tab.icon;
                    const isActive = pathname === tab.path || (tab.id === 'users' && pathname === '/security');
                    return (
                        <Link
                            key={tab.id}
                            to={tab.path}
                            aria-current={isActive ? 'page' : undefined}
                            className={`flex items-center gap-2 px-6 py-2.5 rounded-xl text-xs font-bold transition-all whitespace-nowrap
                                ${isActive
                                    ? 'bg-primary text-on-primary shadow-md shadow-primary/20'
                                    : 'text-slate-400 hover:text-primary hover:bg-primary-50'}`}
                        >
                            <Icon size={16} strokeWidth={isActive ? 2.5 : 2} />
                            {tab.label}
                        </Link>
                    );
                })}
            </nav>

            {/* Nested Page Content */}
            <div className="min-h-[400px]">
                <Outlet />
            </div>
        </div>
    );
};

export default SecurityPage;
