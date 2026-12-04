# Alta de cuentas y contraseña · Staging WLS

El parche agrega la pantalla pública `/activar-cuenta` y la opción
**Cambiar mi contraseña** en el menú de una cuenta ya autenticada. No añade
permisos ni cambia el esquema, RLS, las plantillas de correo o las opciones de Auth.

## Alta administrativa

1. Usar exclusivamente Supabase staging `mxpmgihuheagrcowwbia` y el origen
   `https://rotero-erp-staging.netlify.app`. Verificar destinatario y correo
   corporativo. Buscar si el correo ya existe. No duplicar cuentas ni restablecer
   la contraseña de una cuenta activa sin su procedimiento de recuperación.
2. Después de publicar y probar la pantalla, generar una invitación de tipo
   `invite` desde un canal administrativo autenticado (API de servidor de
   Supabase Auth, `auth.admin.generateLink`). No enviar correos desde esta
   operación. No crear una contraseña compartida. No usar SQL directo para
   escribir en `auth.users`.
3. El enlace que se entrega por custodia segura se construye con el valor
   `data.properties.hashed_token` codificado como componente de URL:
   `https://rotero-erp-staging.netlify.app/activar-cuenta#token_hash=...`.
   El fragmento evita enviar el token al solicitar el HTML. La pantalla lo quita
   de la barra y sólo lo verifica al enviar el formulario de contraseña.
   Tratar el enlace como credencial temporal. Nunca copiarlo a tickets, commits,
   logs o chats. El cliente aislado de activación no comparte la sesión del ERP
   ni almacena la sesión de invitación en el navegador.
4. Crear las identidades con **cero membresías y concesiones empresariales**.
   En la entrega, comprobar que la persona completó la configuración e inició
   sesión con su contraseña. Sólo entonces asignar las membresías y concesiones
   aprobadas en el tenant y la empresa correspondientes. La pantalla no aprueba
   altas y no concede permisos.

## Comprobaciones antes de entregar

- En una identidad sintética nueva, comprobar que el enlace activa la cuenta,
  permite definir la contraseña, manda a iniciar sesión y no se puede reutilizar.
  Probar enlace ausente, inválido o vencido y un fallo al guardar la contraseña.
- Verificar que una invitación no abre los módulos de ERP. Tras activar, entrar
  con la contraseña nueva. Confirmar la separación respecto de otra sesión
  previamente abierta y que la ruta de cambio normal exige autenticación.
- Probar cambio normal, confirmación incorrecta, política de contraseña y el
  código de reautenticación si lo exige Auth. Cerrar las sesiones de QA y retirar
  sólo la identidad o las concesiones temporales creadas para esa prueba.
- En el checkout completo, ejecutar `npm run lint` y
  `npm run build -- --mode staging`.

## Validación del 2 de diciembre de 2026

Pasaron lint, build de staging y las pruebas del formulario. En Chrome aislado,
el build local usó Auth real de staging. Una cuenta sintética fijó su contraseña,
cerró la sesión de activación e inició sesión con la nueva contraseña. Auth
rechazó reutilizar el enlace y el ERP denegó Operaciones al no existir una
membresía. La activación conservó la otra sesión sintética del mismo navegador.

Se verificaron también el enlace ausente o inválido, la confirmación incorrecta
y el reintento tras un fallo de guardado simulado. Quedan pendientes publicar
la ruta y probar el cambio de contraseña autenticado con código de confirmación.
