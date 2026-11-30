-- ============================================================
-- [BE · BASE DE DATOS] SOLO PARA PRUEBAS LOCALES. NO EJECUTAR EN SUPABASE.
-- Simula lo mínimo de Supabase y del esquema base v2 (tablas del esquema compartido,
-- enums, mi_rol, mi_recinto, historial y vistas) para aplicar las migraciones 002–013
-- reales en PostgreSQL 16 y probar su comportamiento. Lo usa scripts/probar-sql.sh.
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

create type rol_usuario as enum ('superadmin', 'admin', 'recepcion', 'logistica', 'chofer', 'cliente');
create type estado_viaje as enum ('programado', 'en_ruta', 'finalizado', 'cancelado');
create type estado_guia as enum ('enviada_a_logistica', 'asignada', 'en_ruta', 'entregada', 'incidencia');
create type metodo_pago as enum ('efectivo', 'qr', 'transferencia');

create sequence public.guias_numero_seq;

-- Tablas tal como aparecen en el esquema pegado (sin las columnas de 006 en adelante)
create table public.recintos (
  id uuid not null default gen_random_uuid() primary key,
  nombre text not null unique,
  departamento text not null,
  direccion text,
  activo boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.perfiles (
  id uuid not null primary key references auth.users(id),
  nombres text not null,
  apellidos text,
  telefono text,
  rol rol_usuario not null default 'cliente',
  recinto_id uuid references public.recintos(id),
  activo boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.viajes (
  id uuid not null default gen_random_uuid() primary key,
  recinto_id uuid not null references public.recintos(id),
  fecha_viaje date not null,
  chofer_id uuid references public.perfiles(id),
  estado estado_viaje not null default 'programado',
  creado_por uuid default auth.uid() references public.perfiles(id),
  salida_at timestamptz,
  created_at timestamptz not null default now()
);
create table public.guias (
  id uuid not null default gen_random_uuid() primary key,
  numero text not null default ('AE-' || lpad(nextval('guias_numero_seq')::text, 6, '0')) unique,
  recinto_id uuid not null references public.recintos(id),
  cliente_id uuid references public.perfiles(id),
  remitente text not null,
  destinatario text not null,
  telefono_destinatario text,
  direccion_entrega text not null,
  lat double precision check (lat >= -90 and lat <= 90),
  lng double precision check (lng >= -180 and lng <= 180),
  cantidad_paquetes integer not null default 1,
  peso_kg numeric not null,
  costo numeric not null,
  pagada boolean not null default false,
  estado estado_guia not null default 'enviada_a_logistica',
  fecha_recepcion date not null default ((now() at time zone 'America/La_Paz'))::date,
  viaje_id uuid references public.viajes(id),
  orden_parada integer,
  creada_por uuid default auth.uid() references public.perfiles(id),
  entregada_at timestamptz,
  created_at timestamptz not null default now()
);
create table public.historial (
  id bigint generated always as identity primary key,
  guia_id uuid not null references public.guias(id),
  estado estado_guia not null,
  usuario_id uuid references public.perfiles(id),
  fecha timestamptz not null default now()
);
create table public.pagos (
  id uuid not null default gen_random_uuid() primary key,
  guia_id uuid not null unique references public.guias(id),
  monto numeric not null,
  metodo metodo_pago not null default 'efectivo',
  cobrado_por uuid default auth.uid() references public.perfiles(id),
  fecha timestamptz not null default now()
);
create table public.ubicaciones (
  chofer_id uuid not null primary key references public.perfiles(id),
  lat double precision not null check (lat >= -90 and lat <= 90),
  lng double precision not null check (lng >= -180 and lng <= 180),
  actualizado timestamptz not null default now()
);

-- Funciones del esquema base que usan las migraciones
create function public.mi_rol() returns text language sql stable security definer set search_path = public as $$
  select rol::text from perfiles where id = auth.uid() and activo
$$;
create function public.mi_recinto() returns uuid language sql stable security definer set search_path = public as $$
  select recinto_id from perfiles where id = auth.uid() and activo
$$;
grant execute on function public.mi_rol(), public.mi_recinto() to authenticated;

create function public.registrar_estado() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.estado is distinct from old.estado then
    insert into historial (guia_id, estado, usuario_id) values (new.id, new.estado, auth.uid());
  end if;
  return new;
end $$;
create trigger guia_historial after insert or update on public.guias
  for each row execute function public.registrar_estado();

create function public.pago_registrado() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update guias set pagada = true where id = new.guia_id;
  return new;
end $$;
create trigger pago_registrado after insert on public.pagos
  for each row execute function public.pago_registrado();

create view public.paradas_chofer as
  select g.viaje_id, g.orden_parada, g.id as guia_id, g.numero, g.destinatario, g.direccion_entrega, g.lat, g.lng, g.estado
  from guias g where g.viaje_id is not null;
create view public.resumen_cliente as
  select cliente_id, count(*)::int total,
         count(*) filter (where estado = 'en_ruta')::int en_ruta,
         count(*) filter (where estado = 'entregada')::int entregadas
  from guias where cliente_id is not null group by cliente_id;

-- RLS base (aproximada: el esquema real no muestra las políticas)
alter table public.recintos enable row level security;
alter table public.perfiles enable row level security;
alter table public.viajes enable row level security;
alter table public.guias enable row level security;
alter table public.historial enable row level security;
alter table public.pagos enable row level security;
alter table public.ubicaciones enable row level security;

create policy recintos_select on public.recintos for select to authenticated
  using (mi_rol() = 'superadmin' or id = mi_recinto());
create policy recintos_admin on public.recintos for all to authenticated
  using (mi_rol() = 'superadmin') with check (mi_rol() = 'superadmin');
create policy perfiles_select on public.perfiles for select to authenticated
  using (id = auth.uid() or mi_rol() = 'superadmin' or (mi_rol() in ('admin','logistica','recepcion') and recinto_id = mi_recinto()));
create policy perfiles_update on public.perfiles for update to authenticated using (id = auth.uid());
create policy viajes_personal on public.viajes for all to authenticated
  using (mi_rol() = 'superadmin' or (mi_rol() in ('admin','logistica') and recinto_id = mi_recinto()))
  with check (mi_rol() = 'superadmin' or (mi_rol() in ('admin','logistica') and recinto_id = mi_recinto()));
create policy guias_personal on public.guias for select to authenticated
  using (mi_rol() = 'superadmin' or (mi_rol() in ('admin','logistica','recepcion') and recinto_id = mi_recinto()));
create policy guias_insert on public.guias for insert to authenticated
  with check (mi_rol() in ('superadmin','admin','recepcion'));
create policy pagos_personal on public.pagos for all to authenticated
  using (mi_rol() in ('superadmin','admin','recepcion')) with check (mi_rol() in ('superadmin','admin','recepcion'));
create policy ubicaciones_personal on public.ubicaciones for select to authenticated
  using (mi_rol() in ('superadmin','admin','logistica'));

grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
