# [BE] Águila Envíos · Configuración de Supabase

Pasos que se hacen una sola vez en el panel de Supabase y con la CLI. Nada de esto se puede hacer desde el frontend.

## 1. Base de datos (SQL Editor, en este orden)

1. `aguila_envios_supabase_v2.sql`: esquema principal (ya ejecutado en el proyecto).
2. `migrations/002_rastreo_cliente.sql`: función `rastrear_guia` (rastreo del cliente por guía y fecha).
3. `migrations/003_reordenar_paradas.sql`: función `reordenar_paradas` (logística ordena las paradas).
4. `migrations/004_cuentas_inactivas.sql`: opcional y recomendada. Impide que una cuenta desactivada siga usando las funciones de viaje.
5. `migrations/005_auditoria_y_limites.sql`: bitácora de cambios administrativos (solo superadmin la lee) y límite de altas por hora.
6. `migrations/006_codigo_rastreo.sql`: **necesaria para vincular guías desde "Mis envíos"**. Agrega el código aleatorio de 12 caracteres y las funciones `rastrear_guia_codigo` y `vincular_guia_codigo`. Sin ella, la tabla del esquema compartido no tiene la columna que usa esta función.
7. `migrations/007_endurecer_rastreo.sql`: **obligatoria**. `rastrear_guia` deja de vincular la guía y ya no devuelve destinatario, dirección ni chófer si la guía no es del cliente; revoca `vincular_guia` y agrega un trigger que impide que un cliente modifique guías por PostgREST.
8. `migrations/008_reparar_perfiles.sql`: crea el perfil de las cuentas de `auth.users` que quedaron sin fila en `perfiles`.
9. `migrations/009_blindar_privilegios.sql`: **obligatoria**. Triggers que impiden que un cliente se cambie el `rol` en `perfiles`, que un chófer reporte la ubicación de otro, que se reasignen viajes ajenos y que un cliente registre pagos, aunque una política RLS sea demasiado amplia.
10. `migrations/010_realtime_y_politicas.sql`: **obligatoria para GPS y tiempo real**. Publica `guias`, `viajes` y `ubicaciones` en `supabase_realtime`, activa `replica identity full`, agrega políticas de lectura estrechas para cliente/chófer y pone las vistas `resumen_cliente` y `paradas_chofer` en `security_invoker = true`.
11. `migrations/011_perfil_automatico.sql`: **obligatoria**. Recrea `handle_new_user` (alta automática de perfil) y crea `reparar_mi_perfil()`, que la app llama si una cuenta quedó sin perfil.
12. `migrations/012_correcciones_y_solicitudes.sql`: **obligatoria**. Numeración robusta de guías (secuencia + trigger `BEFORE INSERT`), índice único de `ubicaciones(chofer_id)` y tabla `solicitudes_ubicacion` (el cliente pide al chófer que comparta su GPS). Corrige el error 400 al crear la segunda guía.
13. `migrations/013_cierre_proyecto.sql`: **[BE · BASE DE DATOS] versión 1.1, obligatoria para las funciones nuevas**. Ubicación opcional del recinto (`recintos.lat/lng`), historial de posiciones del chófer con retención de 30 días, función `distancia_km`, RPC `eta_mi_guia` (hora estimada de llegada para el cliente) e `indicadores_gestion` (pantalla Indicadores de gestión).
14. `migrations/014_ubicaciones_cliente.sql`: **[BE · BASE DE DATOS] versión 1.1**. Tabla `ubicaciones_cliente` (una fila por cliente) para que el cliente comparta su propia ubicación con el chófer. Incluye RLS, Realtime y la función `puede_ver_ubicacion_cliente`.
15. `migrations/015_corregir_rol_enum.sql`: **[BE · BASE DE DATOS] obligatoria si aparece `22P02: invalid input value for enum rol_usuario: ""`**. En el proyecto real `mi_rol()` devuelve el enum `rol_usuario`; varias funciones hacían `coalesce(mi_rol(), '')` y eso intentaba convertir `''` al enum. Como el error ocurría al inicializar la variable (antes de comprobar service_role/SQL Editor), rompía a la vez la creación de guías, la edición de usuarios y el alta de cuentas desde la Edge Function. La migración fuerza `mi_rol()::text`, recrea todos los triggers afectados y deja `handle_new_user` tolerante a los metadatos.
16. `datos_iniciales.sql`: recintos reales y primer superadmin (edita los textos en mayúsculas antes de ejecutar).

Atajo: `npm run sql:todo` regenera `supabase/APLICAR_TODO.sql` con las migraciones 002–015 dentro de una sola transacción. Es la opción recomendada para el SQL Editor: si algo falla, no se aplica nada. Las migraciones numeradas siguen siendo la fuente de verdad.

Después de aplicar todo, ejecuta `diagnostico_rls.sql` (solo lectura) en el SQL Editor. La sección 8 debe mostrar `existe = true` en todas las filas y las secciones 12 y 16 deben mostrar `true` en todas las columnas.

**Pruebas locales antes de producción (opcional).** `scripts/probar-sql.sh` crea una base temporal en un PostgreSQL 16 local que simula Supabase, aplica `APLICAR_TODO.sql` dos veces (debe ser idempotente) y ejecuta `supabase/pruebas/10_pruebas_013.sql`: cada comprobación imprime `OK …`. No toca el proyecto de Supabase.

**[BE · BASE DE DATOS] Después de la 013:**

- **Ubicación del recinto:** el superadmin la marca en *Recintos* (clic en el mapa). Sin ella, el agente «Sugerir orden» funciona igual, pero elige también la primera parada.
- **Purga del historial de posiciones:** si el proyecto tiene la extensión `pg_cron` (Database > Extensions), la migración programa la purga diaria (`ae_purgar_historial_ubicaciones`, 04:15 UTC, 30 días). Si no la tiene, actívala y vuelve a ejecutar la 013, o ejecuta a mano como superadmin: `select public.purgar_historial_ubicaciones(30);`.
- El historial **no** se publica en Realtime: no consume mensajes del plan gratuito.

Después de aplicar todo, ejecuta `diagnostico_rls.sql` (solo lectura) en el SQL Editor. También revisa que existan las vistas, columnas y funciones RPC que invoca la aplicación. El esquema que compartiste solo lista las tablas; por sí solo no define esas dependencias.

El archivo principal `aguila_envios_supabase_v2.sql`, mencionado abajo, no está incluido en esta carpeta. Si aún no ejecutaste ese esquema en el proyecto, recupéralo antes de aplicar las migraciones: estas dependen de funciones, vistas, triggers y políticas RLS que se crean allí.

Luego revisa:

- **RLS activo** en las 7 tablas del dominio y en `auditoria`.
- **Políticas de `guias`**: el `SELECT` del cliente debe filtrar por `cliente_id = auth.uid()`; el `UPDATE`/`DELETE` de cliente no debe existir.
- **RPC de rastreo/vínculo**: solo `authenticated` debe tener `EXECUTE`; nunca `anon` ni `PUBLIC`.
- **Trigger `proteger_guia_cliente`** habilitado y `guias_sin_codigo = 0`.
- **Triggers de la migración 009** (`proteger_perfil_privilegios`, `proteger_ubicacion_chofer`, `proteger_viaje_chofer`, `proteger_pago`) habilitados.
- **Realtime**: `guias`, `viajes` y `ubicaciones` en `supabase_realtime`, con `relreplident = 'f'` (full).
- **Vistas**: `resumen_cliente` y `paradas_chofer` con `security_invoker=true`.
- **Trigger `on_auth_user_created`** en `auth.users` y RPC `reparar_mi_perfil()` existentes.

El script también lista perfiles huérfanos, funciones `SECURITY DEFINER` sin `search_path`, políticas potencialmente abiertas y permisos de `anon`.

## 1.b [BE · BASE DE DATOS] Proyecto de ensayo (base nueva, sin tocar el proyecto en uso)

Para probar o mostrar el sistema en un proyecto de Supabase aparte, usa `supabase/instalacion_nueva/` (instrucciones en su `LEEME.md`):

- `01_INSTALACION_COMPLETA.sql` instala todo (esquema base reconstruido + 002–015) y **se detiene si la base ya tiene tablas**.
- `02_datos_ensayo.sql` carga datos de prueba y **se detiene si hay datos que no son de ensayo**.
- La app se arranca contra el ensayo con `npm run dev:ensayo` y `.env.ensayo.local`.

**No ejecutes `01_INSTALACION_COMPLETA.sql` en el proyecto en uso:** para ese proyecto existe `APLICAR_TODO.sql`. Aunque lo ejecutes por error, la protección no aplica nada.

## 1.c [BE · SERVIDOR (Edge Function)] «No hubo respuesta / No se pudo conectar con la función crear-usuario»

Ejecuta en la carpeta del sistema (no crea nada; hace una consulta y un POST sin sesión):

```powershell
npm run diagnosticar:funcion              # proyecto de .env.local
npm run diagnosticar:funcion -- --ensayo  # proyecto de .env.ensayo.local
npm run diagnosticar:funcion -- --origen https://la-direccion-exacta-de-tu-navegador
```

Indica la causa y el comando para corregirla:

| Diagnóstico | Corrección |
|---|---|
| No está desplegada en ese proyecto | `.\scripts\desplegar-funcion.ps1 -Proyecto <ref>` |
| «Verify JWT» activado | Redesplegar con el script (usa `--no-verify-jwt`) o desactivarlo en Edge Functions > crear-usuario > Details |
| Origen no autorizado | `.\scripts\desplegar-funcion.ps1 -Proyecto <ref> -Origenes "<origen>,https://aguila-envios-v1.onrender.com,http://localhost:5173"` |
| Falta la clave secreta | `supabase secrets set AE_SECRET_KEY=sb_secret_... --project-ref <ref>` |
| No arranca (5xx) | Edge Functions > crear-usuario > Logs |

## 2. Autenticación

### Contraseña mínima
Authentication > Sign In / Providers > Email > **Minimum password length = 10**.

La app también exige letras y números y bloquea contraseñas comunes (ver `src/lib/clave.ts`).
La configuración del panel es la última barrera: debe coincidir con la del código.

### Direcciones permitidas
Authentication > URL Configuration. Para producción en Render:

- **Site URL**: `https://aguila-envios-v1.onrender.com`
- **Redirect URLs**:
  - `https://aguila-envios-v1.onrender.com/**`
  - `http://localhost:5173/**` (solo desarrollo)

La app envía `emailRedirectTo` a `https://aguila-envios-v1.onrender.com/login?confirmado=1` y `redirectTo` a `https://aguila-envios-v1.onrender.com/restablecer-contrasena`, pero Supabase solo respeta esas direcciones si el dominio está en **Redirect URLs**. Si falta, usa el **Site URL** y el enlace termina en otra pantalla o en `localhost`.

En producción la app usa `https://aguila-envios-v1.onrender.com` para los enlaces de Auth; en desarrollo se usa `VITE_APP_URL` o el dominio actual.

Sin esta configuración, los enlaces de confirmación y de recuperación de contraseña vuelven a una dirección equivocada.

### Google
1. Google Cloud Console > APIs y servicios > Credenciales > Crear ID de cliente de OAuth (aplicación web).
2. URI de redireccionamiento autorizado: `https://ifbexbcoujmdfgvryzfm.supabase.co/auth/v1/callback`.
3. Supabase > Authentication > Sign In / Providers > Google: activar y pegar **Client ID** y **Client Secret**.

Mientras Google esté desactivado, el botón "Continuar con Google" muestra un error.

### Correo de recuperación en español
Authentication > Emails > **Reset Password**.

Asunto:

```
Restablece tu contraseña de Águila Envíos
```

Cuerpo:

```html
<h2>Restablece tu contraseña</h2>
<p>Recibimos una solicitud para cambiar la contraseña de tu cuenta de Águila Envíos.</p>
<p><a href="{{ .ConfirmationURL }}">Crear una contraseña nueva</a></p>
<p>Si no fuiste tú, ignora este mensaje: tu contraseña no cambiará.</p>
<p>Águila Envíos · Tu envío, siempre a la vista.</p>
```

El enlace debe abrirse en el mismo navegador donde se pidió la recuperación.

Correo de confirmación de cuenta (Authentication > Emails > **Confirm signup**), asunto `Confirma tu cuenta de Águila Envíos`:

```html
<h2>Confirma tu correo</h2>
<p>Gracias por registrarte en Águila Envíos. Confirma tu correo para empezar a seguir tus envíos.</p>
<p><a href="{{ .ConfirmationURL }}">Confirmar mi correo</a></p>
```

El enlace del correo de confirmación vuelve a `https://aguila-envios-v1.onrender.com/login?confirmado=1`. La app detecta `confirmado=1` y muestra “¡Correo confirmado!”.

### SMTP propio (necesario para el registro público)

Con `mailer_autoconfirm = false`, cada alta envía un correo. El servidor **integrado** de Supabase tiene dos límites:

- **2 correos por hora** para todo el proyecto.
- **Solo envía a direcciones del equipo del proyecto** (las que aparecen en Organization > Team).

Por eso, después de unas pocas cuentas, “Crear cuenta” falla con `over_email_send_rate_limit` o “Email address not authorized”. **No es un fallo de la app**: es el límite del correo integrado. La solución definitiva es un SMTP propio.

1. Crea una cuenta en un proveedor transaccional (Resend, Brevo, SendGrid, Amazon SES) o usa Gmail con contraseña de aplicación.
2. Authentication > Emails > **SMTP Settings** > *Enable custom SMTP*:
   - **Resend**: host `smtp.resend.com`, puerto `465` (SSL) o `587` (STARTTLS), usuario `resend`, contraseña = API key, remitente = dominio verificado en Resend.
   - **Brevo**: host `smtp-relay.brevo.com`, puerto `587`, usuario = el correo de la cuenta, contraseña = clave SMTP de Brevo.
   - **Gmail**: host `smtp.gmail.com`, puerto `465`, usuario = la cuenta completa, contraseña = “contraseña de aplicación” (requiere verificación en dos pasos).
3. **Sender email** debe pertenecer al dominio verificado en el proveedor (por ejemplo `no-reply@tudominio.com`).
4. Usa **Send test email** y confirma que llega.
5. Ajusta Authentication > **Rate Limits** > *Email sent* según tu proveedor.

Alternativa rápida solo para pruebas: Authentication > Sign In / Providers > Email > desactivar **Confirm email** (`mailer_autoconfirm = true`). El registro funciona sin enviar correos, pero cualquiera puede crear cuentas sin verificar su dirección. No se recomienda en producción.

## 3. Edge Function `crear-usuario`

Necesaria para "Agregar usuario" (admin y superadmin). La clave secreta vive solo en el servidor.

```powershell
.\scripts\desplegar-funcion.ps1
# o con otro dominio:
.\scripts\desplegar-funcion.ps1 -Origenes "https://TU-DOMINIO.com,http://localhost:5173"
```

El script usa `supabase` si está instalado o `npx supabase` si no, pasa `--project-ref ifbexbcoujmdfgvryzfm` y configura `AE_ALLOWED_ORIGINS` con Render + localhost por defecto.

O manualmente:

```bash
npm install -g supabase            # o: npx supabase <comando>
supabase login
cd aguila_envios
supabase secrets set AE_ALLOWED_ORIGINS="https://aguila-envios-v1.onrender.com,http://localhost:5173" --project-ref ifbexbcoujmdfgvryzfm
supabase functions deploy crear-usuario --project-ref ifbexbcoujmdfgvryzfm --no-verify-jwt
```

`supabase/config.toml` ya define `verify_jwt = false`: la pasarela de Supabase no acepta las claves nuevas (`sb_publishable_...`) como JWT, así que la función valida por su cuenta la sesión de quien llama y comprueba que sea admin o superadmin activo. Si despliegas desde la CLI, no necesitas añadir `--no-verify-jwt`, pero hacerlo es inofensivo.

La función crea la cuenta con `full_name`, `apellidos` y `telefono` en los metadatos y luego hace **upsert** del perfil con rol, recinto y `activo = true`. El upsert verifica que la fila se escribió: si el perfil no se pudo crear, borra la cuenta de Auth para no dejar usuarios huérfanos.

`AE_ALLOWED_ORIGINS` es recomendable en producción: la función también acepta siempre `https://aguila-envios-v1.onrender.com` y localhost, pero si usas otro dominio debes agregarlo. La función limita a 10 altas por hora por cuenta y registra cada alta en `auditoria` cuando la migración 005 está aplicada.

La plataforma entrega la clave secreta a la función de forma automática. Si al crear un usuario aparece "La función no tiene configurada la clave del servidor", guárdala como secreto propio (Settings > API Keys > Secret key):

```bash
supabase secrets set AE_SECRET_KEY=sb_secret_XXXXXXXX --project-ref ifbexbcoujmdfgvryzfm
```

Nunca pongas esa clave en `.env.local` ni en el frontend.

## 4. Tiempo real

La migración `010_realtime_y_politicas.sql` garantiza que `guias`, `viajes` y `ubicaciones` estén en la publicación `supabase_realtime` y que tengan `replica identity full`. Se puede comprobar en Database > Publications o con la sección 9 de `diagnostico_rls.sql`.

Realtime aplica RLS: el cliente solo recibe cambios de sus propias filas y de la ubicación del chófer mientras su guía está en ruta. Si el GPS no se actualiza en el mapa, revisa en este orden:

1. Que el chófer tenga la pantalla de ruta abierta y el permiso de ubicación concedido.
2. Que el upsert a `ubicaciones` no devuelva error (política `ae_ubicaciones_chofer_escritura`).
3. Que `ubicaciones` tenga una restricción única o primaria en `chofer_id` (el upsert usa `onConflict: 'chofer_id'`).
4. Que la guía y el viaje estén en estado `en_ruta` (`puede_ver_ubicacion`).

## 5. Variables de la app (hosting)

En Vercel, Netlify o Cloudflare Pages:

| Variable | Valor |
| --- | --- |
| `VITE_SUPABASE_URL` | `https://ifbexbcoujmdfgvryzfm.supabase.co` |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | la clave `sb_publishable_...` |
| `VITE_APP_URL` | `http://localhost:5173` para desarrollo |
| `VITE_MODO_PRUEBA` | `false` en producción (solo se activa en `npm run dev`) |
| `VITE_TILES_URL` | opcional: proveedor de mosaicos propio (MapTiler, Stadia…) |
| `VITE_TILES_ATTRIBUTION` | atribución que exige ese proveedor |

Comando de compilación: `npm run build`. Carpeta de salida: `dist`.

### Cabeceras de seguridad

- En Vercel se aplican con `vercel.json`.
- En Netlify o Cloudflare Pages se aplican con `public/_headers` (Vite lo copia a `dist`).
- Si cambias `VITE_TILES_URL`, agrega su dominio en `img-src` y `connect-src` de la CSP o los mosaicos no cargarán.

## 6. Nuevas características (versión 1.1)

### 6.1 Cliente pide ubicación al chófer (migración 012)
En `/cliente/rastreo`, cuando la guía está en ruta, el cliente ve un botón **"Pedir ubicación al chófer"**. El chófer recibe un aviso en su pantalla `/chofer/ruta` con el número de guía, destinatario y mensaje opcional. El chófer debe tocar "Compartir ubicación" para responder; ningún navegador permite activar el GPS de otro dispositivo de forma remota.

### 6.2 Cliente comparte su propia ubicación (migración 014)
En `/cliente/rastreo`, el cliente puede tocar **"Compartir mi ubicación"** para enviar su posición al chófer. El chófer ve el marcador del cliente en su mapa de ruta (`/chofer/ruta`), lo que facilita coordinar la entrega en puntos de encuentro.

### 6.3 Selector de tipo de mapa
En `/cliente/rastreo` y `/chofer/ruta` hay un selector de tipo de mapa con tres opciones:
- **Estándar**: OpenStreetMap (predeterminado)
- **Satélite**: Imágenes de Esri World Imagery
- **Claro**: CartoDB Positron (estilo claro)

El proveedor de mosaicos base se configura con `VITE_TILES_URL` y `VITE_TILES_ATTRIBUTION`.

### 6.4 Corrección del error 400 al crear guías (migración 012)
El error `POST /rest/v1/guias?select=* → 400` se corregía porque la columna `numero` no tenía un default ni trigger que la generara. La migración 012:
- Crea la secuencia `guias_numero_seq` y la resincroniza con los datos existentes.
- Agrega un trigger `BEFORE INSERT` que asigna `numero` automáticamente.
- Elimina el `default` de `numero` para evitar consumir la secuencia dos veces.
- Garantiza defaults y `NOT NULL` en `fecha_recepcion` y `codigo_rastreo`.
- Crea el índice único `ubicaciones_chofer_id_key` que necesita el upsert del GPS.

### 6.4.1 Error `22P02: invalid input value for enum rol_usuario: ""` (migración 015)
Si al crear una guía, editar un usuario o crear una cuenta aparece:

```text
22P02 invalid input value for enum rol_usuario: ""
QUERY: coalesce(public.mi_rol(), '')
CONTEXT: PL/pgSQL function proteger_perfil_privilegios() line 3
```

no es un dato del formulario: es el **tipo de retorno de `mi_rol()`**. En el proyecto real `mi_rol()` devuelve el enum `rol_usuario`; entonces `coalesce(mi_rol(), '')` resuelve el tipo por el enum e intenta convertir `''` a `rol_usuario` cuando no hay sesión. El fallo ocurre al inicializar la variable, antes de que la función compruebe si viene de `service_role` o del SQL Editor; por eso también devuelve `500 Database error creating new user` la Edge Function.

Ejecuta **solo** `supabase/migrations/015_corregir_rol_enum.sql` en el SQL Editor (o `APLICAR_TODO.sql` completo). Al terminar, la verificación del final debe mostrar `patron_peligroso = false` en todas las funciones, `tgenabled = 'O'` en los triggers y el tipo real de `mi_rol()`. No hace falta redeployar la Edge Function: el fallo estaba en los triggers de la base.

### 6.5 Alta de personal por admin/superadmin
La Edge Function `crear-usuario` valida:
- CORS: el origen debe estar en `AE_ALLOWED_ORIGINS` (o ser localhost en desarrollo).
- Clave secreta: `AE_SECRET_KEY` debe ser una clave `sb_secret_...`, no una clave pública.
- MFA: si el admin tiene un factor verificado, la sesión debe ser `aal2` (código TOTP).
- Validación de nombres: nombres reales como Isaac, Aaron, Roosevelt y Cooper ya no son rechazados.
