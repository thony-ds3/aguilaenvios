// [BE] Genera supabase/APLICAR_TODO.sql a partir de las migraciones numeradas.
// Uso:  npm run sql:todo   (o: node scripts/generar-sql-todo.mjs)
//
// El archivo generado envuelve 002–013 en una sola transacción para ejecutarlo de
// una vez en Supabase > SQL Editor. Las migraciones numeradas siguen siendo la
// fuente de verdad; no edites APLICAR_TODO.sql a mano.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const raiz = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const directorio = path.join(raiz, 'supabase', 'migrations');
const salida = path.join(raiz, 'supabase', 'APLICAR_TODO.sql');

const archivos = fs
  .readdirSync(directorio)
  .filter((nombre) => /^\d{3}_.+\.sql$/.test(nombre))
  .sort((a, b) => a.localeCompare(b, 'en'));

if (archivos.length === 0) {
  throw new Error(`No hay migraciones en ${directorio}`);
}

if (archivos[0] !== '002_rastreo_cliente.sql') {
  throw new Error('La primera migración debe ser 002_rastreo_cliente.sql (001 es el esquema base)');
}

const partes = archivos.map((archivo) => {
  const sql = fs.readFileSync(path.join(directorio, archivo), 'utf8').trimEnd();
  return [
    '-- ============================================================',
    `-- ${archivo}`,
    '-- ============================================================',
    sql,
    '',
  ].join('\n');
});

const contenido = `-- ============================================================
-- [BE] Águila Envíos · APLICAR TODO (generado automáticamente)
-- Generado por scripts/generar-sql-todo.mjs con ${archivos.length} migraciones.
-- NO EDITAR A MANO: modifica las migraciones y vuelve a ejecutar npm run sql:todo.
--
-- Requisito: el esquema base aguila_envios_supabase_v2.sql ya debe estar aplicado.
-- Ejecutar completo en Supabase > SQL Editor. Todo va en una transacción: si una
-- sentencia falla, no se aplica nada (revisa el error, corrige y vuelve a ejecutar).
--
-- Antes de ejecutar en producción, haz un respaldo (Database > Backups) y prueba
-- primero en un proyecto de ensayo.
-- ============================================================

begin;

${partes.join('\n')}
commit;

-- ============================================================
-- Verificación final (debe devolver todo en true)
-- ============================================================
select
  to_regclass('public.auditoria') is not null            as auditoria,
  to_regclass('public.limites_acciones') is not null     as limites_acciones,
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'guias' and column_name = 'codigo_rastreo'
  )                                                       as codigo_rastreo,
  to_regprocedure('public.rastrear_guia(text,date)') is not null       as rastrear_guia,
  to_regprocedure('public.rastrear_guia_codigo(text)') is not null     as rastrear_guia_codigo,
  to_regprocedure('public.vincular_guia_codigo(text)') is not null     as vincular_guia_codigo,
  to_regprocedure('public.reordenar_paradas(uuid,uuid[])') is not null as reordenar_paradas,
  to_regprocedure('public.reparar_mi_perfil()') is not null            as reparar_mi_perfil,
  to_regclass('public.solicitudes_ubicacion') is not null             as solicitudes_ubicacion,
  to_regprocedure('public.solicitar_ubicacion(uuid,text)') is not null as solicitar_ubicacion,
  to_regprocedure('public.marcar_solicitud_vista(uuid)') is not null   as marcar_solicitud_vista,
  to_regprocedure('public.atender_solicitudes_ubicacion(uuid)') is not null as atender_solicitudes_ubicacion,
  -- [BE · BASE DE DATOS] Migración 013 (cierre del proyecto, versión 1.1)
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'recintos' and column_name = 'lat'
  )                                                                    as recintos_lat_lng,
  to_regclass('public.ubicaciones_historial') is not null              as ubicaciones_historial,
  to_regprocedure('public.eta_mi_guia(uuid)') is not null              as eta_mi_guia,
  to_regprocedure('public.indicadores_gestion(uuid,date,date)') is not null as indicadores_gestion,
  to_regprocedure('public.purgar_historial_ubicaciones(integer)') is not null as purgar_historial;
`;

fs.writeFileSync(salida, contenido, 'utf8');

console.log(`Generado ${path.relative(raiz, salida)}`);
for (const archivo of archivos) console.log(`  - ${archivo}`);

// ------------------------------------------------------------------------------------
// [BE · BASE DE DATOS] v1.1 · Instalación en un proyecto de Supabase NUEVO (ensayo).
// Esquema base reconstruido + migraciones 002–013 + endurecimiento, en una transacción.
// Aborta si la base ya tiene tablas o vistas en public: no puede pisar otro proyecto.
// ------------------------------------------------------------------------------------
const dirNueva = path.join(raiz, 'supabase', 'instalacion_nueva');
const base = fs.readFileSync(path.join(dirNueva, '00_esquema_base.sql'), 'utf8').trimEnd();
const salidaNueva = path.join(dirNueva, '01_INSTALACION_COMPLETA.sql');
const verificacion = contenido.slice(contenido.indexOf('-- ============================================================\n-- Verificación final'));

const completa = `-- ============================================================
-- [BE · BASE DE DATOS] Águila Envíos · INSTALACIÓN COMPLETA EN UN PROYECTO NUEVO
-- Generado por scripts/generar-sql-todo.mjs. NO EDITAR A MANO.
--
-- ÚSALO SOLO en un proyecto de Supabase NUEVO y VACÍO (ensayo, demostración u otro cliente).
-- NO lo ejecutes en el proyecto que ya está en uso: para ese existe supabase/APLICAR_TODO.sql.
--
-- Protección: si la base ya tiene tablas o vistas en el esquema public, el script se detiene
-- en el primer paso y NO aplica nada. Todo va en una transacción.
--
-- Contenido: esquema base reconstruido (00_esquema_base.sql) + ${archivos.length} migraciones
-- (${archivos[0].slice(0, 3)}–${archivos[archivos.length - 1].slice(0, 3)}) + endurecimiento de permisos de anon.
-- ============================================================

begin;

-- ------------------------------------------------------------
-- PROTECCIÓN: solo en una base vacía
-- ------------------------------------------------------------
do $proteccion$
declare
  v_objetos text;
begin
  select string_agg(nombre, ', ' order by nombre) into v_objetos
  from (
    select tablename as nombre from pg_tables where schemaname = 'public'
    union all
    select viewname from pg_views where schemaname = 'public'
  ) t;
  if v_objetos is not null then
    raise exception 'PROTECCIÓN: esta base ya tiene tablas o vistas en public (%). Este script es solo para un proyecto de Supabase NUEVO y vacío; no se aplicó nada. Para actualizar el proyecto en uso, ejecuta supabase/APLICAR_TODO.sql.', left(v_objetos, 300);
  end if;
end $proteccion$;

-- ============================================================
-- 00_esquema_base.sql
-- ============================================================
${base}

${partes.join('\n')}
-- ============================================================
-- Endurecimiento final: anon (visitante sin sesión) no usa tablas, vistas, secuencias ni
-- funciones de public. Toda la app requiere iniciar sesión; el registro va por Supabase Auth.
-- ============================================================
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke execute on all functions in schema public from public, anon;

commit;

${verificacion.trimEnd()}

-- Esquema base (cada columna debe ser true)
select
  to_regclass('public.guias') is not null                         as tabla_guias,
  to_regprocedure('public.guias_disponibles(uuid)') is not null    as guias_disponibles,
  exists (select 1 from pg_trigger where tgname = 'registrar_estado_guia') as trigger_historial,
  exists (select 1 from pg_trigger where tgname = 'on_auth_user_created')  as alta_automatica_perfil,
  (select bool_and(c.relrowsecurity) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r')                 as rls_en_todas_las_tablas,
  not has_table_privilege('anon', 'public.guias', 'SELECT')        as anon_sin_acceso;
`;

fs.writeFileSync(salidaNueva, completa, 'utf8');
console.log(`Generado ${path.relative(raiz, salidaNueva)}`);
