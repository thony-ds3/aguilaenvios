-- ============================================================
-- [BE] Águila Envíos · Migración 014: ubicación compartida del cliente
-- Ejecutar DESPUÉS de 013_cierre_proyecto.sql. Es idempotente.
--
-- Permite que el cliente comparta su propia ubicación con el chófer
-- mientras su guía está en ruta. Así el chófer sabe dónde está el
-- cliente para coordinar la entrega (punto de encuentro, etc.).
--
-- Ningún navegador permite leer la ubicación sin permiso explícito:
-- el cliente debe tocar "Compartir mi ubicación" y conceder el
-- permiso de geolocalización.
-- ============================================================

-- Tabla: una fila por cliente (últimos conocidos), igual que `ubicaciones` para chóferes.
create table if not exists public.ubicaciones_cliente (
  cliente_id uuid primary key references public.perfiles(id) on delete cascade,
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  actualizado timestamp with time zone not null default now(),
  guia_id uuid references public.guias(id) on delete set null
);

alter table public.ubicaciones_cliente enable row level security;

-- El cliente solo escribe/lee su propia ubicación.
drop policy if exists ae_ubicaciones_cliente_escritura on public.ubicaciones_cliente;
create policy ae_ubicaciones_cliente_escritura on public.ubicaciones_cliente
  for all to authenticated
  using (cliente_id = auth.uid())
  with check (cliente_id = auth.uid());

-- El chófer ve la ubicación del cliente SOLO mientras su guía está en ruta.
create or replace function public.puede_ver_ubicacion_cliente(p_cliente uuid, p_guia uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select
    -- El propio cliente
    p_cliente = auth.uid()
    -- Chófer: solo si la guía y su viaje están en ruta y el chófer es el del viaje
    or exists (
      select 1
      from guias g
      join viajes v on v.id = g.viaje_id
      where g.id = p_guia
        and g.cliente_id = p_cliente
        and v.chofer_id = auth.uid()
        and g.estado = 'en_ruta'
        and v.estado = 'en_ruta'
    )
    -- Administración: superadmin todo; admin/logística solo su recinto
    or public.mi_rol() = 'superadmin'
    or (
      public.mi_rol() in ('admin', 'logistica')
      and exists (
        select 1 from guias g
        where g.id = p_guia
          and g.recinto_id is not distinct from public.mi_recinto()
      )
    );
$$;

revoke execute on function public.puede_ver_ubicacion_cliente(uuid, uuid) from public, anon;
grant execute on function public.puede_ver_ubicacion_cliente(uuid, uuid) to authenticated;

drop policy if exists ae_ubicaciones_cliente_select on public.ubicaciones_cliente;
create policy ae_ubicaciones_cliente_select on public.ubicaciones_cliente
  for select to authenticated
  using (public.puede_ver_ubicacion_cliente(cliente_id, guia_id));

-- Realtime: el chófer recibe la ubicación del cliente en vivo.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1
       from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'ubicaciones_cliente'
     ) then
    alter publication supabase_realtime add table public.ubicaciones_cliente;
  end if;
end $$;

alter table public.ubicaciones_cliente replica identity full;

-- Recargar la caché de PostgREST para que vea la tabla y las columnas.
notify pgrst, 'reload schema';

-- ------------------------------------------------------------
-- Comprobación (opcional, solo lectura)
-- ------------------------------------------------------------
-- select * from public.ubicaciones_cliente;
-- select tgname, tgenabled from pg_trigger where tgrelid = 'public.ubicaciones_cliente'::regclass;
