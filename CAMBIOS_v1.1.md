# Águila Envíos · Cambios de la versión 1.1 (cierre del proyecto)

Cada cambio indica dónde vive:

- **[BASE DE DATOS]**: Supabase (PostgreSQL). Se aplica con `supabase/migrations/013_cierre_proyecto.sql` o con `supabase/APLICAR_TODO.sql`.
- **[SISTEMA]**: la aplicación web (React/PWA). Se publica con `npm run build` y un nuevo despliegue en Render.
- **[DOCUMENTO]**: el informe del proyecto (`PROYECTO_AGUILA_ENVIOS.docx`).

En el código, los comentarios llevan la misma marca: `-- [BE · BASE DE DATOS]` en SQL y `// [FE · SISTEMA]` en TypeScript.

## Orden de despliegue

1. **[BASE DE DATOS]** Respaldo (Database > Backups) y luego `supabase/APLICAR_TODO.sql` en el SQL Editor (incluye 012, que el esquema de producción aún no tenía, y 013).
2. **[BASE DE DATOS]** `supabase/diagnostico_rls.sql`: secciones 12 y 16 en `true`.
3. **[SISTEMA]** Nuevo despliegue de la app (Render reconstruye con `npm run build`).
4. **[SISTEMA]** El superadmin marca la ubicación de cada recinto en *Recintos* (opcional, recomendado).

## Cambios

| # | Dónde | Cambio | Archivos |
|---|---|---|---|
| 1 | BASE DE DATOS | Ubicación opcional del recinto (`recintos.lat/lng`, ambas o ninguna). Punto de partida del agente. | `013_cierre_proyecto.sql` |
| 2 | BASE DE DATOS | Historial de posiciones del chófer (`ubicaciones_historial`): solo con viaje en ruta, 1 punto cada 15 s, hora del servidor, RLS por recinto, sin escritura desde la app, fuera de Realtime, purga a los 30 días. | `013_cierre_proyecto.sql` |
| 3 | BASE DE DATOS | Velocidad calibrada por chófer con su historial de 7 días (respaldo: 20 km/h). | `013_cierre_proyecto.sql` |
| 4 | BASE DE DATOS | RPC `eta_mi_guia`: hora estimada de llegada para el cliente dueño, sin datos de otras paradas. | `013_cierre_proyecto.sql` |
| 5 | BASE DE DATOS | RPC `indicadores_gestion`: indicadores de la tabla 13 del documento, por recinto y rango de fechas. | `013_cierre_proyecto.sql` |
| 6 | BASE DE DATOS | Generador de `APLICAR_TODO.sql`, diagnóstico (sección 16) y pruebas locales con PostgreSQL 16. | `scripts/generar-sql-todo.mjs`, `diagnostico_rls.sql`, `supabase/pruebas/`, `scripts/probar-sql.sh` |
| 7 | SISTEMA | Agente «Sugerir orden»: A* con heurística MST (≤ 12 paradas), voraz + 2-opt (más paradas), ETA por parada; se aplica con `reordenar_paradas`. | `src/lib/planificador.ts`, `src/features/logistica/SugerenciaOrden.tsx`, `ViajeDetallePage.tsx` |
| 8 | SISTEMA | Rastreo: hora estimada de llegada, punto de entrega en el mapa y botón para vincular la guía al rastrear con código. | `RastreoPage.tsx`, `useCliente.ts`, `MapaRastreo.tsx` |
| 9 | SISTEMA | Corrección: el mapa del cliente ignoraba `VITE_TILES_URL` (mosaicos propios). | `MapaRastreo.tsx`, `Mapas.tsx` |
| 10 | SISTEMA | Corrección: al rastrear por código una guía no vinculada, la pantalla decía que ocultaba el detalle aunque lo recibía, y el mapa nunca podía aparecer. | `RastreoPage.tsx` |
| 11 | SISTEMA | Pantalla *Indicadores* (admin, logística y superadmin). | `IndicadoresPage.tsx`, `useIndicadores.ts`, `App.tsx`, `LayoutEscritorio.tsx` |
| 12 | SISTEMA | Ubicación del recinto en el mapa (superadmin). | `RecintosPage.tsx`, `useAdmin.ts`, `tipos.ts` |
| 13 | SISTEMA | Carga de pantallas bajo demanda (React.lazy): de 1 archivo de 930 kB a 37; el mayor pesa 388 kB. | `App.tsx`, `RutaProtegida.tsx` |
| 14 | SISTEMA | Pruebas: 11 del agente (A* = fuerza bruta en 40 viajes) y 5 de la migración 013. | `planificador.test.ts`, `tests/migraciones.test.ts` |
| 15 | BASE DE DATOS | Instalación en un proyecto de Supabase NUEVO (ensayo): esquema base reconstruido + 002–013 + cierre de permisos de anon. Se detiene si la base ya tiene tablas. | `supabase/instalacion_nueva/00_esquema_base.sql`, `01_INSTALACION_COMPLETA.sql` (generado) |
| 16 | BASE DE DATOS | Datos de ensayo (recinto, roles, 10 guías, viaje programado). Se detienen si hay datos que no son de ensayo. | `supabase/instalacion_nueva/02_datos_ensayo.sql` |
| 17 | BASE DE DATOS | Corrección en 012: la resincronización de la secuencia saltaba un número de guía en cada ejecución; ahora una base nueva empieza en AE-000001 y volver a ejecutarla no deja huecos. | `012_correcciones_y_solicitudes.sql` |
| 18 | SISTEMA | `npm run dev:ensayo`: arranca la app contra el proyecto de ensayo con `.env.ensayo.local`; no arranca si falta ese archivo y muestra el distintivo ENSAYO. | `package.json`, `vite.config.ts`, `src/App.tsx`, `.env.ensayo.example`, `.gitignore` |
| 19 | SERVIDOR (Edge Function) | Corrección en `crear-usuario`: con un origen no autorizado devolvía un permiso CORS para otro origen; el navegador bloqueaba la respuesta y la app solo mostraba «No se pudo conectar». Ahora contesta la consulta previa, rechaza con 403 legible y la lista blanca se sigue aplicando en el servidor. | `supabase/functions/crear-usuario/index.ts`, `tests/funcion.test.ts` |
| 20 | SISTEMA | Mensaje de error del alta con el proyecto al que apunta la app y la causa probable. | `src/hooks/useAdmin.ts` |
| 21 | SERVIDOR (Edge Function) | `npm run diagnosticar:funcion`: detecta función no desplegada, «Verify JWT» activado, origen no autorizado, falta de clave secreta, error de arranque o versión anterior, y da el comando para corregirlo. | `scripts/diagnosticar-funcion.mjs`, `package.json` |

## Verificación realizada (29/11/2026)

| Verificación | Resultado |
|---|---|
| `tsc --noEmit` | Sin errores |
| `vitest run` | 40 pruebas en 5 archivos, todas aprobadas |
| `vite build` | 309 módulos; 37 archivos JS, el mayor de 387,6 kB; ninguno supera 500 kB |
| `APLICAR_TODO.sql` (002–013) en PostgreSQL 16 con Supabase simulado | Se aplica completo y dos veces seguidas (idempotente) |
| `supabase/pruebas/10_pruebas_013.sql` | 23 comprobaciones «OK» (preparación de datos, permisos por rol y seguridad) |
| `diagnostico_rls.sql`, sección 16 | 9 de 9 en `true` |
| `01_INSTALACION_COMPLETA.sql` en una base vacía que simula un proyecto nuevo | Se instala; verificaciones en `true`; 1 + 23 + 20 comprobaciones «OK» (protección, 013 y esquema base) |
| Protección de `01_INSTALACION_COMPLETA.sql` | Rechaza una 2.ª ejecución y una base con datos; la base con datos queda idéntica (mismo conteo y huella md5) |

| `crear-usuario` ejecutada con Deno 2.9.6 + `diagnosticar-funcion.mjs` | 8 escenarios reconocidos: correcto, origen no autorizado, sin clave secreta, versión anterior, no desplegada, Verify JWT, error de arranque y sin conexión |

Pendiente (no se puede hacer desde el código): aplicar las migraciones en el proyecto real de Supabase, redesplegar en Render y ejecutar las pruebas de los Anexos C y D en teléfonos.
