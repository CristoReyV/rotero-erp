# Accesos por área y cartera compartida

El cambio propone una migración para aplicar después de Monitoreo. La rama de Monitoreo es la base del PR para mostrar exclusivamente el delta de accesos. El piloto de staging sigue utilizando el frontend de Monitoreo.

## Entrada y alcance

| Área | Pantalla inicial | Permisos efectivos |
| --- | --- | --- |
| Dirección | Panel general | Membresía admin y las empresas autorizadas. Las capacidades financieras sensibles conservan sus concesiones y vinculaciones verificadas. |
| Clientes y proveedores | Clientes y proveedores | `partners.read` y `partners.write` se conceden individualmente por empresa. Cualquier persona autorizada puede continuar el trabajo de la otra en la misma ficha. |
| Monitoreo | Tracking | `tracking.monitor` y asignación vigente del envío. |
| Supervisión | Tracking | `tracking.manage` y `operations.read`. Puede asignar y reasignar. |
| Tráfico | Operaciones | Capacidades operativas y de evidencia existentes según concesión. |
| Tesorería | Finanzas | Capacidades explícitas de cuentas por cobrar y aplicación de pagos. El ERP registra referencias de pago. No tiene un módulo independiente de cuentas bancarias para habilitar en este corte. |
| Facturación | Facturación | `billing.document.read` para los datos del CFDI propio. `fiscal.payment` habilita lectura de complementos. La vista omite referencias bancarias, notas financieras y saldos de cobranza. |
| Cotizaciones | Comercial | `pipeline.read`, `pipeline.write` y `pipeline.approve` por separado. La conversión requiere además `operations.capture`. El expediente puede pasar por revisión, aprobación y conversión sin precio. Las operaciones con precio mantienen los permisos financieros actuales. |

Las áreas se asignan mediante UUID de una identidad verificada y su membresía. Intersectan las concesiones existentes con el área. Las cuentas sin área conservan sus contratos anteriores. La migración no crea cuentas, no asigna áreas ni otorga capacidades. Los buzones compartidos no se usan para autenticación.

## Cartera y auditoría

Los catálogos maestros de clientes y proveedores existen por tenant. La asociación verificada empresa–contraparte se registra explícitamente en la cartera y no se deduce del nombre, de una operación previa ni de la empresa predeterminada. Se conserva un registro de contactos, notas y seguimiento por empresa y contraparte. La habilitación real requiere validar ese mapa y el traslado inicial de los datos de contacto existentes que correspondan a cada empresa.

El backend comprueba la empresa activa, la afiliación y las capacidades en cada RPC. El bloqueo por fila y la revisión esperada evitan sobreescrituras. La edición y su auditoría se confirman en la misma transacción. La auditoría conserva autor de la sesión, fecha, revisión y nombres de campos que realmente cambiaron. RPC y ACL impiden el acceso directo a las tablas privadas. No hay exportación de cartera habilitada.

El margen utiliza `(venta − costo) × 100 / venta` en la moneda operativa. Si falta alguno de los valores o la venta es cero, se muestra «No disponible». Las fichas de Operaciones, Monitoreo y cartera devuelven sólo el porcentaje cuando corresponda al alcance de lectura de esa ficha. No se modifica el payload público, el del chofer ni el CSV.

## Validación

La suite `supabase/tests/wls_area_shared_partners.sql` usa exclusivamente fixtures sintéticos y se revierte. Cubre edición compartida, revisión obsoleta, historial inmutable, porcentajes, denegación entre empresas, exportaciones, dos administradores, Supervisión y Monitoreo, CFDI por empresa y Comercial sin admin. Las cuentas reales quedan pendientes hasta verificar identidad, rol y empresa. Los emitentes fiscales y la producción permanecen cerrados.
