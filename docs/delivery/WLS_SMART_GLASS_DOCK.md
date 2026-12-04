# SMART Glass · Dock móvil y cobertura autenticada

2 de diciembre de 2026. Worktree `DEV-WLS-SMARTGLASS`, rama `codex/wls-smart-glass-ux`, base `3470a6353e548d7ca25bcb868981a1bda0080bbf`. Esta tanda amplía el cambio local descrito en [Auditoría inicial](WLS_SMART_GLASS_UX.md).

## Adaptación de SMART SAE

| Fuente en SMART SAE | Destino en ROTERO | Adaptación |
| --- | --- | --- |
| `src/layout/FloatingDock.tsx` | `src/layout/FloatingDock.tsx` | Cápsula centrada, botón de búsqueda y menú «Más». Usa los destinos e iconos de ROTERO y su filtro de rol y capacidades compartido con el lateral. Conserva las atribuciones a SAE y DENTAL. |
| `src/layout/AppLayout.tsx` | `src/layout/AppLayout.tsx` y `src/layout/Sidebar.tsx` | Dock debajo de 1024 px, lateral a partir de 1024 px. Una sola instancia de la búsqueda. Ayuda y navegación conservan el disparador de foco. |
| `src/styles/smart-glass.css` | `src/styles/smart-glass.css` | Cristal de 8 px para el dock y los popovers, alternativa opaca, reducción de movimiento y espacio medido con `ResizeObserver`, incluida el área segura. |
| `src/components/ui/Button.tsx`, `Card.tsx`, `Alert.tsx` y `Table.tsx` | `src/components/ui/Button.tsx` y `Surface.tsx` | Botones, tarjetas, avisos y región de tabla adaptados a los tokens ROTERO. Los formularios y datos usan fondos opacos. |
| `src/components/ui/SmartSegmentedControl.tsx`, `ActionMenu.tsx` y `Modal.tsx` | `src/components/ui/` | Reutilización de la adaptación local para segmentos, cuenta y diálogos. Facturación usa los mismos segmentos que Finanzas. |

Fuentes leídas en el [SHA de SMART SAE b6a40de4edc963bbb3b9ef146e33b871bc5f6151](https://github.com/CristoReyV/SMART-SAE/tree/b6a40de4edc963bbb3b9ef146e33b871bc5f6151).

«Más» abre todos los enlaces disponibles para el rol. Mientras está abierto, los accesos cortos quedan fuera del orden de foco. Escape devuelve el foco y el clic exterior cierra el panel. La cápsula se retira al editar con puntero táctil o cuando el viewport visual indica espacio reducido por el teclado. La vista mantiene el final desplazable por encima del dock y los paneles de detalle conservan su espacio. A 320 y 390 px, los accesos cortos «Operar» y «Archivos» conservan el nombre accesible completo.

## Matriz visual

Anchos emulados en Chromium: **320, 390, 768 y 1280 px**, claro y oscuro. Cada fila indica el perfil efectivo usado. Las capturas del ERP y los archivos CSV se generaron con datos sintéticos de la pila local aislada.

| Módulo | Perfil | Cambio aplicado o componente compartido comprobado | Anchos y temas | Resultado |
| --- | --- | --- | --- | --- |
| Tablero | Admin A | `PageHeader`, `Card` y fechas adaptables con resumen poblado. | Todos, claro y oscuro | Aprobado |
| Operaciones | Operador A y admin A. Finanzas en exportación autorizada. | `PageHeader`, `Button`, `TableRegion`, tarjeta móvil, formulario y última acción del scroll. | Todos, claro y oscuro | Aprobado |
| Histórico | Admin A y finance en A | `TableRegion`, encabezado, búsqueda, ficha y CSV de A. | Todos, claro y oscuro | Aprobado |
| Ficha 360 | Admin A | Superficie opaca, secciones desplazables y foco al abrir y cerrar. El dock queda oculto en la ficha. | Todos, claro y oscuro | Aprobado |
| Finanzas | Finance A/B y finance de cobranza limitada A | `Card`, `Button`, `TableRegion`, saldo idéntico en tarjeta y tabla, CSV, ámbito A/B y vistas guardadas. | Todos, claro y oscuro | Aprobado |
| Facturación | Finance con lectura completa y admin con lectura limitada | `PageHeader`, segmentos, filtro de folio y avisos opacos. Se comprobó la denegación sin concesión financiera. | Todos, claro y oscuro | Aprobado en lectura |
| Documentos | Operador A | Buscador de archivos y selector de expediente con la concesión documental. `Card`, `Button` y `Feedback`. | Todos, claro y oscuro | Aprobado |
| Reportes | Finance A | Cuatro áreas, Tanda 1, gráficas y `TableRegion`. El periodo aplicado conserva los datos del alcance. | Todos, claro y oscuro | Aprobado |
| Inventarios | Operador A | `CompanyWorkflowsPage` con lista, búsqueda, estado y formulario de lote. | Todos, claro y oscuro | Aprobado |
| Aduanas | Operador A | `CompanyWorkflowsPage` con formulario de pedimento y controles ajustados al ancho. | Todos, claro y oscuro | Aprobado |
| Comercial | Admin A | `CompanyWorkflowsPage` con lista y apertura del formulario de cotización. | Todos, claro y oscuro | Aprobado |
| Reclamaciones | Admin A | `CompanyWorkflowsPage` con lista y apertura del formulario de reclamación. | Todos, claro y oscuro | Aprobado |
| Configuración | Admin A | `PageHeader`, aviso de alcance y reintento accesible. | Todos, claro y oscuro | Aviso aprobado. Edición bloqueada por `company_adoption_pending`. |

La QA abarcó presentación, navegación y acceso. El teclado se comprobó con puntero táctil emulado y altura reducida a 420 px. La comprobación en dispositivos físicos queda pendiente. En Finanzas se volvieron a comprobar los saldos y permisos del mismo lote. Las operaciones fiscales y las escrituras de negocio quedan fuera de esta auditoría visual.

La reserva inferior dejó **16 px libres** entre la última acción de Operaciones y el dock en 320, 390 y 768 px en ambos temas. Al cerrar la paleta tras simular el teclado táctil, el foco volvió a Buscar. El paquete de evidencia incluye la matriz completa, un archivo de resultados y capturas por módulo.

**LISTO CON BLOQUEOS.** Pasaron las 39 comprobaciones de navegador, las 63 pruebas focalizadas, lint/typecheck, el build local con modo staging y la revisión del diff. El primer intento de Facturación consultó el segmento antes de completar la navegación. El reintento focalizado usó la misma compilación, esperó la URL de Borradores y confirmó el segmento seleccionado y el filtro en los ocho escenarios. Configuración conserva el bloqueo de edición indicado en la matriz.
