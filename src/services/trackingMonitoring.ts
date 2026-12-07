export const MONITOR_STATES = {
    in_transit: 'En tránsito', stopped: 'Detenida', waiting: 'En espera', loading: 'En carga',
    unloading: 'En descarga', arrived: 'Llegada reportada', delivery_reported: 'Entrega reportada', incident: 'Incidencia',
} as const;

export const MONITOR_SOURCES = {
    provider_gps: 'GPS del proveedor', reported: 'Informada por llamada o mensaje', manual: 'Captura manual',
} as const;

export function canOpenMonitoring(role: string | null, capabilities: readonly string[] = []): boolean {
    return (role === 'operator' || role === 'admin') &&
        (capabilities.includes('tracking.monitor') ||
            (capabilities.includes('operations.read') && capabilities.includes('tracking.manage')));
}

export type MonitorState = keyof typeof MONITOR_STATES;
export type MonitorSource = keyof typeof MONITOR_SOURCES;
export type Coordinate = { lat: number; lng: number };

export type MonitorInput = {
    state: string; source: string; observedAt: string; location: string; note: string;
    latitude: string; longitude: string; accuracy: string;
};

function parseDecimal(input: string): number {
    const value = input.trim().replace(',', '.');
    return /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(value) ? Number(value) : NaN;
}

export function parseCoordinatePair(latitude: string, longitude: string): Coordinate | null {
    if (!latitude.trim() && !longitude.trim()) return null;
    const lat = parseDecimal(latitude);
    const lng = parseDecimal(longitude);
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180) {
        throw new Error('Ingresa latitud y longitud válidas, o deja ambas vacías.');
    }
    return { lat, lng };
}

export function prepareMonitorReport(input: MonitorInput, now = Date.now()) {
    if (!Object.hasOwn(MONITOR_STATES, input.state) || !Object.hasOwn(MONITOR_SOURCES, input.source)) {
        throw new Error('Selecciona el estado del viaje y la fuente.');
    }
    const when = Date.parse(input.observedAt);
    if (!Number.isFinite(when) || when > now + 5 * 60_000) throw new Error('Revisa la fecha y hora de observación.');
    const point = parseCoordinatePair(input.latitude, input.longitude);
    const location = input.location.trim();
    if (!location && !point) throw new Error('Agrega una ubicación de referencia o sus coordenadas.');
    if (location.length > 160 || input.note.trim().length > 1000) throw new Error('Acorta la referencia o la nota.');
    const accuracy = input.accuracy.trim() ? parseDecimal(input.accuracy) : null;
    if (accuracy !== null && (!point || input.source !== 'provider_gps' || !Number.isFinite(accuracy) || accuracy <= 0 || accuracy > 100000)) {
        throw new Error('Indica la precisión sólo si el GPS reportó coordenadas y un valor en metros.');
    }
    return {
        p_observed_at: new Date(when).toISOString(), p_travel_state: input.state as MonitorState,
        p_source: input.source as MonitorSource, p_location: location || null, p_note: input.note.trim() || null,
        p_lat: point?.lat ?? null, p_lng: point?.lng ?? null, p_accuracy_m: accuracy,
    };
}
