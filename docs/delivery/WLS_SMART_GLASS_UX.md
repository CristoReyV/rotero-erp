# ROTERO ERP · Auditoría y hotfix SMART Glass

La [tanda posterior de dock móvil y cobertura autenticada](WLS_SMART_GLASS_DOCK.md) amplía esta auditoría inicial.

Revisión local del 2 de diciembre de 2026. Worktree `DEV-WLS-SMARTGLASS`, rama `codex/wls-smart-glass-ux`, base `3470a6353e548d7ca25bcb868981a1bda0080bbf`. Se eligió la base local que contiene el frontend de activación y cambio de contraseña publicado en staging. El parche cubre presentación e interacción de la interfaz. La base aislada se preparó con las 73 migraciones de ese SHA, datos sintéticos y Auth y PostgREST locales.

## Correcciones

- En Finanzas 360, `bg-slate-50/70` conservaba transparencia porque la regla oscura de ROTERO coincidía sólo con `bg-slate-50`. La banda de filtros ahora usa `bg-surface` opaco y los controles usan superficies y bordes del tema. Tarjeta y tabla presentan los mismos datos, selección y acciones según el permiso existente.
- El encabezado y los popovers usan un desenfoque de 8 px y fondo de 94 % en claro y 96 % en oscuro. Los formularios, tablas, modales y avisos son opacos. El material cae a opaco cuando el navegador carece de soporte, al aumentar el contraste o al reducir la transparencia. La identidad conserva azul `#0F2B5B` y rojo `#E63946` en claro, y azul `#4B8BF5` y rojo `#FF6B7A` en oscuro.
- Se acotó el scroll horizontal al contenedor. En Operaciones a 768 px, un texto visualmente oculto de la tabla quedaba posicionado fuera de ese contenedor y sumaba 85 px de ancho al documento. Ahora el contenedor establece la referencia de posición local. En móvil el selector de empresa tiene su propia fila y la tarjeta de Operaciones abre la ficha con un botón real.
- La navegación lateral mantiene un único menú. Se añadieron foco visible, retorno al disparador al cerrar, navegación de segmentos por flechas y un modal nativo reutilizable. La paleta usa las búsquedas de ROTERO y el menú mantiene los destinos y las acciones de cuenta existentes.

## Reutilización de SMART Glass

Se leyeron las fuentes y sus imports en los commits fijados. Se conservaron los avisos de atribución y las referencias MIT de las técnicas adaptadas. [SMART SAE, b6a40de4edc963bbb3b9ef146e33b871bc5f6151](https://github.com/CristoReyV/SMART-SAE/tree/b6a40de4edc963bbb3b9ef146e33b871bc5f6151) · [SMART DENTAL, 3c9cc511279dc5e12b4693a4c9f41cb4dbae1353](https://github.com/CristoReyV/SMART-DENTAL/tree/3c9cc511279dc5e12b4693a4c9f41cb4dbae1353)

| Capacidad | Archivo de origen en el SHA citado | Destino en ROTERO | Uso |
| --- | --- | --- | --- |
| Material, tokens y accesibilidad | SAE `src/styles/smart-glass.css` y `src/index.css`. DENTAL `docs/design/SMART-GLASS-V1.md` y `src/styles/smart-glass.css` | `src/index.css` y `src/styles/smart-glass.css` | Adaptados a los colores y superficies existentes. |
| Segmentos de vista | SAE `src/components/ui/index.ts` y `SmartSegmentedControl.tsx`. DENTAL `src/components/common/SmartSegmentedControl.tsx` | `src/components/ui/SmartSegmentedControl.tsx`, Finanzas y Operaciones | Adaptados al estado y los permisos de cada módulo. |
| Menú de acciones | SAE `src/components/ui/ActionMenu.tsx`. DENTAL `src/components/common/ActionMenu.tsx` | `src/components/ui/ActionMenu.tsx` y `src/layout/Topbar.tsx` | Adaptación de foco, Escape y cierre por clic exterior. |
| Modal | SAE `src/components/ui/Modal.tsx`. DENTAL `src/components/common/ModalShell.tsx` | `src/components/ui/Modal.tsx`, Ayuda y alta desde Finanzas | Adaptación a `dialog` nativo. Conserva los formularios y callbacks de ROTERO. |
| Shell y barra superior | SAE `src/layout/AppLayout.tsx`, `Sidebar.tsx` y `Topbar.tsx`. DENTAL `src/components/layout/Topbar.tsx` | `src/layout/AppLayout.tsx`, `Sidebar.tsx`, `SidebarItem.tsx` y `Topbar.tsx` | Adaptados a las rutas, roles y ámbito de empresa de ROTERO. |
| Dock | SAE `src/layout/FloatingDock.tsx`. DENTAL `src/components/layout/FloatingDock.tsx` | `src/layout/Sidebar.tsx` | Cubierto por la navegación adaptable existente. Se conserva un único menú en pantalla. |
| Búsqueda y comandos | SAE `src/components/CommandPalette.tsx` | `src/components/productivity/GlobalCommandPalette.tsx` | Adaptación de presentación y foco. Se mantienen el servicio, los resultados y las rutas de ROTERO. |

## Contraste medido en Chromium

Se muestrearon colores computados en los cuatro anchos y se compuso el alfa de la banda original sobre su fondo. La tabla usa la proporción de luminancia WCAG para cada par. [Contraste mínimo para texto](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html) · [Contraste de componentes e indicadores](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html)

| Par medido | Claro antes → después | Oscuro antes → después |
| --- | ---: | ---: |
| Texto auxiliar sobre su tarjeta | 2,63:1 → **6,06:1** | 3,32:1 → **7,82:1** |
| Borde del campo frente a la banda de filtros | 1,19:1 → **4,55:1** | 5,89:1 → **4,79:1** |
| Fondo compuesto de la banda de filtros | `#FAFBFD` → `#F8FAFC` | `#B6B9C0` → `#0F1729` |

En la versión corregida, el título del aviso de frontera fiscal mide 8,99:1 en claro y 8,39:1 en oscuro. El contorno de foco observado por teclado en el segmento oscuro es sólido de 2 px y 5,37:1 frente a su superficie. La medición cubre estos pares concretos.

## Hallazgos y cobertura en navegador

Chromium de escritorio con anchos emulados de 320, 390, 768 y 1280 px en claro y oscuro. Se bajó la altura disponible a 450 px para comprobar la paleta en espacio reducido. La emulación cubre dimensiones y preferencias visuales. La interacción con teclado virtual y dispositivos físicos queda sin verificar.

| Módulo | Hallazgo y comprobación |
| --- | --- |
| Tablero | Las fechas excedían el área a 320 px. Controles apilados y fechas accesibles en ambos temas. |
| Operaciones | Botón de ficha en tarjeta y tabla. Scroll local a 768 px. Búsqueda y CSV de A sin el folio sintético de B. |
| Histórico | Dos folios sintéticos, uno por empresa. Búsqueda, ficha con estado «No acreditado» y CSV de A. La ficha y el CSV de A excluyen B. |
| Ficha 360 | Cabecera adaptable y secciones con scroll local. Apertura, Escape y devolución del foco en tarjeta y tabla. |
| Finanzas 360 | Banda y campos opacos. Con rol finance, mismo importe, pago y saldo en tarjeta y tabla. CSV filtrado y cambio A → B. Con cobranza limitada, el saldo coincide y la interfaz conserva las acciones autorizadas. |
| Reportes | Tarjetas y filtros opacos. Cuatro áreas de métricas y Tanda 1 con datos sintéticos, periodo aplicado y tablas con scroll local. La gráfica enseña la serie de ingresos disponible con importes accesibles por teclado. Se retiraron tres botones de muestra que carecían de acción. |
| Facturación | Vista y avisos en ambos temas. Se mantuvieron las acciones fiscales existentes. |
| Documentos | Vista y tablas revisadas en ambos temas. |
| Inventarios | Encabezados, filtros y tablas revisados en los cuatro anchos. |
| Aduanas | Encabezados, filtros y tablas revisados en los cuatro anchos. |
| Comercial | Vista, tarjetas y filtros revisados en ambos temas. |
| Reclamaciones | Vista, tarjetas y filtros revisados en ambos temas. |
| Configuración | El contrato empresarial devuelve `company_adoption_pending`. La vista lo explica y conserva la navegación. Un error transitorio inyectado en el navegador se recupera mediante reintento hasta el estado autorizado. La edición de parámetros sigue pendiente de habilitación en ese contrato. |
| Shell y cuenta | Menú, ayuda, notificaciones y búsqueda a ancho reducido. Escape y foco en el disparador. Cambio de contraseña desde sesión activa y nuevo inicio con la contraseña en Auth local. Ruta de activación accesible sin enlace y estado de acceso denegado comprobado con otra identidad sintética. |

## Verificación técnica

- 34 comprobaciones de navegador aprobadas. Durante la navegación se observó HTTP 500 con SQLSTATE `57014` en el Tablero local. Una comprobación focalizada posterior obtuvo HTTP 200 y mostró el resumen poblado. La serie positiva de la gráfica se verificó con seis valores sintéticos inyectados sólo para esa prueba de presentación.
- Las 63 pruebas focalizadas cubren Auth, contraseña, notificaciones, contratos de rutas, Finanzas y CSV.
- Lint y typecheck con `npm run lint`. Compilación con `npm run build -- --mode staging`.
- Todo el parche pasó `git diff --check`, incluidos archivos nuevos mediante un índice de Git temporal.
- Alcance visual en Facturación, Documentos, Inventarios, Aduanas, Comercial y Reclamaciones. La prueba de activación cubrió su ruta y el estado sin enlace. Los actos fiscales y la edición de Configuración quedan fuera de la validación de este parche.
- Evidencias locales sanitizadas en la carpeta de entrega adjunta. Incluye medidas originales y finales, capturas con datos sintéticos y el diff completo.

**LISTO CON BLOQUEOS.** El parche visual pasa la QA local. El contrato de Configuración mantiene cerrada la edición para el tenant empresarial probado y la cobertura móvil corresponde a emulación.
