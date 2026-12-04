import { Outlet, useLocation } from 'react-router-dom';
import { useState } from 'react';
import { AnimatePresence, motion, useReducedMotion } from 'motion/react';
import { Sidebar } from './Sidebar';
import { Topbar } from './Topbar';
import { CompanyBoundary } from '@/components/company/CompanyBoundary';
import { useCompanyStore } from '@/store/companyStore';
import { useAuthStore } from '@/store/authStore';
import { FloatingDock } from './FloatingDock';
import { HelpDialog } from './HelpDialog';
import { useNavigationItems } from './useNavigationItems';
import { GlobalCommandPalette } from '@/components/productivity/GlobalCommandPalette';

export const AppLayout = () => {
    const { pathname } = useLocation();
    const epoch = useCompanyStore((state) => state.epoch);
    const reduceMotion = useReducedMotion();
    const items = useNavigationItems();
    const tenantId = useAuthStore(state => state.activeTenant);
    const role = useAuthStore(state => state.getRole());
    const [searchOpen, setSearchOpen] = useState(false);
    const [helpOpen, setHelpOpen] = useState(false);
    const openHelp = () => setHelpOpen(true);
    const openSearch = () => setSearchOpen(true);

    return (
        <div className='erp-shell flex overflow-hidden bg-surface'>
            <Sidebar items={items} onHelp={openHelp} />
            <div className='flex-1 flex flex-col min-w-0 overflow-hidden'>
                <div key={epoch}>
                    <Topbar onOpenSearch={openSearch} searchOpen={searchOpen} />
                </div>
                <main className='erp-workspace min-w-0 flex-1 overflow-y-auto overscroll-y-contain p-3 sm:p-5 lg:p-8'>
                    <CompanyBoundary>
                        <AnimatePresence mode='wait'>
                            <motion.div
                                key={pathname}
                                initial={reduceMotion ? false : { opacity: 0, y: 12 }}
                                animate={{ opacity: 1, y: 0 }}
                                exit={reduceMotion ? undefined : { opacity: 0, y: -8 }}
                                transition={{ duration: reduceMotion ? 0 : 0.25, ease: [0.25, 0.46, 0.45, 0.94] }}
                                className='min-h-full min-w-0'
                            >
                                <Outlet />
                            </motion.div>
                        </AnimatePresence>
                    </CompanyBoundary>
                </main>
            </div>
            <FloatingDock items={items} onSearch={openSearch} onHelp={openHelp} searchOpen={searchOpen} />
            <GlobalCommandPalette tenantId={tenantId} role={role} open={searchOpen} onOpenChange={setSearchOpen} />
            {helpOpen && <HelpDialog onClose={() => setHelpOpen(false)} />}
        </div>
    );
};
