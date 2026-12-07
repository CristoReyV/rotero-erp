import { Navigate, Outlet, useLocation } from 'react-router-dom';
import { NAV_ITEMS } from '@/constants/nav';
import { areaAllowsModule, areaLanding } from '@/constants/workAreas';
import { useCompanyStore } from '@/store/companyStore';
import { useNavigationItems } from '@/layout/useNavigationItems';

export function AreaHome() {
    const area = useCompanyStore(state => state.area);
    return <Navigate to={areaLanding(area)} replace />;
}

export function AreaGuard() {
    const { pathname } = useLocation();
    const area = useCompanyStore(state => state.area);
    const menu = useNavigationItems();
    const route = NAV_ITEMS.find(({ path }) => pathname === path || pathname.startsWith(path + '/'));
    if ((!route && area && area !== 'direction' && pathname !== '/inicio') ||
        (route && !areaAllowsModule(area, route.module))) {
        return <p role="alert">Tu área no tiene acceso a esta sección.</p>;
    }
    if (route && (route.module === 'commercial' || route.module === 'partners') && !menu.includes(route)) {
        return <p role="alert">Esta empresa no tiene habilitado el acceso a esta sección para tu cuenta.</p>;
    }
    return <Outlet />;
}
