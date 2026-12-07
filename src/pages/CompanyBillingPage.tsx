import { useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import { FiscalSandboxPanel } from '@/components/billing/FiscalSandboxPanel';
import { CompanyFiscalDesk } from '@/components/company/CompanyFiscalDesk';
import { hasCompanyCapability, useCompanyStore } from '@/store/companyStore';
import { useAuthStore } from '@/store/authStore';
import BillingPage from './BillingPage';
import { PageHeader } from '@/components/PageHeader';
import { Card, Feedback } from '@/components/ui/Surface';

const available = () => undefined;
export default function CompanyBillingPage() {
    const area = useCompanyStore(state => state.area);
    const tenant = useAuthStore((state) => state.activeTenant);
    const [items, setItems] = useState<Array<{ id: string; status: string; document_type: string }>>([]);
    const [selected, setSelected] = useState('');
    const [error, setError] = useState('');
    const fiscal = hasCompanyCapability('fiscal.read');
    const financial = hasCompanyCapability('financial.full.read');
    useEffect(() => {
        if (!tenant || !fiscal || area === 'billing') return;
        let active = true;
        void supabase.rpc('rpc_delivery_fiscal_documents', { p_tenant_id: tenant }).then(
            ({ data, error }) => {
                if (!active) return;
                if (error || data?.error || !Array.isArray(data?.items)) {
                    setError('No fue posible verificar el laboratorio autorizado.');
                } else setItems(data.items);
            },
        );
        return () => {
            active = false;
        };
    }, [tenant, fiscal, area]);
    if (area === 'billing') return <CompanyFiscalDesk tenant={tenant} />;
    if (financial) return <BillingPage />;
    return (
        <div className='space-y-5'>
            <PageHeader title='Billing' />
            {!fiscal ? <Feedback>Sin autorización para lectura financiera completa o laboratorio fiscal.</Feedback> : (
                <Card className='space-y-3 p-4'>
                    <h2 className='font-bold'>Facturama sandbox</h2>
                    <p className='text-sm text-slate-500'>
                        Laboratorio separado de las lecturas ordinarias. Producción y Softmanagement
                        permanecen inactivos.
                    </p>
                    {error && <Feedback error>{error}</Feedback>}
                    <label className='grid min-w-0 gap-1 text-sm font-medium'>
                        Documento de prueba
                        <select
                            aria-label='Documento de prueba'
                            value={selected}
                            onChange={(event) => setSelected(event.target.value)}
                            className='erp-field w-full rounded-xl border bg-surface-card p-2.5'
                        >
                            <option value=''>Selecciona un documento autorizado</option>
                            {items.map((item, index) => (
                                <option key={item.id} value={item.id}>
                                    {item.document_type} {index + 1} · {item.status}
                                </option>
                            ))}
                        </select>
                    </label>
                    {selected && <FiscalSandboxPanel cfdiId={selected} onAvailable={available} />}
                </Card>
            )}
        </div>
    );
}
