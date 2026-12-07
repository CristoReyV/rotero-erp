import type { Module } from '@/types/modules';
export const WORK_AREAS = ['direction','partners','monitoring','supervision','traffic','treasury','billing','quotes'] as const;
export type WorkArea = typeof WORK_AREAS[number];

const AREA_ENTRY: Record<WorkArea, { module: Module; path: string }> = {
    direction: { module: 'dashboard', path: '/dashboard' },
    partners: { module: 'partners', path: '/partners' },
    monitoring: { module: 'tracking', path: '/tracking' },
    supervision: { module: 'tracking', path: '/tracking' },
    traffic: { module: 'operations', path: '/operations' },
    treasury: { module: 'finance', path: '/finance' },
    billing: { module: 'billing', path: '/billing' },
    quotes: { module: 'commercial', path: '/commercial' },
};

export function isWorkArea(value: unknown): value is WorkArea {
    return WORK_AREAS.some(area => area === value);
}

export function areaLanding(area: WorkArea | null): string {
    return area ? AREA_ENTRY[area].path : '/dashboard';
}

export function areaAllowsModule(area: WorkArea | null, module: Module): boolean {
    if (!area || area === 'direction') return true;
    if (area === 'supervision' && module === 'operations') return true;
    return AREA_ENTRY[area].module === module;
}
