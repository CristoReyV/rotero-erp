import { createBrowserRouter, Navigate } from 'react-router-dom';
import { lazy, type ReactNode, Suspense } from 'react';
import { AppLayout } from '@/layout/AppLayout';
import { AreaGuard, AreaHome } from '@/components/AreaGuard';
import { AuthGuard } from '@/components/AuthGuard';
import { RoleGuard } from '@/components/RoleGuard';
import { ROTERO_ENABLED_ROLES } from '@/constants/roles';

const DashboardPage = lazy(() => import('@/pages/CompanyDashboardPage'));
const OperationsPage = lazy(() => import('@/pages/CompanyOperationsPage'));
const BillingPage = lazy(() => import('@/pages/CompanyBillingPage'));
const FinancePage = lazy(() => import('@/pages/CompanyFinancePage'));
const DocumentsPage = lazy(() => import('@/pages/CompanyDocumentsPage'));
const CompanyMonitoringPage = lazy(() => import('@/pages/CompanyMonitoringPage'));
const TrackingPublicPage = lazy(() => import('@/pages/TrackingPublicPage'));
const DriverTrackingPage = lazy(() => import('@/pages/DriverTrackingPage'));
const ReportsPage = lazy(() => import('@/pages/ReportsPage'));
const SecurityPage = lazy(() => import('@/pages/SecurityPage'));
const SecurityUsersPage = lazy(() => import('@/pages/SecurityUsersPage'));
const SecurityAuditPage = lazy(() => import('@/pages/SecurityAuditPage'));
const SettingsPage = lazy(() => import('@/pages/SettingsPage'));
const AutomationsPage = lazy(() => import('@/pages/AutomationsPage'));
const LoginPage = lazy(() => import('@/pages/LoginPage'));
const AccountPasswordPage = lazy(() => import('@/pages/AccountPasswordPage'));
const CompanyPartnersPage = lazy(() => import('@/pages/CompanyPartnersPage'));
const CompanyWorkflowsPage = lazy(() => import('@/pages/CompanyWorkflowsPage'));

const page = (element: ReactNode) => (
    <Suspense fallback={<div className='p-10 text-center text-sm text-slate-400'>Cargando módulo…</div>}>
        {element}
    </Suspense>
);

export const router = createBrowserRouter([
    {
        path: '/activar-cuenta',
        element: page(<AccountPasswordPage key='activation' activation />),
    },
    {
        path: '/login',
        element: page(<LoginPage />),
    },
    {
        path: '/',
        children: [
            {
                index: true,
                element: page(<LoginPage />),
            },
            {
                element: <AuthGuard />,
                children: [
                    { path: 'cuenta/contrasena', element: page(<AccountPasswordPage key='account' />) },
                    {
                        element: <AppLayout />,
                        children: [{ element: <AreaGuard />, children: [
                            { path: 'inicio', element: <AreaHome /> },
                            { path: 'partners', element: page(<CompanyPartnersPage />) },
                            { path: 'commercial', element: page(<CompanyWorkflowsPage module='commercial' />) },
                            { path: 'tracking', element: page(<CompanyMonitoringPage />) },
                            {
                                element: <RoleGuard allowedRoles={ROTERO_ENABLED_ROLES} />,
                                children: [
                                    { path: 'dashboard', element: page(<DashboardPage />) },
                                    { path: 'operations', element: page(<OperationsPage />) },
                                    { path: 'documents', element: page(<DocumentsPage />) },
                                ],
                            },
                            {
                                element: <RoleGuard allowedRoles={['admin', 'finance']} />,
                                children: [
                                    { path: 'billing', element: page(<BillingPage />) },
                                    { path: 'finance', element: page(<FinancePage />) },
                                    { path: 'reports', element: page(<ReportsPage />) },
                                ],
                            },
                            {
                                element: <RoleGuard allowedRoles={['admin', 'operator']} />,
                                children: [
                                    { path: 'inventory', element: page(<CompanyWorkflowsPage module='inventory' />) },
                                    { path: 'customs', element: page(<CompanyWorkflowsPage module='customs' />) },

                                ],
                            },
                            {
                                element: <RoleGuard allowedRoles={['admin']} />,
                                children: [
                                    { path: 'claims', element: page(<CompanyWorkflowsPage module='claims' />) },
                                    { path: 'data', element: <p role="status">La importación de datos está pendiente de conciliación y aprobación.</p> },
                                    {
                                        path: 'security',
                                        element: page(<SecurityPage />),
                                        children: [
                                            { index: true, element: <Navigate to='users' replace /> },
                                            { path: 'users', element: page(<SecurityUsersPage />) },
                                            { path: 'audit', element: page(<SecurityAuditPage />) },
                                            { path: 'settings', element: page(<SettingsPage />) },
                                            { path: 'automations', element: page(<AutomationsPage />) },
                                        ],
                                    },
                                ],
                            },
                            { path: '*', element: <AreaHome /> },
                        ] }],
                    },
                ],
            },
        ],
    },
    {
        path: '/t/:token',
        element: page(<TrackingPublicPage />),
    },
    {
        path: '/driver/:token',
        element: page(<DriverTrackingPage />),
    },
    {
        path: '/invite/:token',
        element: <Navigate to='/login' replace />,
    },
    {
        path: '/demo/public/:token',
        element: page(<TrackingPublicPage />),
    },
    {
        path: '/demo/driver/:token',
        element: page(<DriverTrackingPage />),
    },
]);
