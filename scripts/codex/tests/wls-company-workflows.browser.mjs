import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';

const require = createRequire(resolve('package.json'));
const { chromium } = require(process.env.WLS_LOCAL_PLAYWRIGHT ?? 'playwright');
const origin = 'http://127.0.0.1:28786';
const tenant = '80000000-0000-4000-8000-000000000001';
const companyA = '80000000-0000-4000-8000-000000000010';
const companyB = '80000000-0000-4000-8000-000000000020';
const suffix = randomUUID().slice(0, 8);
const quoteName = 'Cotización QA A ' + suffix;
const claimName = 'Reclamación QA A ' + suffix;
const sku = 'SKU-QA-A-' + suffix;
const pedimento = 'PED-QA-A-' + suffix;
const browser = await chromium.launch();

async function login(company) {
    const context = await browser.newContext();
    await context.route('**/*', (route) => {
        const host = new URL(route.request().url()).origin;
        return [origin, 'http://127.0.0.1:28787'].includes(host) ? route.continue() : route.abort();
    });
    const page = await context.newPage();
    await page.goto(origin + '/login');
    await page.locator('input[type=email]').fill(`local-${company}@example.test`);
    assert.ok(process.env.WLS_LOCAL_TEST_PASSWORD);
    await page.locator('input[type=password]').fill(process.env.WLS_LOCAL_TEST_PASSWORD);
    await page.getByRole('button', { name: 'Ingresar', exact: true }).click();
    await page.waitForURL('**/dashboard', { timeout: 20000 });
    await page.getByRole('heading', { name: 'Resumen empresarial' }).waitFor();
    return { context, page };
}

async function readAction(page, button) {
    const awaited = page.waitForResponse((response) =>
        new URL(response.url()).pathname === '/rest/v1/rpc/rpc_wls_module_action');
    await page.getByRole('button', { name: button, exact: true }).click();
    const response = await awaited;
    assert.equal(response.status(), 200);
    const data = await response.json();
    assert.equal(data.error, undefined, `${button}: ${data.error}`);
    await page.getByText('Acción guardada.', { exact: true }).waitFor();
    return data;
}

async function repeat(page, receipt) {
    assert.deepEqual(await readAction(page, 'Reenviar última acción'), receipt);
}

async function readForbidden(page, module, company, values = {}) {
    return page.evaluate(async ({ tenant, company, module, values }) => {
        const { supabase } = await import('/src/lib/supabase.ts');
        const action = Boolean(values.p_action);
        const result = await supabase.rpc(action ? 'rpc_wls_module_action' : 'rpc_wls_module_list', {
            p_tenant_id: tenant, p_company_id: company, p_module: module,
            ...(action ? { p_request_id: crypto.randomUUID(), p_record_id: null } : {}),
            ...values,
        });
        return result.data?.error ?? result.error?.code;
    }, { tenant, company, module, values });
}

async function navigate(page, route, title) {
    await page.getByRole('link', { name: title, exact: true }).click();
    await page.waitForURL('**/' + route);
    await page.getByRole('heading', { name: title, exact: true }).waitFor();
    await page.getByRole('textbox', { name: 'Buscar', exact: true }).waitFor();
}

const references = {};
try {
    const { page, context } = await login('a');
    await navigate(page, 'commercial', 'Comercial');
    await page.getByText('Crear cotización', { exact: true }).click();
    await page.getByLabel('Nombre de la cotización').fill(quoteName);
    await page.getByLabel('Cliente', { exact: true }).selectOption({ label: 'Cliente QA' });
    await page.getByLabel('Servicio', { exact: true }).fill('Transporte terrestre');
    await page.getByLabel('Municipio de origen').fill('Monterrey');
    await page.getByLabel('Estado de origen').fill('Nuevo León');
    await page.getByLabel('País de origen').selectOption('MX');
    await page.getByLabel('Municipio de destino').fill('Saltillo');
    await page.getByLabel('Estado de destino').fill('Coahuila');
    await page.getByLabel('País de destino').selectOption('MX');
    await page.getByLabel('Inicio de ventana').fill('2026-12-01T09:00');
    await page.getByLabel('Fin de ventana').fill('2026-12-01T11:00');
    await page.getByLabel('Descripción de carga').fill('Contenedor de prueba');
    await page.getByLabel('Moneda', { exact: true }).selectOption('MXN');
    references.quote = (await readAction(page, 'Guardar registro')).id;
    await page.getByRole('button', { name: quoteName, exact: true }).click();
    await page.getByLabel('Nuevo precio', { exact: true }).fill('1200');
    await page.getByLabel('Moneda del precio', { exact: true }).selectOption('MXN');
    await readAction(page, 'Guardar precio');
    await readAction(page, 'Enviar a revisión');
    await readAction(page, 'Aprobar cotización');
    const conversion = await readAction(page, 'Convertir en operación');
    await repeat(page, conversion);
    await page.reload();
    await page.getByRole('button', { name: quoteName, exact: true }).click();
    await page.getByText('Operación creada en esta empresa').waitFor();
    assert.equal(await readForbidden(page, 'commercial', companyB), 'unauthorized');
    console.log('PASS commercial create, review, approval, conversion, replay, reload, isolation');

    await navigate(page, 'claims', 'Reclamaciones');
    await page.getByText('Registrar reclamación', { exact: true }).click();
    await page.getByLabel('Operación', { exact: true }).selectOption({ label: 'QA-BASE-A' });
    await page.getByLabel('Asunto', { exact: true }).fill(claimName);
    await page.getByLabel('Descripción', { exact: true }).fill('Incidencia sintética del servicio');
    await page.getByLabel('Tipo de reclamación').selectOption('delay');
    const claim = await readAction(page, 'Guardar registro');
    references.claim = claim.id;
    await repeat(page, claim);
    await page.getByRole('button', { name: claimName, exact: true }).click();
    for (const status of ['triage', 'investigating', 'resolved', 'closed']) {
        await page.getByLabel('Nuevo estado').selectOption(status);
        await page.getByLabel('Motivo del cambio').fill('Evidencia sintética del cambio');
        await readAction(page, 'Guardar estado');
    }
    await page.getByRole('listitem').filter({ hasText: claimName }).getByText('Cerrada', { exact: true }).waitFor();
    console.log('PASS claims create, replay and close');

    await navigate(page, 'inventory', 'Inventarios');
    await page.getByText('Crear lote', { exact: true }).click();
    await page.getByLabel('SKU', { exact: true }).fill(sku);
    await page.getByLabel('Lote', { exact: true }).fill('LOTE-QA-A');
    await page.getByLabel('Unidad', { exact: true }).fill('Piezas');
    await page.getByLabel('Almacén', { exact: true }).fill('Almacén QA');
    references.lot = (await readAction(page, 'Guardar registro')).id;
    await page.getByRole('button', { name: sku, exact: true }).click();
    const move = async (kind, delta) => {
        await page.getByLabel('Tipo de movimiento').selectOption(kind);
        await page.getByLabel('Cantidad', { exact: true }).fill(String(delta));
        await page.getByLabel('Motivo del movimiento').fill('Movimiento sintético');
        return readAction(page, 'Registrar movimiento');
    };
    const receipt = await move('receipt', 10);
    assert.equal(receipt.quantity_after, 10);
    await repeat(page, receipt);
    const outbound = await move('shipment', 4);
    assert.equal(outbound.quantity_after, 6);
    references.outbound = outbound.id;
    await page.locator('li').filter({ hasText: sku }).getByText('6 Piezas', { exact: true }).waitFor();
    await page.getByLabel('Motivo de disponibilidad').fill('Control QA del lote');
    const blocked = await readAction(page, 'Bloquear lote');
    assert.equal(blocked.status, 'blocked');
    await repeat(page, blocked);
    await page.getByRole('button', { name: 'Desbloquear lote', exact: true }).waitFor();
    assert.equal(await page.getByRole('button', { name: 'Registrar movimiento', exact: true }).count(), 0);
    await page.getByLabel('Motivo de disponibilidad').fill('Control QA completado');
    assert.equal((await readAction(page, 'Desbloquear lote')).status, 'available');
    assert.equal((await move('adjustment', 1)).quantity_after, 7);
    assert.equal((await move('adjustment', -1)).quantity_after, 6);
    console.log('PASS inventory create, receipt, replay, shipment, lock, unblock and adjustment');

    await navigate(page, 'customs', 'Aduanas');
    await page.getByText('Registrar pedimento', { exact: true }).click();
    await page.getByLabel('Operación', { exact: true }).selectOption({ label: 'QA-BASE-A' });
    await page.getByLabel('Número de pedimento').fill(pedimento);
    await page.getByLabel('Aduana', { exact: true }).fill('Aduana sintética');
    await page.getByLabel('Régimen').fill('Régimen sintético');
    references.customs = (await readAction(page, 'Guardar registro')).id;
    await page.getByRole('button', { name: pedimento, exact: true }).click();
    await page.getByLabel('Salida de inventario').selectOption(references.outbound);
    const discharge = await readAction(page, 'Registrar descargo');
    assert.equal(discharge.quantity, 4);
    await repeat(page, discharge);
    await page.reload();
    await page.getByRole('button', { name: pedimento, exact: true }).click();
    await page.getByText(sku + ' · 4 Piezas', { exact: true }).waitFor();
    assert.equal(await page.getByText(sku + ' · 4 Piezas', { exact: true }).count(), 1);
    await page.getByLabel('Motivo del cierre interno').fill('Verificación QA completada');
    const closed = await readAction(page, 'Cerrar expediente interno');
    assert.equal(closed.status, 'closed');
    await repeat(page, closed);
    await navigate(page, 'inventory', 'Inventarios');
    await page.locator('li').filter({ hasText: sku }).getByText('6 Piezas', { exact: true }).waitFor();
    console.log('PASS customs create, discharge from shipment, replay, reload, unchanged stock');
    await context.close();

    const b = await login('b');
    for (const [route, title] of [
        ['commercial', 'Comercial'], ['claims', 'Reclamaciones'], ['inventory', 'Inventarios'], ['customs', 'Aduanas'],
    ]) {
        await navigate(b.page, route, title);
        await b.page.getByText('Sin registros para esta búsqueda.', { exact: true }).waitFor();
        assert.equal(await readForbidden(b.page, route, companyA), 'unauthorized');
    }
    assert.equal(await readForbidden(b.page, 'claims', companyB, {
        p_action: 'transition', p_record_id: references.claim, p_payload: { status: 'resolved', reason: 'QA' },
    }), 'not_found_or_unauthorized');
    assert.equal(await readForbidden(b.page, 'commercial', companyB, {
        p_action: 'approve', p_record_id: references.quote, p_payload: {},
    }), 'not_found_or_unauthorized');
    assert.equal(await readForbidden(b.page, 'inventory', companyB, {
        p_action: 'block_lot', p_record_id: references.lot, p_payload: { reason: 'QA' },
    }), 'not_found_or_unauthorized');
    assert.equal(await readForbidden(b.page, 'customs', companyB, {
        p_action: 'discharge', p_record_id: references.customs, p_payload: { movement_id: references.outbound },
    }), 'not_found_or_unauthorized');
    console.log('PASS other company cannot list or change company A records');
    await b.context.close();

    const operator = await login('operator');
    await navigate(operator.page, 'inventory', 'Inventarios');
    await operator.page.getByRole('button', { name: sku, exact: true }).waitFor();
    assert.equal(await operator.page.getByRole('link', { name: 'Comercial', exact: true }).count(), 0);
    assert.equal(await operator.page.getByRole('link', { name: 'Reclamaciones', exact: true }).count(), 0);
    assert.equal(await readForbidden(operator.page, 'commercial', companyA), 'unauthorized');
    assert.equal(await readForbidden(operator.page, 'claims', companyA), 'unauthorized');
    console.log('PASS operator sees authorized stock, admin boundaries remain enforced');
    await operator.context.close();
} finally {
    await browser.close();
}
