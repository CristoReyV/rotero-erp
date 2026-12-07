import { NAV_ITEMS } from '@/constants/nav';
import { canAccessRoteroModule } from '@/constants/roles';
import { useAuthStore } from '@/store/authStore';
import { useCompanyStore } from '@/store/companyStore';
import { canOpenMonitoring } from '@/services/trackingMonitoring';

export function useNavigationItems() {
    const role = useAuthStore(state => state.getRole());
    const company = useCompanyStore(state => state.phase === 'ready' && state.mode === 'company'
        ? state.companies.find(({ id }) => id === state.selectedIds[0])
        : undefined);

    return NAV_ITEMS.filter(item => {
        if (item.module === 'tracking') return canOpenMonitoring(role, company?.capabilities);
        return canAccessRoteroModule(role, item.module) && (!item.capability || company?.capabilities.includes(item.capability));
    });
}
