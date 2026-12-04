import { NAV_ITEMS } from '@/constants/nav';
import { canAccessRoteroModule } from '@/constants/roles';
import { useAuthStore } from '@/store/authStore';
import { useCompanyStore } from '@/store/companyStore';

export function useNavigationItems() {
    const role = useAuthStore(state => state.getRole());
    const company = useCompanyStore(state => state.mode === 'company'
        ? state.companies.find(({ id }) => id === state.selectedIds[0])
        : undefined);

    return NAV_ITEMS.filter(item => canAccessRoteroModule(role, item.module) &&
        (!item.capability || company?.capabilities.includes(item.capability)));
}
