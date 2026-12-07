import {
    LayoutDashboard,
    Truck,
    FileText,
    Wallet,
    BarChart3,
    Settings,
    Files,
    Boxes,
    ClipboardCheck,
    TriangleAlert,
    Handshake,
    ContactRound,
    MapPin,
} from 'lucide-react';
import type { Module } from '@/types/modules';

export interface NavItem {
    path: string;
    icon: typeof LayoutDashboard;
    label: string;
    module: Module;
    capability?: string;
}

export const NAV_ITEMS: NavItem[] = [
    { path: '/dashboard', icon: LayoutDashboard, label: 'Panel general', module: 'dashboard' },
    { path: '/partners', icon: ContactRound, label: 'Clientes y proveedores', module: 'partners', capability: 'partners.read' },
    { path: '/tracking', icon: MapPin, label: 'Tracking', module: 'tracking' },
    { path: '/operations', icon: Truck, label: 'Operaciones', module: 'operations' },
    { path: '/commercial', icon: Handshake, label: 'Comercial', module: 'commercial', capability: 'pipeline.read' },
    { path: '/inventory', icon: Boxes, label: 'Inventarios', module: 'inventory', capability: 'inventory.read' },
    { path: '/customs', icon: ClipboardCheck, label: 'Aduanas', module: 'customs', capability: 'customs.read' },
    { path: '/claims', icon: TriangleAlert, label: 'Reclamaciones', module: 'claims', capability: 'claims.read' },
    { path: '/billing', icon: FileText, label: 'Facturación', module: 'billing' },
    { path: '/finance', icon: Wallet, label: 'Finanzas', module: 'finance' },
    { path: '/documents', icon: Files, label: 'Documentos', module: 'documents' },
    { path: '/reports', icon: BarChart3, label: 'Reportes / BI', module: 'reports' },
    { path: '/security', icon: Settings, label: 'Seguridad', module: 'security' },
];

export const ROUTE_TITLES: Record<string, string> = {
    '/dashboard': 'Panel general',
    '/partners': 'Clientes y proveedores',
    '/operations': 'Operaciones y Logística',
    '/inventory': 'Inventarios y Almacén',
    '/customs': 'Aduanas y Anexo 24',
    '/billing': 'Facturación y CFDI 4.0',
    '/finance': 'Finanzas operativas',
    '/commercial': 'Comercial y CRM',
    '/claims': 'Claims & Customer Service 360',
    '/documents': 'Documents 360',
    '/data': 'Data Operations 360',
    '/tracking': 'Tracking · Monitoreo',
    '/reports': 'Reportes y BI',
    '/security': 'Seguridad y Configuración',
};
