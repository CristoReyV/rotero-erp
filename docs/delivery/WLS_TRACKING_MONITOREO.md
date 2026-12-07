# Tracking · Monitoreo interno

Base de integración `d08910ae962fdcdd9d72882fb71d31dff472b6c1` (`release/wls-piloto-20261204`). El candidato se ensaya en aislamiento. La activación de staging queda sujeta al respaldo restaurado y a los controles de publicación.

## Flujo

1. En la empresa seleccionada, Supervisión abre **Tracking**, busca el folio y selecciona a una persona elegible como **Responsable de Monitoreo**.
2. La persona asignada ve ese envío en su bandeja y usa **Publicar actualización**. Registra la hora observada, el estado reportado, el origen del dato, el lugar o las coordenadas y una nota opcional. Si el proveedor informó precisión, puede capturarla en metros.
3. Supervisión y la persona asignada consultan el historial y la última posición con coordenadas. El detalle visible vuelve a consultar los permisos y los datos cada 30 segundos, también en páginas anteriores. El mapa usa teselas de CARTO al solicitarlo y mantiene el pin abierto cuando cambia la última posición. Las coordenadas guardadas determinan el pin sin ajuste a la carretera.
4. La publicación permanece en el ERP. No envía correos ni altera hitos del operador, POD, estado de la operación o enlace público. Este corte no importa correos, no adjunta capturas y no conecta automáticamente el GPS del proveedor.

## Accesos

Roles ERP existentes `operator` o `admin`. Monitoreo requiere acceso de empresa vigente, `tracking.monitor` en esa empresa y una asignación vigente para ese envío. Supervisión requiere `operations.read` y `tracking.manage`; puede ver y asignar, pero no publicar sin la concesión y la asignación de Monitoreo. Los permisos se comprueban en el servidor. La migración no otorga accesos ni modifica filas existentes. No hay acceso consolidado al panel.

## Pruebas y siguiente paso

- `npm run lint`, `npm run build -- --mode staging` y las pruebas TypeScript focalizadas. Ejecuta con `node --import tsx --test src/services/trackingMonitoring.test.ts src/services/trackingContracts.test.ts src/store/companyStore.test.ts`.
- `supabase/tests/wls_tracking_monitoring.sql` usa una transacción revertida. Sus 62 aserciones verifican, entre otros casos, asignaciones y denegaciones entre empresas, reintento sin duplicado, exclusión del historial interno en el enlace público y un punto GPS por el RPC existente del chofer. Los ocho puntos de Monitoreo regresaron con **0 m de diferencia** entre coordenadas enviadas y leídas por la consulta que alimenta el mapa. Esto no valida el render en navegador, la cobertura de GPS, ni la exactitud en carretera.
- El replay con PostgreSQL, Auth y Storage nativos de Supabase completó las 74 migraciones históricas sin modificar sus archivos ni omitir controles. Después se ejecutaron el delta de Monitoreo, sus 62 aserciones y las 58 aserciones de `cierre04_tracking_workflow.sql` para los recorridos de Tracking existentes. Las suites revierten sus datos.
- Chromium de escritorio y emulación a 390 px comprobaron asignación, separación por empresa, reasignación, ubicación textual, reintento tras una respuesta perdida, reporte atrasado, historial, mapa, alcance del enlace público y GPS simulado del chofer. Los ocho puntos tuvieron 0 m de diferencia al guardar. Al reconstruir el centro del marcador desde los píxeles de Leaflet en zoom 13, la mediana fue 5,03 m y el máximo 10,37 m. La actualización manual mostró el reporte en 3,88 s de mediana y 6,38 s de máximo. La muestra automática apareció en 27,24 s. Estas cifras corresponden al entorno aislado con teselas de prueba.

## Medición con unidad de prueba

1. Usar una unidad, una operación y cuentas dedicadas a QA. Sincronizar el reloj del equipo de referencia, el dispositivo que reporta y la pantalla de Supervisión en UTC. Registrar la hora y la incertidumbre del equipo de referencia.
2. Capturar al menos ocho puntos comparables, con la unidad detenida y en movimiento. Incluir zonas de cielo abierto, obstrucciones y un tramo de señal intermitente. Para cada reporte, correlacionar por hora observada el punto de referencia y el que guarda el ERP. Identificar qué muestras carecen de un punto de referencia comparable.
3. Calcular la distancia geodésica entre cada par, y reportar mediana, percentil 95, máximo y número de muestras. Registrar aparte el redondeo visual del pin, los metros declarados por el proveedor y los tiempos desde la observación hasta la publicación y desde la publicación hasta que Supervisión ve el reporte. Separar la actualización automática de la manual.
4. Probar un reporte tardío y un reintento. Conservar evidencia sanitizada y revocar los enlaces de QA. Los puntos inyectados en laboratorio miden el transporte y la representación en pantalla. La prueba en carretera mide el error físico del sistema.
