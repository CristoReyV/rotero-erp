# Recorridos empresariales y Facturama

La entrega incorpora los recorridos nuevos mediante capacidades explícitas, con la
adopción empresarial existente. Las cuentas sin capacidad en la empresa quedan
fuera de la navegación y de las acciones del servidor. Los registros históricos
sin clasificación siguen pendientes de conciliación.

| Módulo | Recorrido probado con usuarios sintéticos en Chromium |
| --- | --- |
| Comercial | Captura de cotización, precio por un perfil financiero verificado, revisión, aprobación y conversión a una operación de la misma empresa. El reintento conserva la operación. |
| Reclamaciones | Alta sobre una operación autorizada, clasificación, investigación, resolución y cierre. El reintento de alta conserva la reclamación. |
| Inventarios | Alta de lote, entrada, salida, ajuste, bloqueo y desbloqueo. El reintento devuelve el saldo de la acción original. |
| Aduanas | Alta sobre una operación autorizada, descargo a partir de una salida registrada, consulta tras recargar y cierre interno. Cada salida se registra una vez y el descargo conserva la existencia del lote. |

Las acciones se verificaron contra Postgres y Auth locales. Dos cuentas de empresas
distintas comprobaron denegación en listado y mediante identificadores directos.
Comercial y Reclamaciones conservan el rol administrador junto con las capacidades de empresa
que exige el flujo existente. El cierre de Aduanas corresponde al expediente
interno.

La prueba repetible usa `supabase/tests/wls_company_workflows.browser-fixture.sql`
y `scripts/codex/tests/wls-company-workflows.browser.mjs`. La primera sólo se
ejecuta en la base local descartable con la bandera `wls_disposable`. La segunda
acepta exclusivamente el frontend y la API de loopback, en los puertos 28786 y
28787. El proceso del arnés recibe la contraseña sintética vía
`WLS_LOCAL_TEST_PASSWORD`. La identidad de Auth local debe usar el emisor de
pruebas indicado en el fixture.

## Función fiscal productiva

El código de `fiscal-production` queda cerrado por defecto. Verifica la identidad
en Auth y exige proyecto, origen web, emisor, serie, capacidades de empresa y
expediente aprobados. El expediente congela el contenido autorizado. Las
credenciales se leen únicamente en el servidor. El REP MXN por transferencia
requiere serie reservada, aplicaciones de cobranza registradas, parcialidades y
saldos conciliados. Un pago reclamado por un REP conserva su vínculo incluso
después de que el REP se cancele. Las cuentas con notas de crédito aplicadas
requieren conciliación contable antes de usar este flujo.

El intento de emisión o cancelación se registra antes de contactar al proveedor.
Si la respuesta es ambigua, las nuevas solicitudes consultan y concilian. El
XML verificado se guarda en el expediente privado canónico. La sustitución exige
compatibilidad de empresa, emisor y receptor, vínculo 04 en el XML y sustituto
verificado antes de enviar una cancelación 01. Un ingreso con REP emitido se
retiene hasta conciliar sus complementos. El estado fiscal no modifica importes
ni pagos de Finanzas.

Las pruebas de esta entrega usan dobles del proveedor y una base aislada. Para
completar la evidencia externa se requiere acceso a Facturama sandbox. Antes de
habilitar un emisor real, se deben validar los contratos del proveedor en sandbox,
el expediente por emisor y el caso real expresamente autorizado.
