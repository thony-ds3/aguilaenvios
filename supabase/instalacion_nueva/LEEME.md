# Proyecto de ENSAYO: instalar Águila Envíos en una base nueva

Sirve para probar la versión 1.1 (o mostrarla) en un **proyecto de Supabase aparte**, sin tocar el proyecto que ya está en uso. Todo lo de esta carpeta es **[BE · BASE DE DATOS]**, salvo el arranque de la app, que es **[FE · SISTEMA]**.

## Qué hay en esta carpeta

| Archivo | Para qué | ¿Se ejecuta? |
|---|---|---|
| `00_esquema_base.sql` | Esquema base reconstruido (el original v2 no está en el repositorio) | No directamente: es la fuente |
| `01_INSTALACION_COMPLETA.sql` | Esquema base + migraciones 002–013 + permisos, en una transacción | **Sí**, una vez, en el proyecto nuevo |
| `02_datos_ensayo.sql` | Recinto, roles, 10 guías y un viaje programado de prueba | Opcional, después del 01 |

`01_INSTALACION_COMPLETA.sql` lo genera `npm run sql:todo`; no lo edites a mano.

## Protecciones

- **01** se detiene en el primer paso si la base ya tiene tablas o vistas en `public`. En el proyecto en uso no aplica nada (la transacción se revierte).
- **02** se detiene si hay recintos o guías que no sean del «Recinto de Ensayo», si faltan las cuentas o si no reemplazaste los correos.
- **`npm run dev:ensayo`** no arranca si falta `.env.ensayo.local`, para que la app no use por error el `.env.local` del proyecto en uso. En pantalla aparece el distintivo **ENSAYO**.

## Pasos

1. **Crear el proyecto:** en supabase.com, *New project* (por ejemplo `aguila-envios-ensayo`). Anota la *Project URL*, la clave *publishable* y el *Reference ID*.
2. **Instalar la base:** SQL Editor del proyecto **nuevo** → pega y ejecuta `01_INSTALACION_COMPLETA.sql`. Las dos consultas finales deben mostrar todo en `true`.
3. **Autenticación** (Authentication):
   - URL Configuration: Site URL `http://localhost:5173` y Redirect URLs `http://localhost:5173/**`.
   - Minimum password length = 10.
   - Solo en ensayo puedes desactivar *Confirm email* para no necesitar SMTP.
4. **Cuentas de prueba:** Authentication > Users > *Add user* > *Create new user* (marca *Auto Confirm User*): superadmin, recepción, logística, chófer y cliente.
5. **Datos de prueba (opcional):** reemplaza los 5 correos en `02_datos_ensayo.sql` y ejecútalo. Al final muestra los números y los códigos de rastreo.
6. **Función para crear usuarios desde la app (opcional):**
   ```powershell
   supabase login
   .\scripts\desplegar-funcion.ps1 -Proyecto REFERENCE_ID_DEL_ENSAYO -Origenes "http://localhost:5173"
   npm run diagnosticar:funcion -- --ensayo   # comprueba que quedó bien
   ```
7. **Arrancar la app contra el ensayo:**
   ```powershell
   Copy-Item .env.ensayo.example .env.ensayo.local   # pega la URL y la clave del ENSAYO
   npm run dev:ensayo                                # http://localhost:5173
   ```
   Tu `.env.local` del proyecto en uso no cambia. `npm run dev` sigue apuntando a él.

## Qué probar con los datos de ensayo

| Rol | Prueba |
|---|---|
| Logística | Viaje de hoy → «Sugerir orden» (8 paradas en zigzag) → aplicar; agregar las guías AE-000009 y AE-000010; marcar en ruta |
| Chófer | «Mi ruta» → «Simular recorrido» (modo prueba activo en `.env.ensayo.example`) |
| Cliente | Rastreo con el código de la guía de «Carla Ensayo» (ya vinculada) → mapa y hora estimada |
| Logística / superadmin | Indicadores |

## Pruebas locales sin Supabase

`scripts/probar-sql.sh` instala `01_INSTALACION_COMPLETA.sql` en un PostgreSQL 16 local que simula un proyecto recién creado (`supabase/pruebas/00_supabase_minimo.sql`) y verifica:

- que no se aplica dos veces;
- que no se aplica sobre una base con datos;
- los permisos por rol (`10_pruebas_013.sql` y `30_pruebas_base.sql`).

## Límites

- El esquema base es una reconstrucción compatible, no el archivo v2 original. Las políticas RLS de esta base son un diseño propio de mínimo privilegio, comprobado con las pruebas, y pueden diferir de las del proyecto en uso.
- El proyecto de ensayo es independiente: no copia datos del proyecto en uso, y lo que hagas en él no llega al otro.
