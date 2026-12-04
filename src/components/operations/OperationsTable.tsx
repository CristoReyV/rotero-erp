import { CalendarClock, ChevronRight, MapPin, Truck, UserRound } from 'lucide-react';
import { Badge } from '@/components/Badge';
import type { Operation } from '@/types/operations';
import { formatOperationDate, getOperationStatus } from './operationsControl';
import { TableRegion } from '@/components/ui/Surface';

interface OperationsTableProps {
    operations: Operation[];
    selectedId: string | null;
    onSelect: (operation: Operation) => void;
    selectedBulkIds?: Set<string>;
    onToggleBulk?: (operation: Operation) => void;
    onToggleAll?: () => void;
}

const AssignmentSummary = ({ operation }: { operation: Operation }) => (
    <div className="space-y-1">
        <p className="flex items-center gap-1.5 text-xs font-medium text-slate-600">
            <UserRound size={12} className="text-slate-400" />
            {operation.driver_name || 'Operador por confirmar'}
        </p>
        <p className="flex items-center gap-1.5 text-[11px] text-slate-400">
            <Truck size={12} /> {operation.vehicle_ref || 'Unidad por confirmar'}
        </p>
    </div>
);

export function OperationsTable({ operations, selectedId, onSelect, selectedBulkIds, onToggleBulk, onToggleAll }: OperationsTableProps) {
    return (
        <div className="erp-card overflow-hidden">
            <TableRegion label="Tabla de operaciones" className="hidden rounded-none border-0 md:block">
                <table className="erp-data-table w-full min-w-[880px] text-left text-sm">
                    <thead className="border-b bg-surface">
                        <tr className="text-[10px] font-bold uppercase tracking-widest text-slate-400">
                            {onToggleBulk && <th className="w-10 px-3 py-3.5"><input aria-label="Seleccionar todas las operaciones visibles" type="checkbox" checked={operations.length > 0 && operations.every((item) => selectedBulkIds?.has(item.db_id ?? item.id))} onChange={onToggleAll} /></th>}
                            <th className="px-5 py-3.5">Referencia / cliente</th>
                            <th className="px-5 py-3.5">Ruta disponible</th>
                            <th className="px-5 py-3.5">Estado</th>
                            <th className="px-5 py-3.5">Asignación conocida</th>
                            <th className="px-5 py-3.5">Salida planeada</th>
                            <th className="w-12 px-3 py-3.5"><span className="sr-only">Abrir panel</span></th>
                        </tr>
                    </thead>
                    <tbody className="divide-y divide-tech-border/40">
                        {operations.map((operation) => {
                            const status = getOperationStatus(operation.status);
                            const selected = selectedId === operation.id;
                            return (
                                <tr
                                    key={operation.id}
                                    onClick={() => onSelect(operation)}
                                    className={`cursor-pointer transition-colors ${selected ? 'bg-primary-50/60' : 'hover:bg-surface'}`}
                                >
                                    {onToggleBulk && <td className="px-3 py-4"><input aria-label={`Seleccionar ${operation.id}`} type="checkbox" checked={selectedBulkIds?.has(operation.db_id ?? operation.id) ?? false} onClick={(event) => event.stopPropagation()} onChange={() => onToggleBulk(operation)} /></td>}
                                    <td className={`border-l-3 px-5 py-4 ${selected ? 'border-l-primary' : 'border-l-transparent'}`}>
                                        <p className="font-bold text-primary">{operation.id}</p>
                                        <p className="mt-0.5 max-w-[220px] truncate text-xs font-medium text-slate-600">{operation.client}</p>
                                    </td>
                                    <td className="px-5 py-4">
                                        <p className="flex items-center gap-1.5 text-xs font-semibold text-slate-600">
                                            <MapPin size={13} className="text-slate-400" /> {operation.route || 'Datos por confirmar'}
                                        </p>
                                        <p className="mt-1 max-w-[220px] truncate text-[11px] text-slate-400">{operation.type || 'Sin resumen de ruta'}</p>
                                    </td>
                                    <td className="px-5 py-4"><Badge variant={status.variant}>{status.label}</Badge></td>
                                    <td className="px-5 py-4"><AssignmentSummary operation={operation} /></td>
                                    <td className="px-5 py-4 text-xs text-slate-500">
                                        <span className="flex items-center gap-1.5"><CalendarClock size={13} /> {formatOperationDate(operation.planned_departure)}</span>
                                    </td>
                                    <td className="px-3 py-4 text-slate-300">
                                        <button type="button" aria-label={`Abrir panel de ${operation.id}`}
                                            className="grid size-9 place-items-center rounded-lg text-primary hover:bg-surface"
                                            onClick={event => { event.stopPropagation(); onSelect(operation); }}>
                                            <ChevronRight size={17} />
                                        </button>
                                    </td>
                                </tr>
                            );
                        })}
                    </tbody>
                </table>
            </TableRegion>

            <div className="divide-y divide-tech-border/40 md:hidden">
                {operations.map((operation) => {
                    const status = getOperationStatus(operation.status);
                    const selected = selectedId === operation.id;
                    return (
                        <article key={operation.id} className={`flex items-start ${selected ? 'bg-primary-50/60' : 'bg-surface-card'}`}>
                            {onToggleBulk && <input aria-label={`Seleccionar ${operation.id}`} type="checkbox" className="ml-4 mt-5 shrink-0" checked={selectedBulkIds?.has(operation.db_id ?? operation.id) ?? false} onChange={() => onToggleBulk(operation)} />}
                            <button type="button" aria-label={`Abrir panel de ${operation.id}`} onClick={() => onSelect(operation)}
                                className="erp-operation-card min-w-0 flex-1 p-4 text-left transition-colors hover:bg-surface">
                                <span className="flex flex-wrap items-start justify-between gap-2">
                                    <span className="min-w-0">
                                        <span className="block font-bold break-all text-primary">{operation.id}</span>
                                        <span className="mt-0.5 block break-words text-sm font-semibold text-slate-700">{operation.client}</span>
                                    </span>
                                    <Badge variant={status.variant}>{status.label}</Badge>
                                </span>
                                <span className="mt-3 grid gap-2 text-xs text-slate-500 [overflow-wrap:anywhere]">
                                    <span className="flex items-center gap-2 break-words"><MapPin size={13} className="shrink-0" /> {operation.route || 'Ruta por confirmar'}</span>
                                    <span className="flex items-center gap-2 break-words"><UserRound size={13} className="shrink-0" /> {operation.driver_name || 'Operador del proveedor por confirmar'}</span>
                                    <span className="flex items-center gap-2"><CalendarClock size={13} className="shrink-0" /> {formatOperationDate(operation.planned_departure)}</span>
                                </span>
                            </button>
                        </article>
                    );
                })}
            </div>
        </div>
    );
}
