import { useEffect, useRef, useState, type FormEvent } from 'react';
import { downloadCompanyFile } from '@/services/companyDelivery.service';
import {
    correctIssuedIncome, downloadIncomeAnnex, encodeIncomeXml, findIncomeReplacement, getIncomeAccountingReview,
    incomeLinkMessage, linkIssuedIncome, loadIssuedIncomeContext, resolveIncomeAccountingReview, reviewIssuedIncome,
    type IncomeAccountingReview, type IncomeFolioReview, type IssuedIncomeContext,
} from '@/services/issuedIncomeLinks.service';

interface Review {
    xml: string;
    revision: number;
    folios: IncomeFolioReview[];
}

const secondaryButton = 'rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold disabled:opacity-50';

export function IssuedIncomeLinks({ tenantId, cfdiId, canManage, canDownload }: {
    tenantId: string; cfdiId: string; canManage: boolean; canDownload: boolean;
}) {
    const [context, setContext] = useState<IssuedIncomeContext | null>(null);
    const [loading, setLoading] = useState(true);
    const [refresh, setRefresh] = useState(0);
    const [folioLines, setFolioLines] = useState('');
    const [removeId, setRemoveId] = useState('');
    const [reason, setReason] = useState('');
    const [annexVersion, setAnnexVersion] = useState('');
    const [accounting, setAccounting] = useState<IncomeAccountingReview | null>(null);
    const [resolution, setResolution] = useState('');
    const [replacementUuid, setReplacementUuid] = useState('');
    const [xmlFile, setXmlFile] = useState<File | null>(null);
    const [review, setReview] = useState<Review | null>(null);
    const [busy, setBusy] = useState(false);
    const inFlight = useRef(false);
    const [error, setError] = useState('');
    const [notice, setNotice] = useState('');

    useEffect(() => {
        let active = true;
        setLoading(true);
        setContext(null);
        setError('');
        setAccounting(null);
        void Promise.allSettled([
            canManage ? loadIssuedIncomeContext(tenantId, cfdiId) : Promise.resolve(null),
            getIncomeAccountingReview(tenantId, cfdiId),
        ])
            .then(([links, reviewStatus]) => {
                if (!active) return;
                if (reviewStatus.status === 'fulfilled') setAccounting(reviewStatus.value);
                if (links.status === 'fulfilled') setContext(links.value);
                else setError(links.reason.message);
            })
            .catch((failure: Error) => { if (active) setError(failure.message); })
            .finally(() => { if (active) setLoading(false); });
        return () => { active = false; };
    }, [tenantId, cfdiId, canManage, refresh]);

    function clearReview() {
        setReview(null);
        setNotice('');
        setError('');
    }

    async function run(action: () => Promise<void>) {
        if (inFlight.current) return;
        inFlight.current = true;
        setBusy(true);
        setError('');
        try {
            await action();
        } catch (failure) {
            setError(failure instanceof Error ? failure.message : 'No fue posible verificar el vínculo.');
        } finally {
            inFlight.current = false;
            setBusy(false);
        }
    }

    function reviewFolios(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        if (!context || inFlight.current) return;
        clearReview();
        void run(async () => {
            const folios = [...new Set<string>(folioLines.split(/\r?\n/).map((value) => value.trim()).filter(Boolean))];
            if (removeId && (!reason.trim() || folios.length > 1)) {
                throw new Error('Indica el motivo y, si corresponde, un solo folio de reemplazo.');
            }
            if (!removeId && (folios.length < 1 || folios.length > 100)) {
                throw new Error('Introduce entre 1 y 100 folios distintos, uno por línea.');
            }
            let file: Blob;
            try {
                file = xmlFile ?? (await downloadCompanyFile(tenantId, context.xml_file_id)).blob;
            } catch {
                throw new Error('El XML registrado no se pudo descargar con esta sesión. Selecciona el archivo original si ya cuentas con él.');
            }
            const xml = await encodeIncomeXml(file);
            const result = folios.length
                ? await reviewIssuedIncome(tenantId, cfdiId, folios, xml)
                : { results: [], revision: context.revision };
            setReview({ xml, folios: result.results, revision: result.revision });
        });
    }

    const readyIds: string[] = review?.folios.flatMap((folio: IncomeFolioReview) =>
        folio.status === 'ready' ? [folio.operation_id] : [],
    ) ?? [];

    function confirmLinks() {
        if (!review || inFlight.current) return;
        void run(async () => {
            try {
                if (removeId) {
                    const result = await correctIssuedIncome(tenantId, cfdiId, removeId, readyIds,
                        reason, review.xml, review.revision);
                    setNotice(result.under_review ? 'Se abrió una revisión de Contabilidad.' : 'Se guardó la corrección.');
                    setRemoveId('');
                    setReason('');
                    setFolioLines('');
                } else if (readyIds.length) {
                    const count = await linkIssuedIncome(tenantId, cfdiId, readyIds, review.xml, review.revision);
                    setNotice(count === 0 ? 'Los folios ya estaban vinculados.' : `Folios vinculados: ${count}.`);
                }
                setRefresh((previous) => previous + 1);
            } finally {
                setReview(null);
            }
        });
    }

    const mayConfirm = removeId ? (review?.folios.length === 0 || readyIds.length === 1) : readyIds.length > 0;
    const versions = accounting?.annex_revisions ?? [];

    function resolveReview(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        void run(async () => {
            const uuid = replacementUuid.trim();
            const replacement = uuid ? await findIncomeReplacement(tenantId, cfdiId, uuid) : null;
            const xml = replacement ? await encodeIncomeXml((await downloadCompanyFile(tenantId, replacement.xml_file_id)).blob) : null;
            await resolveIncomeAccountingReview(tenantId, cfdiId, resolution, replacement?.id ?? null, xml);
            setNotice('Resolución registrada. Los movimientos y saldos se conservan.');
            setResolution('');
            setReplacementUuid('');
            setRefresh((previous) => previous + 1);
        });
    }

    return (
        <section aria-label="Vincular factura a folios" className="space-y-3 rounded-xl border border-slate-200 p-4">
            <h3 className="text-sm font-bold text-slate-800">Vincular factura a folios internos</h3>
            {loading && <p role="status" className="text-xs text-slate-600">Verificando la factura y sus vínculos…</p>}
            {error && <p role="alert" className="text-xs text-red-700">{error}</p>}
            {notice && <p role="status" className="text-xs font-semibold text-emerald-800">{notice}</p>}
            {accounting?.pending && (
                <form onSubmit={resolveReview} className="space-y-2 rounded-lg border border-amber-200 p-3 text-xs">
                    <p className="font-semibold text-amber-800">En revisión de Contabilidad</p>
                    <label className="block space-y-1">
                        <span>Resolución de Contabilidad</span>
                        <textarea required maxLength={500} value={resolution}
                            onChange={(event) => setResolution(event.target.value)}
                            className="block w-full rounded-lg border border-slate-200 p-2" />
                    </label>
                    <label className="block space-y-1">
                        <span>UUID fiscal del sustituto (si corresponde)</span>
                        <input value={replacementUuid} maxLength={36} onChange={(event) => setReplacementUuid(event.target.value)}
                            className="block w-full rounded-lg border border-slate-200 p-2" />
                    </label>
                    <button type="submit" className={secondaryButton} disabled={busy}>Registrar resolución</button>
                </form>
            )}
            {canDownload && <div className="flex flex-wrap items-end gap-2">
                <button type="button" disabled={busy || loading} className={secondaryButton}
                    onClick={() => void run(() => downloadIncomeAnnex(tenantId, cfdiId, annexVersion ? Number(annexVersion) : undefined))}>
                    Descargar PDF interno de folios
                </button>
                {versions.length > 1 && (
                    <label className="space-y-1 text-xs text-slate-700">
                        <span>Versión del anexo</span>
                        <select className="block rounded-lg border border-slate-200 px-2 py-1"
                            value={annexVersion} onChange={(event) => setAnnexVersion(event.target.value)}>
                            <option value="">Vigente</option>
                            {versions.slice(1).map((version) => <option key={version} value={version}>{version}</option>)}
                        </select>
                    </label>
                )}
            </div>}
            {canManage && !loading && !context && (
                <button type="button" className={secondaryButton} onClick={() => setRefresh((previous) => previous + 1)}>
                    Volver a consultar factura
                </button>
            )}
            {context && (
                <>
                    <div className="text-xs text-slate-700">
                        <h4 className="font-semibold">Folios vinculados</h4>
                        {context.links.length ? (
                            <ul className="ml-4 mt-1 list-disc" aria-label="Folios vinculados">
                                {context.links.map((link) => <li key={link.operation_id}>{link.folio}</li>)}
                            </ul>
                        ) : <p className="mt-1">Aún no hay folios vinculados a esta factura.</p>}
                    </div>
                    <form onSubmit={reviewFolios}>
                        <fieldset disabled={busy || loading} className="space-y-3">
                            {context.links.length > 0 && (
                                <label className="block space-y-1 text-xs text-slate-700">
                                    <span>Corregir un vínculo</span>
                                    <select value={removeId} className="block rounded-lg border border-slate-200 px-2 py-1"
                                        onChange={(event) => { setRemoveId(event.target.value); clearReview(); }}>
                                        <option value="">Vincular folios</option>
                                        {context.links.map((link) => <option key={link.operation_id} value={link.operation_id}>{link.folio}</option>)}
                                    </select>
                                </label>
                            )}
                            {removeId && (
                                <label className="block space-y-1 text-xs text-slate-700">
                                    <span>Motivo de la corrección</span>
                                    <input required maxLength={500} value={reason} className="block w-full rounded-lg border border-slate-200 p-2"
                                        onChange={(event) => { setReason(event.target.value); clearReview(); }} />
                                </label>
                            )}
                            <label className="block space-y-1 text-xs font-semibold text-slate-700">
                                <span>{removeId ? 'Folio de reemplazo (opcional)' : 'Folios internos, uno por línea'}</span>
                                <textarea
                                    value={folioLines}
                                    onChange={(event) => { setFolioLines(event.target.value); clearReview(); }}
                                    rows={4}
                                    maxLength={102_400}
                                    required={!removeId}
                                    className="block w-full rounded-lg border border-slate-200 px-3 py-2 font-mono font-normal"
                                />
                            </label>
                            <label className="block space-y-1 text-xs text-slate-600">
                                <span>XML original (opcional si el XML registrado está disponible)</span>
                                <input
                                    type="file"
                                    accept=".xml,application/xml,text/xml"
                                    onChange={(event) => { setXmlFile(event.target.files?.[0] ?? null); clearReview(); }}
                                    className="block max-w-full text-xs"
                                />
                            </label>
                            <button type="submit" className={secondaryButton}>{removeId ? 'Revisar corrección' : 'Revisar folios'}</button>
                        </fieldset>
                    </form>
                    {busy && <p role="status" className="text-xs text-slate-600">Verificando la solicitud…</p>}
                    {review && (
                        <div className="space-y-2 border-t border-slate-100 pt-3">
                            <h4 className="text-xs font-semibold text-slate-700">Resultado de la revisión</h4>
                            <ul className="divide-y divide-slate-100 rounded-lg border border-slate-100">
                                {review.folios.map((folio) => (
                                    <li key={folio.folio} className="px-3 py-2 text-xs">
                                        <span className="block whitespace-pre-wrap break-words font-semibold text-slate-800">{folio.folio}</span>
                                        {folio.status === 'rejected' ? (
                                            <span className="text-red-700">Rechazado. {incomeLinkMessage(folio.reason)}</span>
                                        ) : (
                                            <span className="text-slate-600">
                                                {folio.status === 'ready' ? 'Se vinculará' : 'Ya vinculado a esta factura'}
                                            </span>
                                        )}
                                    </li>
                                ))}
                            </ul>
                            {mayConfirm && (
                                <button
                                    type="button"
                                    disabled={busy}
                                    onClick={confirmLinks}
                                    className="rounded-lg bg-primary px-3 py-2 text-xs font-semibold text-white disabled:opacity-50"
                                >
                                    {removeId ? 'Confirmar corrección' : readyIds.length === 1 ? 'Vincular 1 folio' : `Vincular ${readyIds.length} folios`}
                                </button>
                            )}
                        </div>
                    )}
                </>
            )}
        </section>
    );
}
