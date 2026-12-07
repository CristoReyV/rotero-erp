import assert from 'node:assert/strict';
import { test } from 'node:test';
import { canOpenMonitoring, parseCoordinatePair, prepareMonitorReport, type MonitorInput } from './trackingMonitoring';

const clock = Date.parse('2026-12-07T15:30:00Z');
const input: MonitorInput = {
    state: 'in_transit', source: 'provider_gps', observedAt: '2026-12-07T15:16:00Z',
    location: 'Tramo ficticio', note: '', latitude: '19,432608', longitude: '-99.133209', accuracy: '12.5',
};

test('pasa las coordenadas simuladas al transporte sin redondeo, y conserva la hora observada', () => {
    const report = prepareMonitorReport(input, clock);
    assert.deepEqual([report.p_lat, report.p_lng], [19.432608, -99.133209]);
    assert.equal(report.p_observed_at, '2026-12-07T15:16:00.000Z');
    assert.equal(report.p_accuracy_m, 12.5);
});

test('una ubicación textual no se transforma en coordenadas cero y no se inventa precisión', () => {
    const report = prepareMonitorReport({ ...input, source: 'reported', latitude: '', longitude: '', accuracy: '' }, clock);
    assert.deepEqual([report.p_lat, report.p_lng, report.p_accuracy_m], [null, null, null]);
    assert.deepEqual(parseCoordinatePair('0','0'), { lat: 0, lng: 0 });
});

test('rechaza coordenadas incompletas, fuera de rango y valores que no son decimales', () => {
    for (const [lat, lng] of [['19',''], ['91','-99'], ['-19','181'], ['1e1','-99'], ['NaN','-99']]) {
        assert.throws(() => parseCoordinatePair(lat, lng), /latitud y longitud/);
    }
});

test('bloquea simulación como fuente en UI, futuraciones y precisión que no reportó el GPS', () => {
    assert.throws(() => prepareMonitorReport({ ...input, source: 'simulation' }, clock), /fuente/);
    assert.throws(() => prepareMonitorReport({ ...input, observedAt: '2026-12-07T15:40:00Z' }, clock), /fecha y hora/);
    assert.throws(() => prepareMonitorReport({ ...input, source: 'manual' }, clock), /precisión/);
});

test('el menú sólo abre Monitoreo al perfil y empresa con el permiso correspondiente', () => {
    assert.equal(canOpenMonitoring('operator', ['tracking.monitor']), true);
    assert.equal(canOpenMonitoring('admin', ['tracking.manage', 'operations.read']), true);
    assert.equal(canOpenMonitoring('admin', ['tracking.manage']), false);
    assert.equal(canOpenMonitoring('finance', ['tracking.monitor']), false);
    assert.equal(canOpenMonitoring('operator', ['operations.read']), false);
});
