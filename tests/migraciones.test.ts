import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

const raiz = fileURLToPath(new URL('..', import.meta.url));
const leer = (ruta: string) => readFileSync(join(raiz, ruta), 'utf8');

describe('migración 012', () => {
  const sql = leer('supabase/migrations/012_correcciones_y_solicitudes.sql');

  it('resincroniza la secuencia y asigna el número con un trigger', () => {
    expect(sql).toContain('guias_numero_seq');
    expect(sql).toContain('asignar_numero_guia');
    expect(sql).toContain('before insert on public.guias');
    expect(sql).toContain('alter column numero drop default');
  });

  it('protege fecha y código de rastreo', () => {
    expect(sql).toContain("time zone 'America/La_Paz'");
    expect(sql).toContain('codigo_rastreo');
    expect(sql).toContain('guias_codigo_rastreo_key');
  });

  it('crea las solicitudes de ubicación, sus RPC y Realtime', () => {
    expect(sql).toContain('create table if not exists public.solicitudes_ubicacion');
    expect(sql).toContain('create or replace function public.solicitar_ubicacion');
    expect(sql).toContain('create or replace function public.marcar_solicitud_vista');
    expect(sql).toContain('create or replace function public.atender_solicitudes_ubicacion');
    expect(sql).toContain("alter publication supabase_realtime add table public.solicitudes_ubicacion");
  });

  it('es idempotente y recarga la caché de PostgREST', () => {
    expect(sql).toContain('create sequence if not exists');
    expect(sql).toContain('create table if not exists');
    expect(sql).toContain('notify pgrst');
  });
});

describe('migración 010 corregida', () => {
  it('trata actualizado NULL al deduplicar ubicaciones', () => {
    const sql = leer('supabase/migrations/010_realtime_y_politicas.sql');
    expect(sql).toContain("coalesce(a.actualizado, '-infinity'::timestamptz)");
    expect(sql).toContain("coalesce(b.actualizado, '-infinity'::timestamptz)");
  });
});

describe('APLICAR_TODO.sql', () => {
  it('incluye la migración 012 y sus comprobaciones', () => {
    const sql = leer('supabase/APLICAR_TODO.sql');
    expect(sql).toContain('-- 012_correcciones_y_solicitudes.sql');
    expect(sql).toContain('public.solicitudes_ubicacion');
    expect(sql).toContain('public.solicitar_ubicacion(uuid,text)');
  });
});

// [BE · BASE DE DATOS] v1.1 · Migración 013 (cierre del proyecto). Las pruebas de comportamiento
// por rol están en supabase/pruebas/10_pruebas_013.sql (scripts/probar-sql.sh, PostgreSQL 16).
describe('migración 013', () => {
  const sql = leer('supabase/migrations/013_cierre_proyecto.sql');

  it('agrega la ubicación del recinto con lat y lng juntas', () => {
    expect(sql).toContain('alter table public.recintos add column if not exists lat');
    expect(sql).toContain('recintos_coordenadas_check');
    expect(sql).toContain('lat is not null and lng is not null');
  });

  it('crea el historial con RLS, sin escritura desde la app y fuera de Realtime', () => {
    expect(sql).toContain('create table if not exists public.ubicaciones_historial');
    expect(sql).toContain('alter table public.ubicaciones_historial enable row level security');
    expect(sql).toContain('revoke all on public.ubicaciones_historial from anon, authenticated');
    expect(sql).not.toContain('add table public.ubicaciones_historial');
    expect(sql).toContain("interval '15 seconds'");
    expect(sql).toContain('purgar_historial_ubicaciones');
  });

  it('las RPC nuevas son SECURITY DEFINER, con search_path y sin acceso de anon', () => {
    for (const funcion of ['eta_mi_guia', 'indicadores_gestion', 'purgar_historial_ubicaciones']) {
      const bloque = sql.slice(sql.indexOf(`create or replace function public.${funcion}`));
      expect(bloque).toMatch(/security definer set search_path = public, pg_temp/);
      expect(sql).toMatch(new RegExp(`revoke execute on function public\\.${funcion}\\([^)]*\\) from public, anon`));
    }
    expect(sql).toMatch(/revoke execute on function public\.velocidad_calibrada_kmh\(uuid\) from public, anon, authenticated/);
  });

  it('la ETA exige que la guía sea del cliente y no devuelve datos de otras paradas', () => {
    const eta = sql.slice(sql.indexOf('create or replace function public.eta_mi_guia'), sql.indexOf('-- 6) RPC indicadores_gestion'));
    expect(eta).toContain('cliente_id = auth.uid()');
    expect(eta).not.toMatch(/'destinatario'|'direccion_entrega'|'numero'/);
  });
});

describe('APLICAR_TODO.sql (v1.1)', () => {
  it('incluye la migración 013 y sus comprobaciones', () => {
    const sql = leer('supabase/APLICAR_TODO.sql');
    expect(sql).toContain('-- 013_cierre_proyecto.sql');
    expect(sql).toContain('public.eta_mi_guia(uuid)');
    expect(sql).toContain('public.indicadores_gestion(uuid,date,date)');
  });
});

// [BE · BASE DE DATOS] v1.1 · Instalación en un proyecto nuevo (ensayo)
describe('instalación nueva', () => {
  const sql = leer('supabase/instalacion_nueva/01_INSTALACION_COMPLETA.sql');

  it('empieza con la protección y todo va en una transacción', () => {
    const inicio = sql.indexOf('begin;');
    expect(inicio).toBeGreaterThan(0);
    expect(sql.indexOf('PROTECCIÓN')).toBeGreaterThan(inicio);
    expect(sql.indexOf('PROTECCIÓN')).toBeLessThan(sql.indexOf('create type public.rol_usuario'));
    expect(sql.trimEnd()).toContain('commit;');
  });

  it('incluye el esquema base, todas las migraciones y el cierre de anon', () => {
    expect(sql).toContain('-- 00_esquema_base.sql');
    expect(sql).toContain('-- 002_rastreo_cliente.sql');
    expect(sql).toContain('-- 013_cierre_proyecto.sql');
    expect(sql).toContain('revoke all on all tables in schema public from anon');
  });

  it('está al día con el esquema base (regenerar con npm run sql:todo)', () => {
    const base = leer('supabase/instalacion_nueva/00_esquema_base.sql').trimEnd();
    expect(sql).toContain(base);
  });

  it('los datos de ensayo se protegen contra datos reales', () => {
    const datos = leer('supabase/instalacion_nueva/02_datos_ensayo.sql');
    expect(datos).toContain('PROTECCIÓN');
    expect(datos).toContain("like 'CORREO_%'");
  });
});
