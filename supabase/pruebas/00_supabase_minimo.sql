-- ============================================================
-- [BE · BASE DE DATOS] SOLO PARA PRUEBAS LOCALES. NO EJECUTAR EN SUPABASE.
-- Simula un proyecto de Supabase RECIÉN CREADO: roles anon/authenticated/service_role,
-- esquema auth con auth.users, auth.uid() y auth.role(), la publicación supabase_realtime
-- y los privilegios por defecto que Supabase da a los objetos nuevos de public.
-- Sobre esta base se prueba supabase/instalacion_nueva/01_INSTALACION_COMPLETA.sql.
-- ============================================================
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end $$;
grant usage on schema public to anon, authenticated, service_role;

create schema auth;
grant usage on schema auth to anon, authenticated, service_role;
create table auth.users (
  id uuid primary key default gen_random_uuid(),
  email text,
  raw_user_meta_data jsonb default '{}'::jsonb
);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
create function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '')
$$;
grant execute on function auth.uid(), auth.role() to anon, authenticated, service_role;

create publication supabase_realtime;

-- Como en Supabase: lo que se cree en public queda accesible para los tres roles de la API
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
