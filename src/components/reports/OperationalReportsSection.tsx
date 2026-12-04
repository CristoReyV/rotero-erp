import type { FormEvent } from 'react';
import type { ReportsTanda1, ReportsTanda1Volume } from '@/types/reports';
import { Button } from '@/components/ui/Button';
import { Feedback, TableRegion } from '@/components/ui/Surface';

export interface OperationalReportPeriod {
    from: string;
    to: string;
}

function PeriodForm({ period, onChange }: {
    period: OperationalReportPeriod | null;
    onChange: (period: OperationalReportPeriod) => void;
}) {
    const submit = (event: FormEvent<HTMLFormElement>) => {
        event.preventDefault();
        const form = new FormData(event.currentTarget);
        const from = String(form.get('dateFrom') ?? '');
        const to = String(form.get('dateTo') ?? '');
        if (!from || !to) return;
        if (from > to) {
            const end = event.currentTarget.elements.namedItem('dateTo') as HTMLInputElement;
            end.setCustomValidity('La fecha final debe ser igual o posterior a la inicial.');
            end.reportValidity();
            return;
        }
        onChange({ from, to });
    };
    return (
        <form aria-label="Periodo del resumen operativo" onSubmit={submit}
            onChange={(event) => {
                const end = event.currentTarget.elements.namedItem('dateTo') as HTMLInputElement;
                end.setCustomValidity('');
            }}
            className="grid items-end gap-3 min-[380px]:grid-cols-2 md:flex md:flex-wrap">
            <label className="grid min-w-0 gap-1 text-sm">Desde
                <input name="dateFrom" type="date" required defaultValue={period?.from}
                    className="min-h-9 w-full rounded-lg border bg-surface px-2 py-1" />
            </label>
            <label className="grid min-w-0 gap-1 text-sm">Hasta
                <input name="dateTo" type="date" required defaultValue={period?.to}
                    className="min-h-9 w-full rounded-lg border bg-surface px-2 py-1" />
            </label>
            <Button type="submit" variant="primary" className="min-[380px]:col-span-2">Aplicar periodo</Button>
        </form>
    );
}

export type OperationalReportsState =
    | { status: 'loading'; }
    | { status: 'error'; }
    | { status: 'ready'; data: ReportsTanda1; };

const countFormat = new Intl.NumberFormat('es-MX', { maximumFractionDigits: 0 });
const quantityFormat = new Intl.NumberFormat('es-MX', { maximumFractionDigits: 2 });
const displayDate = (date: string) => date.split('-').reverse().join('/');

function VolumeCells({ volume }: { volume: ReportsTanda1Volume; }) {
    return <>
        <td className="px-4 py-3 text-right">{countFormat.format(volume.operations)}</td>
        <td className="px-4 py-3 text-right">{quantityFormat.format(volume.pieces)}</td>
        <td className="px-4 py-3 text-right">{quantityFormat.format(volume.weight_kg)}</td>
    </>;
}

function GroupingTable({ title, columns, rows }: {
    title: string;
    columns: string[];
    rows: { key: string; labels: string[]; volume: ReportsTanda1Volume; }[];
}) {
    return <div className="rounded-xl border border-tech-border/60 overflow-hidden">
        <h3 className="px-4 py-3 text-sm font-bold text-slate-700">{title}</h3>
        {rows.length === 0
            ? <p className="px-4 pb-4 text-sm text-slate-400">Sin agrupaciones en este periodo.</p>
            : <TableRegion label={title} className="rounded-none border-0">
                <table className="erp-data-table w-full text-sm text-slate-600">
                    <caption className="sr-only">{title}</caption>
                    <thead className="bg-slate-50 text-xs text-slate-500">
                        <tr>
                            {columns.map(column => <th key={column} scope="col" className="px-4 py-3 text-left">{column}</th>)}
                            {['Operaciones', 'Piezas', 'Peso (kg)'].map(column =>
                                <th key={column} scope="col" className="px-4 py-3 text-right">{column}</th>)}
                        </tr>
                    </thead>
                    <tbody className="divide-y divide-tech-border/40">
                        {rows.map(row => <tr key={row.key}>
                            {row.labels.map((label, index) =>
                                <td key={index} className="px-4 py-3">{label || '—'}</td>)}
                            <VolumeCells volume={row.volume} />
                        </tr>)}
                    </tbody>
                </table>
            </TableRegion>}
    </div>;
}

export function OperationalReportsSection({ state, period, onPeriodChange }: {
    state: OperationalReportsState;
    period?: OperationalReportPeriod | null;
    onPeriodChange?: (period: OperationalReportPeriod) => void;
}) {
    const data = state.status === 'ready' ? state.data : null;
    return <section aria-labelledby="operational-report-title" aria-busy={state.status === 'loading'}
        className="erp-card space-y-5 p-4 sm:p-6">
        <header>
            <h2 id="operational-report-title" className="text-xl font-bold text-slate-800">Resumen operativo</h2>
            {data && <p className="mt-1 text-sm text-slate-500">
                Periodo: <time dateTime={data.date_from}>{displayDate(data.date_from)}</time>
                {' — '}<time dateTime={data.date_to}>{displayDate(data.date_to)}</time>
                {' · Límites incluidos'}
            </p>}
        </header>
        {onPeriodChange && <PeriodForm period={period ?? (data ? { from: data.date_from, to: data.date_to } : null)}
            onChange={onPeriodChange} />}
        {state.status === 'loading' && <Feedback>Cargando resumen operativo…</Feedback>}
        {state.status === 'error' && <Feedback error>No fue posible cargar el resumen operativo.</Feedback>}
        {data && <>
            <div>
                <h3 className="mb-3 text-sm font-bold text-slate-700">Volumen operativo</h3>
                <dl className="grid grid-cols-1 sm:grid-cols-3 gap-3">
                    {[
                        ['Operaciones', countFormat.format(data.volume.operations)],
                        ['Piezas', quantityFormat.format(data.volume.pieces)],
                        ['Peso (kg)', quantityFormat.format(data.volume.weight_kg)],
                    ].map(([label, value]) => <div key={label} className="rounded-xl border bg-surface p-4">
                        <dt className="text-xs text-slate-500">{label}</dt>
                        <dd className="mt-1 text-xl font-bold text-slate-800">{value}</dd>
                    </div>)}
                </dl>
            </div>
            <div className="rounded-xl border border-tech-border/60 overflow-hidden">
                <h3 className="px-4 py-3 text-sm font-bold text-slate-700">Conteos semanales</h3>
                {data.weekly.length === 0
                    ? <p className="px-4 pb-4 text-sm text-slate-400">No hay operaciones en este periodo.</p>
                    : <TableRegion label="Tabla de conteos semanales" className="rounded-none border-0">
                        <table className="erp-data-table w-full text-sm text-slate-600">
                            <caption className="sr-only">Conteos operativos y facturación por semana</caption>
                            <thead className="bg-slate-50 text-xs text-slate-500">
                                <tr>
                                    {['Semana que inicia', 'Creadas', 'Entregadas o cerradas', 'Cerradas', 'Facturadas (conteo)'].map((label, index) =>
                                        <th key={label} scope="col" className={'px-4 py-3 ' + (index ? 'text-right' : 'text-left')}>{label}</th>)}
                                </tr>
                            </thead>
                            <tbody className="divide-y divide-tech-border/40">
                                {data.weekly.map(week => <tr key={week.week_start}>
                                    <td className="px-4 py-3"><time dateTime={week.week_start}>{displayDate(week.week_start)}</time></td>
                                    {[week.operations_created, week.delivered, week.closed, week.billed].map((count, index) =>
                                        <td key={index} className="px-4 py-3 text-right">{countFormat.format(count)}</td>)}
                                </tr>)}
                            </tbody>
                        </table>
                    </TableRegion>}
            </div>
            <GroupingTable title="Por servicio" columns={['Tipo', 'Clase']}
                rows={data.by_service_type.map(row => ({
                    key: JSON.stringify([row.service_type, row.service_class]), labels: [row.service_type, row.service_class], volume: row,
                }))} />
            <GroupingTable title="Por zona de destino" columns={['Zona', 'País', 'Estado']}
                rows={data.by_zone.map(row => ({
                    key: JSON.stringify([row.country_code, row.state]), labels: [row.zone, row.country_code, row.state], volume: row,
                }))} />
            <GroupingTable title="Por alcance" columns={['Alcance']}
                rows={data.by_scope.map(row => ({
                    key: row.scope, labels: [row.scope === 'national' ? 'Nacional' : row.scope === 'international' ? 'Internacional' : row.scope], volume: row,
                }))} />
        </>}
    </section>;
}
