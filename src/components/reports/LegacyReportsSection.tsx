import { formatAverageHours } from '@/utils/numberFormat';
import { BarChart3, PieChart, TrendingUp, Package, Code, FileText } from 'lucide-react';
import type { LegacyReportsData } from '@/services/reportsLoader';
import { PageHeader } from '@/components/PageHeader';
import { Button } from '@/components/ui/Button';
import { TableRegion } from '@/components/ui/Surface';

const iconMap = {
    TrendingUp,
    BarChart3,
    FileText,
    PieChart,
} as const;

const formatCurrency = (val: number, cur: string = 'MXN') => {
    return new Intl.NumberFormat('es-MX', { style: 'currency', currency: cur, maximumFractionDigits: 0 }).format(val);
};

export function LegacyReportsSection({ data, loading, onRefresh }: {
    data: LegacyReportsData | null;
    loading: boolean;
    onRefresh: () => void;
}) {
    const modules = data?.modules ?? [];
    const finances = data?.finances ?? null;
    const pipeline = data?.pipeline ?? null;
    const inventory = data?.inventory ?? null;
    const operations = data?.operations ?? null;

    if (loading && !finances) {
        return (
            <div className="flex flex-col items-center justify-center p-20 min-h-[50vh] text-slate-400 gap-4">
                <BarChart3 className="animate-pulse" size={32} />
                <p className="text-sm">Generando cubo de datos OLAP...</p>
            </div>
        );
    }

    // Safeblocks
    if (!finances || !pipeline || !inventory || !operations) {
        return (
            <div className="flex flex-col items-center justify-center p-20 min-h-[50vh] text-slate-400 gap-4">
                <div className="bg-amber-50 p-3 rounded-full text-amber-500 mb-2">
                    <PieChart size={32} />
                </div>
                <p className="text-sm font-bold text-slate-600">Datos insuficientes para reportes</p>
                <p className="text-xs max-w-md text-center">
                    Aún no hay suficiente historial consolidado. Ingresa más operaciones, negociaciones o movimientos de inventario para generar el cubo de datos.
                </p>
                <Button onClick={onRefresh} className="mt-4">
                    Actualizar
                </Button>
            </div>
        );
    }

    const fin = finances;
    const pip = pipeline;
    const inv = inventory;
    const ops = operations;

    const monthlyRevenue = fin.revenue_by_month;
    const maxChartValue = Math.max(1, ...monthlyRevenue);

    return (
        <div className="space-y-6 relative">
            {loading && finances && (
                <div role="status" className="absolute inset-0 z-10 flex items-start justify-center rounded-xl bg-surface-card pt-20">
                    <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-primary"></div>
                    <span className="sr-only">Actualizando reportes</span>
                </div>
            )}

            <PageHeader title="Reportes & BI" subtitle="Centro de inteligencia de negocio y reporteo" />

            {/* Module cards (Top row UI retained from mock) */}
            <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4">
                {modules.map((mod) => {
                    const Icon = iconMap[mod.iconName];
                    return (
                        <div key={mod.name} className="bg-surface-card rounded-2xl border border-tech-border/60 p-5 hover:shadow-lg hover:shadow-primary/4 transition-all duration-300 cursor-pointer group">
                            <div className={`p-2.5 rounded-xl w-fit ${mod.color} group-hover:scale-110 transition-transform`}>
                                <Icon size={20} strokeWidth={1.8} />
                            </div>
                            <p className="text-[13px] font-bold text-slate-700 mt-3">{mod.name}</p>
                            <p className="text-[10px] text-slate-400 mt-0.5">{mod.count} reportes disponibles</p>
                        </div>
                    );
                })}
            </div>

            <section aria-labelledby="revenue-trend" className="space-y-3 rounded-2xl border bg-surface-card p-4 sm:p-6">
                <header>
                    <h3 id="revenue-trend" className="font-bold text-slate-800">Tendencia de ingresos</h3>
                    <p className="mt-0.5 text-xs text-text-muted">Comparativa semestral de ingresos timbrados</p>
                </header>
                {monthlyRevenue.length === 0
                    ? <p className="text-sm text-text-muted">Sin datos de ingresos para este alcance.</p>
                    : <dl className="flex gap-1 sm:gap-3">
                        {monthlyRevenue.map((amount, index) => {
                            const monthsAgo = monthlyRevenue.length - 1 - index;
                            return <div key={monthsAgo} className="flex min-w-0 flex-1 flex-col items-center text-center">
                                <dt className="text-xs font-semibold text-text-muted">{monthsAgo ? `M-${monthsAgo}` : 'Actual'}</dt>
                                <dd className="flex w-full min-w-0 flex-1 flex-col items-center">
                                    <span role="img" aria-label={formatCurrency(amount)} tabIndex={0}
                                        className="group relative mt-2 flex h-28 w-full items-end justify-center border-b border-control-border sm:h-44">
                                        <span aria-hidden="true" className="w-full max-w-10 rounded-t-md bg-primary" style={{ height: `${Math.max(0, amount / maxChartValue) * 100}%` }} />
                                        <span aria-hidden="true" className="absolute bottom-1 z-10 hidden rounded bg-surface-card px-1 text-xs text-slate-700 group-hover:block group-focus-within:block">
                                            {formatCurrency(amount)}
                                        </span>
                                    </span>
                                </dd>
                            </div>;
                        })}
                    </dl>}
            </section>

            {/* Split row: Pipeline and Top SKUs to replace the static table */}
            <div className="grid grid-cols-1 lg:grid-cols-2 gap-5">
                {/* Pipeline & KPIs */}
                <div className="bg-surface-card rounded-2xl border border-tech-border/60 p-6 hover:shadow-lg hover:shadow-primary/4 transition-all duration-300">
                    <h3 className="font-bold text-slate-800 mb-4">Métricas Consolidadas (YTD)</h3>
                    <div className="grid grid-cols-2 gap-4">
                        <div className="min-w-0 rounded-xl border bg-surface p-3 text-center [overflow-wrap:anywhere] sm:p-4">
                            <p className="text-[10px] font-bold text-slate-400 uppercase tracking-widest">Pipeline Activo</p>
                            <p className="text-lg font-bold text-slate-800 mt-1">{formatCurrency(pip.total_pipeline_value)}</p>
                            <p className="text-[10px] text-emerald-600 font-semibold mt-1">WIN {pip.conversion_rate.toFixed(1)}%</p>
                        </div>
                        <div className="min-w-0 rounded-xl border bg-surface p-3 text-center [overflow-wrap:anywhere] sm:p-4">
                            <p className="text-[10px] font-bold text-slate-400 uppercase tracking-widest">Rutas Activas</p>
                            <p className="text-lg font-bold text-slate-800 mt-1">{ops.active_routes_count}</p>
                            <p className="text-[10px] text-blue-600 font-semibold mt-1">{formatAverageHours(ops.avg_delivery_time)}</p>
                        </div>
                        <div className="min-w-0 rounded-xl border bg-surface p-3 text-center [overflow-wrap:anywhere] sm:p-4">
                            <p className="text-[10px] font-bold text-slate-400 uppercase tracking-widest">Inv. Valorizado</p>
                            <p className="text-lg font-bold text-slate-800 mt-1">{formatCurrency(inv.inventory_total_value)}</p>
                            <p className="text-[10px] text-amber-600 font-semibold mt-1">{inv.blocked_count} Lotes Detenidos</p>
                        </div>
                        <div className="min-w-0 rounded-xl border bg-surface p-3 text-center [overflow-wrap:anywhere] sm:p-4">
                            <p className="text-[10px] font-bold text-slate-400 uppercase tracking-widest">Net Position</p>
                            <p className="text-lg font-bold text-slate-800 mt-1">{formatCurrency(fin.net_position)}</p>
                            <p className="text-[10px] text-slate-500 font-semibold mt-1">EBITDA Mapped</p>
                        </div>
                    </div>
                </div>

                {/* Top SKUs */}
                <div className="bg-surface-card rounded-2xl border border-tech-border/60 overflow-hidden hover:shadow-lg hover:shadow-primary/4 transition-all duration-300">
                    <div className="p-5 border-b border-tech-border/40">
                        <h3 className="font-bold text-slate-800">Top SKUs Valorizados (Pareto ABC)</h3>
                    </div>
                    {inv.top_skus_by_value.length === 0 ? (
                        <div className="p-8 text-center bg-surface/50">
                            <Package size={24} className="mx-auto text-slate-300 mb-2" />
                            <p className="text-sm text-slate-400">Sin movimientos de inventario en almacén</p>
                        </div>
                    ) : (
                        <TableRegion label="Top SKUs valorizados" className="rounded-none border-0">
                            <table className="erp-data-table w-full text-left text-sm">
                                <thead>
                                    <tr className="text-[10px] font-semibold text-slate-400 uppercase tracking-widest border-b border-tech-border/60 bg-surface/50">
                                        <th className="px-5 py-3">Código SKU</th>
                                        <th className="px-5 py-3 text-right">Valor Retenido Estimado</th>
                                    </tr>
                                </thead>
                                <tbody className="divide-y divide-tech-border/40">
                                    {inv.top_skus_by_value.map((skItem, i) => (
                                        <tr key={i} className="hover:bg-primary-50/30 transition-colors group">
                                            <td className="px-5 py-3.5 flex items-center gap-2">
                                                <div className="w-6 h-6 rounded bg-emerald-50 text-emerald-600 flex items-center justify-center shrink-0">
                                                    <Code size={12} strokeWidth={2.5} />
                                                </div>
                                                <p className="text-[13px] font-semibold text-slate-700 font-mono">{skItem.sku}</p>
                                            </td>
                                            <td className="px-5 py-3.5 text-right font-bold text-slate-800">
                                                {formatCurrency(skItem.value)}
                                            </td>
                                        </tr>
                                    ))}
                                </tbody>
                            </table>
                        </TableRegion>
                    )}
                </div>
            </div>
        </div>
    );
};
