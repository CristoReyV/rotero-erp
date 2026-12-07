import { NAV_ITEMS } from '@/constants/nav';
import { canAccessRoteroModule, isRoteroEnabledRole } from '@/constants/roles';
import { areaAllowsModule } from '@/constants/workAreas';
import { useAuthStore } from '@/store/authStore';
import { useCompanyStore } from '@/store/companyStore';

export function useNavigationItems() {
    const role = useAuthStore(state => state.getRole());
    const area = useCompanyStore(state => state.area);
    const company = useCompanyStore(state => state.mode === 'company'
        ? state.companies.find(({ id }) => id === state.selectedIds[0])
        : undefined);

    return NAV_ITEMS.filter(item => {
        if (!areaAllowsModule(area, item.module)) return false;
        if (item.module === 'tracking') return isRoteroEnabledRole(role) &&
            (area === 'monitoring' || area === 'supervision' || company?.capabilities.some(
                capability => ['tracking.manage', 'tracking.monitor'].includes(capability)));
        if (item.module === 'partners' || item.module === 'commercial') {
            return isRoteroEnabledRole(role) && !!item.capability && company?.capabilities.includes(item.capability);
        }
        return canAccessRoteroModule(role, item.module) &&
            (!item.capability || company?.capabilities.includes(item.capability));
    });
}
