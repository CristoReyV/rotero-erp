import { ArrowRight, Banknote, FilePlus2, Search } from 'lucide-react';
import type { FinanceCurrency, FinanceInvoice, InvoiceDirection, InvoiceStatus } from '@/types/finance';
import { money, shortDate, STATUS_LABEL, STATUS_STYLE } from './financeUi';
import { TableRegion } from '@/components/ui/Surface';

export interface AccountsWorkspaceProps {
    canWrite?: boolean;
    direction: InvoiceDirection;
    invoices: FinanceInvoice[];
    search: string;
    status: InvoiceStatus | '';
    currency: FinanceCurrency | '';
    onSearch: (value: string) => void;
    onStatus: (value: InvoiceStatus | '') => void;
    onCurrency: (value: FinanceCurrency | '') => void;
    onOpen: (invoice: FinanceInvoice) => void;
    onPay: (invoice: FinanceInvoice) => void;
    onCreate: () => void;
    selectedIds?: Set<string>;
    onToggleSelected?: (id: string) => void;
    onToggleAll?: () => void;
}

function InvoiceActions({ invoice, canWrite, onOpen, onPay }: Pick<AccountsWorkspaceProps, 'canWrite' | 'onOpen' | 'onPay'> & {
    invoice: FinanceInvoice;
}) {
    const payable = ['open', 'overdue'].includes(invoice.effective_status ?? invoice.status)
        && Number(invoice.balance_amount ?? invoice.amount) > 0;
    return <div className='flex flex-wrap justify-end gap-1'>
        {canWrite && payable && <button type='button' aria-label='Registrar pago' title='Registrar pago'
            onClick={() => onPay(invoice)} className='grid size-9 place-items-center rounded-lg text-emerald-700 hover:bg-emerald-50'>
            <Banknote size={16} />
        </button>}
        <button type='button' aria-label='Ver expediente' title='Ver expediente' onClick={() => onOpen(invoice)}
            className='grid size-9 place-items-center rounded-lg text-primary hover:bg-primary/5'>
            <ArrowRight size={16} />
        </button>
    </div>;
}

export function AccountsWorkspace(
    {
        canWrite = false,
        direction,
        invoices,
        search,
        status,
        currency,
        onSearch,
        onStatus,
        onCurrency,
        onOpen,
        onPay,
        onCreate,
        selectedIds,
        onToggleSelected,
        onToggleAll,
    }: AccountsWorkspaceProps,
) {
    const ar = direction === 'ar';
    return (
        <section className='overflow-hidden rounded-2xl border border-slate-200 bg-white'>
            <header className='flex flex-col gap-4 border-b border-slate-100 p-5 lg:flex-row lg:items-center lg:justify-between'>
                <div>
                    <h2 className='font-black text-slate-800'>
                        {ar ? 'Cuentas por cobrar' : 'Cuentas por pagar'}
                    </h2>
                    <p className='text-xs text-slate-400'>
                        {ar
                            ? 'Cobranza, saldos y documentos de clientes.'
                            : 'Obligaciones y pagos a la red de proveedores.'}
                    </p>
                </div>
                {canWrite && (
                    <button
                        onClick={onCreate}
                        className='inline-flex items-center justify-center gap-2 rounded-xl bg-primary px-4 py-2.5 text-xs font-bold text-white'
                    >
                        <FilePlus2 size={15} />Nueva cuenta
                    </button>
                )}
            </header>
            <div role='group' aria-label='Filtros de cuentas' className='grid grid-cols-2 gap-2 border-b bg-surface p-3 sm:gap-3 sm:p-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,170px)_minmax(0,120px)]'>
                <label className='relative col-span-2 min-w-0 lg:col-span-1'>
                    <Search aria-hidden='true' className='absolute left-3 top-3 text-text-muted' size={16} />
                    <input
                        aria-label='Buscar cuentas por referencia, contraparte, operación o UUID fiscal'
                        value={search}
                        onChange={(e) => onSearch(e.target.value)}
                        placeholder='Contraparte, referencia, operación o UUID fiscal'
                        className='erp-field min-h-10 w-full rounded-xl border bg-surface-card py-2 pl-9 pr-3 text-sm'
                    />
                </label>
                <select
                    aria-label='Estado de cuenta'
                    value={status}
                    onChange={(e) => onStatus(e.target.value as InvoiceStatus | '')}
                    className='erp-field min-h-10 w-full rounded-xl border bg-surface-card px-2 py-2 text-sm'
                >
                    <option value=''>Todos los estados</option>
                    {(['draft', 'open', 'overdue', 'paid', 'void'] as InvoiceStatus[]).map((item) => (
                        <option key={item} value={item}>{STATUS_LABEL[item]}</option>
                    ))}
                </select>
                <select
                    aria-label='Moneda de cuenta'
                    value={currency}
                    onChange={(e) => onCurrency(e.target.value as FinanceCurrency | '')}
                    className='erp-field min-h-10 w-full rounded-xl border bg-surface-card px-2 py-2 text-sm'
                >
                    <option value=''>MXN + USD</option>
                    <option>MXN</option>
                    <option>USD</option>
                </select>
            </div>
            {invoices.length === 0
                ? (
                    <div className='p-12 text-center text-sm text-slate-400'>
                        No hay cuentas para los filtros seleccionados.
                    </div>
                )
                : (
                    <>
                    <div className='grid gap-3 p-3 sm:grid-cols-2 lg:hidden'>
                        {onToggleSelected && <label className='col-span-full flex min-h-9 items-center gap-2 text-sm text-text-muted'>
                            <input type='checkbox' checked={invoices.every(item => selectedIds?.has(item.id))} onChange={onToggleAll} />
                            Seleccionar todas las cuentas
                        </label>}
                        {invoices.map(invoice => {
                            const current = invoice.effective_status ?? invoice.status;
                            const amounts = [
                                ['Importe', money(invoice.amount, invoice.currency)],
                                ['Pagado', money(invoice.paid_amount, invoice.currency)],
                                ['Saldo', money(invoice.balance_amount ?? invoice.amount, invoice.currency)],
                            ];
                            return <article key={invoice.id} aria-label={invoice.reference ?? invoice.counterparty_name}
                                className='min-w-0 rounded-xl border bg-surface-card p-3'>
                                <div className='flex items-start justify-between gap-2'>
                                    <div className='min-w-0'>
                                        <h3 className='break-words text-sm font-bold'>{invoice.counterparty_name}</h3>
                                        <p className='mt-1 break-words text-xs text-text-muted'>
                                            {invoice.operation_reference ?? 'Sin operación'} · {invoice.reference ?? 'Sin referencia'}
                                        </p>
                                        {invoice.billing_reference && <p className='mt-1 break-words text-xs text-text-muted'>Billing · {invoice.billing_reference}</p>}
                                    </div>
                                    {onToggleSelected && <input type='checkbox' className='mt-1 shrink-0'
                                        aria-label={`Seleccionar ${invoice.counterparty_name}`} checked={selectedIds?.has(invoice.id) ?? false}
                                        onChange={() => onToggleSelected(invoice.id)} />}
                                </div>
                                <dl className='mt-3 grid grid-cols-2 gap-x-2 gap-y-3 text-sm'>
                                    {amounts.map(([label, value]) => <div key={label} className='min-w-0'>
                                        <dt className='text-xs text-text-muted'>{label}</dt>
                                        <dd className={`erp-card-amount ${label === 'Saldo' ? 'font-bold' : ''}`}>{value}</dd>
                                    </div>)}
                                    <div>
                                        <dt className='text-xs text-text-muted'>Vence</dt>
                                        <dd>{shortDate(invoice.due_date)}</dd>
                                    </div>
                                </dl>
                                <div className='mt-3 flex items-center justify-between gap-2 border-t pt-2'>
                                    <span className={`rounded-full px-2.5 py-1 text-xs font-semibold ${STATUS_STYLE[current]}`}>{STATUS_LABEL[current]}</span>
                                    <InvoiceActions invoice={invoice} canWrite={canWrite} onOpen={onOpen} onPay={onPay} />
                                </div>
                            </article>;
                        })}
                    </div>
                    <TableRegion label={ar ? 'Tabla de cuentas por cobrar' : 'Tabla de cuentas por pagar'}
                        className='hidden rounded-none border-0 lg:block'>
                        <table className='erp-data-table w-full min-w-[960px] text-left text-xs'>
                            <thead className='bg-slate-50 text-[10px] font-bold uppercase tracking-wider text-slate-400'>
                                <tr>
                                    {onToggleSelected && (
                                        <th className='px-3 py-3'>
                                            <input
                                                type='checkbox'
                                                aria-label='Seleccionar todas las cuentas'
                                                checked={invoices.every((item) => selectedIds?.has(item.id))}
                                                onChange={onToggleAll}
                                            />
                                        </th>
                                    )}
                                    <th className='px-5 py-3'>Contraparte</th>
                                    <th className='px-5 py-3'>Operación / referencia</th>
                                    <th className='px-5 py-3'>Vence</th>
                                    <th className='px-5 py-3'>Importe</th>
                                    <th className='px-5 py-3'>Pagado</th>
                                    <th className='px-5 py-3'>Saldo</th>
                                    <th className='px-5 py-3'>Estado</th>
                                    <th className='px-5 py-3'></th>
                                </tr>
                            </thead>
                            <tbody className='divide-y divide-slate-100'>
                                {invoices.map((invoice) => {
                                    const current = invoice.effective_status ?? invoice.status;
                                    return (
                                        <tr key={invoice.id} className='hover:bg-surface'>
                                            {onToggleSelected && (
                                                <td className='px-3 py-4'>
                                                    <input
                                                        type='checkbox'
                                                        aria-label={`Seleccionar ${invoice.counterparty_name}`}
                                                        checked={selectedIds?.has(invoice.id) ?? false}
                                                        onChange={() => onToggleSelected(invoice.id)}
                                                    />
                                                </td>
                                            )}
                                            <td className='px-5 py-4'>
                                                <p className='font-bold text-slate-700'>
                                                    {invoice.counterparty_name}
                                                </p>
                                                {invoice.billing_reference && (
                                                    <p className='mt-1 text-[10px] text-indigo-500'>
                                                        Billing · {invoice.billing_reference}
                                                    </p>
                                                )}
                                            </td>
                                            <td className='px-5 py-4'>
                                                <p className='font-mono text-[11px] text-slate-600'>
                                                    {invoice.operation_reference ?? 'Sin operación'}
                                                </p>
                                                <p className='mt-1 text-[10px] text-slate-400'>
                                                    {invoice.reference ?? 'Sin referencia'}
                                                </p>
                                            </td>
                                            <td className='px-5 py-4 text-slate-500'>
                                                {shortDate(invoice.due_date)}
                                            </td>
                                            <td className='px-5 py-4 font-black text-slate-700'>
                                                {money(invoice.amount, invoice.currency)}
                                            </td>
                                            <td className='px-5 py-4 text-slate-500'>
                                                {money(invoice.paid_amount, invoice.currency)}
                                            </td>
                                            <td className='px-5 py-4 font-black text-slate-800'>
                                                {money(
                                                    invoice.balance_amount ?? invoice.amount,
                                                    invoice.currency,
                                                )}
                                            </td>
                                            <td className='px-5 py-4'>
                                                <span
                                                    className={`rounded-full px-2.5 py-1 text-[10px] font-bold ${
                                                        STATUS_STYLE[current]
                                                    }`}
                                                >
                                                    {STATUS_LABEL[current]}
                                                </span>
                                            </td>
                                            <td className='px-5 py-4'>
                                                <InvoiceActions invoice={invoice} canWrite={canWrite} onOpen={onOpen} onPay={onPay} />
                                            </td>
                                        </tr>
                                    );
                                })}
                            </tbody>
                        </table>
                    </TableRegion>
                    </>
                )}
        </section>
    );
}
