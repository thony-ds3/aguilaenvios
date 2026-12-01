-- ============================================================
-- [BE · BASE DE DATOS] Águila Envíos · INSTALACIÓN COMPLETA EN UN PROYECTO NUEVO
-- Generado por scripts/generar-sql-todo.mjs. NO EDITAR A MANO.
--
-- ÚSALO SOLO en un proyecto de Supabase NUEVO y VACÍO (ensayo, demostración u otro cliente).
-- NO lo ejecutes en el proyecto que ya está en uso: para ese existe supabase/APLICAR_TODO.sql.
--
-- Protección: si la base ya tiene tablas o vistas en el esquema public, el script se detiene
-- en el primer paso y NO aplica nada. Todo va en una transacción.
--
-- Contenido: esquema base reconstruido (00_esquema_base.sql) + 14 migraciones
-- (002–015) + endurecimiento de permisos de anon.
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
-- ============================================================
-- [BE · BASE DE DATOS] Águila Envíos · Esquema base RECONSTRUIDO (compatible con v2)
--
-- PARA QUÉ: instalar el sistema en un proyecto de Supabase NUEVO (ensayo, demostración
-- o un segundo cliente) sin tocar el proyecto que ya está en uso.
--
-- IMPORTANTE: el archivo original aguila_envios_supabase_v2.sql no está en el repositorio.
-- Este esquema se reconstruyó a partir de:
--   · las tablas del esquema compartido del proyecto real (mismas columnas y tipos);
--   · lo que exigen las migraciones 002–013 (mi_rol, mi_recinto, vistas, triggers);
--   · lo que consulta la app (src/hooks) y los mensajes de src/lib/errores.ts (dominios).
-- Las políticas RLS de esta base son un diseño propio de mínimo privilegio, no una copia
-- de las del proyecto real (que no se compartieron).
--
-- NO EJECUTAR SOLO. Úsalo a través de 01_INSTALACION_COMPLETA.sql, que lo combina con las
-- migraciones 002–013 y aborta si la base ya tiene tablas (generado por npm run sql:todo).
-- ============================================================

-- ------------------------------------------------------------
-- 1) Tipos y dominios (los nombres coinciden con src/lib/errores.ts)
-- ------------------------------------------------------------
create type public.rol_usuario as enum ('superadmin', 'admin', 'recepcion', 'logistica', 'chofer', 'cliente');
create type public.estado_viaje as enum ('programado', 'en_ruta', 'finalizado', 'cancelado');
create type public.estado_guia as enum ('enviada_a_logistica', 'asignada', 'en_ruta', 'entregada', 'incidencia');
create type public.metodo_pago as enum ('efectivo', 'qr', 'transferencia');

-- Solo letras, tildes, ñ y espacios simples entre palabras; de 2 a 60 caracteres
create domain public.d_letras as text
  check (char_length(value) between 2 and 60
         and value ~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+( [A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$');
create domain public.d_telefono as text check (value ~ '^[0-9]{7,15}$');
create domain public.d_entero_pos as integer check (value >= 1);
create domain public.d_positivo as numeric(12, 2) check (value > 0);
create domain public.d_monto as numeric(12, 2) check (value >= 0);

create sequence public.guias_numero_seq;

-- ------------------------------------------------------------
-- 2) Tablas del dominio (mismas columnas que el esquema real)
-- ------------------------------------------------------------
create table public.recintos (
  id           uuid not null default gen_random_uuid() primary key,
  nombre       public.d_letras not null unique,
  departamento public.d_letras not null,
  direccion    text check (direccion is null or char_length(direccion) <= 200),
  activo       boolean not null default true,
  created_at   timestamptz not null default now()
);

create table public.perfiles (
  id         uuid not null primary key references auth.users(id),
  nombres    public.d_letras not null,
  apellidos  public.d_letras,
  telefono   public.d_telefono,
  rol        public.rol_usuario not null default 'cliente',
  recinto_id uuid references public.recintos(id),
  activo     boolean not null default true,
  created_at timestamptz not null default now(),
  -- El personal (todo rol salvo cliente y superadmin) pertenece a un recinto
  constraint perfiles_check check (rol in ('cliente', 'superadmin') or recinto_id is not null)
);

create table public.viajes (
  id          uuid not null default gen_random_uuid() primary key,
  recinto_id  uuid not null references public.recintos(id),
  fecha_viaje date not null,
  chofer_id   uuid references public.perfiles(id),
  estado      public.estado_viaje not null default 'programado',
  creado_por  uuid default auth.uid() references public.perfiles(id),
  salida_at   timestamptz,
  created_at  timestamptz not null default now()
);

create table public.guias (
  id                    uuid not null default gen_random_uuid() primary key,
  numero                text not null default ('AE-' || lpad(nextval('public.guias_numero_seq')::text, 6, '0')) unique,
  recinto_id            uuid not null references public.recintos(id),
  cliente_id            uuid references public.perfiles(id),
  remitente             public.d_letras not null,
  destinatario          public.d_letras not null,
  telefono_destinatario public.d_telefono,
  direccion_entrega     text not null check (char_length(direccion_entrega) between 5 and 200),
  lat                   double precision check (lat >= -90 and lat <= 90),
  lng                   double precision check (lng >= -180 and lng <= 180),
  cantidad_paquetes     public.d_entero_pos not null default 1,
  peso_kg               public.d_positivo not null,
  costo                 public.d_monto not null,
  pagada                boolean not null default false,
  estado                public.estado_guia not null default 'enviada_a_logistica',
  fecha_recepcion       date not null default ((now() at time zone 'America/La_Paz'))::date,
  viaje_id              uuid references public.viajes(id),
  orden_parada          integer,
  creada_por            uuid default auth.uid() references public.perfiles(id),
  entregada_at          timestamptz,
  created_at            timestamptz not null default now()
  -- codigo_rastreo lo agregan las migraciones 006 y 012
);

create table public.historial (
  id         bigint generated always as identity primary key,
  guia_id    uuid not null references public.guias(id),
  estado     public.estado_guia not null,
  usuario_id uuid references public.perfiles(id),
  fecha      timestamptz not null default now()
);

create table public.pagos (
  id          uuid not null default gen_random_uuid() primary key,
  guia_id     uuid not null unique references public.guias(id),
  monto       public.d_positivo not null,
  metodo      public.metodo_pago not null default 'efectivo',
  cobrado_por uuid default auth.uid() references public.perfiles(id),
  fecha       timestamptz not null default now()
);

create table public.ubicaciones (
  chofer_id   uuid not null primary key references public.perfiles(id),
  lat         double precision not null check (lat >= -90 and lat <= 90),
  lng         double precision not null check (lng >= -180 and lng <= 180),
  actualizado timestamptz not null default now()
);

create index guias_recinto_fecha_idx on public.guias (recinto_id, fecha_recepcion);
create index guias_cliente_idx on public.guias (cliente_id);
create index historial_guia_idx on public.historial (guia_id, fecha);
create index viajes_recinto_fecha_idx on public.viajes (recinto_id, fecha_viaje);

-- ------------------------------------------------------------
-- 3) Funciones de identidad (las usan las políticas y todas las migraciones)
--    Una cuenta desactivada (activo = false) no tiene rol ni recinto.
-- ------------------------------------------------------------
create function public.mi_rol() returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select rol::text from public.perfiles where id = auth.uid() and activo;
$$;

create function public.mi_recinto() returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select recinto_id from public.perfiles where id = auth.uid() and activo;
$$;

-- ¿Quien consulta puede ver esta guía? (para el historial de estados)
create function public.puede_ver_guia(p_guia uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.guias g
    where g.id = p_guia
      and (
        public.mi_rol() = 'superadmin'
        or (public.mi_rol() in ('admin', 'recepcion', 'logistica') and g.recinto_id = public.mi_recinto())
        or g.cliente_id = auth.uid()
        or exists (select 1 from public.viajes v where v.id = g.viaje_id and v.chofer_id = auth.uid())
      )
  );
$$;

revoke execute on function public.mi_rol(), public.mi_recinto(), public.puede_ver_guia(uuid) from public, anon;
grant execute on function public.mi_rol(), public.mi_recinto(), public.puede_ver_guia(uuid) to authenticated;

-- ------------------------------------------------------------
-- 4) Triggers de negocio
-- ------------------------------------------------------------

-- Historial: cada guía nueva y cada cambio de estado queda registrado
create function public.registrar_estado_guia() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'INSERT' or new.estado is distinct from old.estado then
    insert into public.historial (guia_id, estado, usuario_id)
    values (new.id, new.estado, (select p.id from public.perfiles p where p.id = auth.uid()));
  end if;
  return null;
end $$;

create trigger registrar_estado_guia
  after insert or update of estado on public.guias
  for each row execute function public.registrar_estado_guia();

-- Pago registrado o anulado: actualiza guias.pagada
create function public.pago_registrado() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'DELETE' then
    update public.guias set pagada = false where id = old.guia_id;
    return old;
  end if;
  update public.guias set pagada = true where id = new.guia_id;
  return new;
end $$;

create trigger pago_registrado
  after insert or delete on public.pagos
  for each row execute function public.pago_registrado();

-- El chófer de un viaje debe ser un chófer activo del mismo recinto
create function public.validar_chofer_viaje() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.chofer_id is not null and not exists (
    select 1 from public.perfiles p
    where p.id = new.chofer_id and p.rol = 'chofer' and p.activo and p.recinto_id = new.recinto_id
  ) then
    raise exception 'El chófer debe estar activo y pertenecer al recinto del viaje';
  end if;
  return new;
end $$;

create trigger validar_chofer_viaje
  before insert or update of chofer_id, recinto_id on public.viajes
  for each row execute function public.validar_chofer_viaje();

revoke execute on function public.registrar_estado_guia(), public.pago_registrado(),
  public.validar_chofer_viaje() from public, anon, authenticated;

-- ------------------------------------------------------------
-- 5) RPC de logística y chófer (la 004 las vuelve a crear con el mismo cuerpo)
-- ------------------------------------------------------------

-- Guías que se pueden sumar a un viaje: recibidas hasta 2 días antes de la fecha del viaje
create function public.guias_disponibles(p_viaje uuid) returns setof public.guias
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v public.viajes;
begin
  if public.mi_rol() is null or public.mi_rol() not in ('logistica', 'admin', 'superadmin') then
    raise exception 'Sin permiso';
  end if;
  select * into v from public.viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if public.mi_rol() <> 'superadmin' and v.recinto_id is distinct from public.mi_recinto() then
    raise exception 'Sin permiso';
  end if;
  return query
    select g.* from public.guias g
    where g.recinto_id = v.recinto_id
      and g.estado = 'enviada_a_logistica'
      and g.viaje_id is null
      and g.fecha_recepcion between v.fecha_viaje - 2 and v.fecha_viaje
    order by g.fecha_recepcion, g.created_at;
end $$;

create function public.agregar_guias_a_viaje(p_viaje uuid, p_guias uuid[]) returns integer
language plpgsql security definer set search_path = public as $$
declare v viajes; n integer;
begin
  if mi_rol() is null or mi_rol() not in ('logistica', 'admin', 'superadmin') then raise exception 'Sin permiso'; end if;
  select * into v from viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if mi_rol() <> 'superadmin' and v.recinto_id is distinct from mi_recinto() then
    raise exception 'Sin permiso'; end if;
  if v.estado <> 'programado' then raise exception 'El viaje ya salió o terminó'; end if;
  with sel as (
    select id, row_number() over (order by fecha_recepcion, created_at) rn
    from guias
    where id = any (p_guias) and recinto_id = v.recinto_id and estado = 'enviada_a_logistica'
      and fecha_recepcion between v.fecha_viaje - 2 and v.fecha_viaje),
  base as (select coalesce(max(orden_parada), 0) m from guias where viaje_id = p_viaje)
  update guias g set viaje_id = p_viaje, estado = 'asignada', orden_parada = base.m + sel.rn
  from sel, base where g.id = sel.id;
  get diagnostics n = row_count;
  return n;
end $$;

create function public.asignar_chofer(p_viaje uuid, p_chofer uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v viajes;
begin
  if mi_rol() is null or mi_rol() not in ('logistica', 'admin', 'superadmin') then raise exception 'Sin permiso'; end if;
  select * into v from viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if mi_rol() <> 'superadmin' and v.recinto_id is distinct from mi_recinto() then
    raise exception 'Sin permiso'; end if;
  if v.estado <> 'programado' then raise exception 'El viaje ya salió o terminó'; end if;
  update viajes set chofer_id = p_chofer where id = p_viaje;  -- el trigger valida al chófer
end $$;

create function public.marcar_en_ruta(p_viaje uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v viajes;
begin
  if mi_rol() is null or mi_rol() not in ('logistica', 'admin', 'superadmin') then raise exception 'Sin permiso'; end if;
  select * into v from viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if mi_rol() <> 'superadmin' and v.recinto_id is distinct from mi_recinto() then
    raise exception 'Sin permiso'; end if;
  if v.estado <> 'programado' then raise exception 'El viaje ya salió o terminó'; end if;
  if v.chofer_id is null then raise exception 'Asigna un chófer primero'; end if;
  if not exists (select 1 from guias where viaje_id = p_viaje) then
    raise exception 'El viaje no tiene guías'; end if;
  update viajes set estado = 'en_ruta', salida_at = now() where id = p_viaje;
  update guias set estado = 'en_ruta' where viaje_id = p_viaje and estado = 'asignada';
end $$;

create function public.confirmar_entrega(p_guia uuid) returns void
language plpgsql security definer set search_path = public as $$
declare g guias;
begin
  if mi_rol() is distinct from 'chofer' then raise exception 'Solo el chófer confirma entregas'; end if;
  select gu.* into g from guias gu join viajes v on v.id = gu.viaje_id
  where gu.id = p_guia and v.chofer_id = auth.uid() and v.estado = 'en_ruta' and gu.estado = 'en_ruta';
  if not found then raise exception 'Guía no disponible para entrega'; end if;
  update guias set estado = 'entregada', entregada_at = now() where id = p_guia;
  if not exists (select 1 from guias where viaje_id = g.viaje_id and estado <> 'entregada') then
    update viajes set estado = 'finalizado' where id = g.viaje_id;
  end if;
end $$;

revoke execute on function public.guias_disponibles(uuid), public.agregar_guias_a_viaje(uuid, uuid[]),
  public.asignar_chofer(uuid, uuid), public.marcar_en_ruta(uuid), public.confirmar_entrega(uuid) from public, anon;
grant execute on function public.guias_disponibles(uuid), public.agregar_guias_a_viaje(uuid, uuid[]),
  public.asignar_chofer(uuid, uuid), public.marcar_en_ruta(uuid), public.confirmar_entrega(uuid) to authenticated;

-- ------------------------------------------------------------
-- 6) Vistas (respetan la RLS de quien consulta: security_invoker)
-- ------------------------------------------------------------
create view public.paradas_chofer with (security_invoker = true) as
  select g.viaje_id, g.orden_parada, g.id as guia_id, g.numero, g.destinatario,
         g.direccion_entrega, g.lat, g.lng, g.estado
  from public.guias g
  where g.viaje_id is not null;

create view public.resumen_cliente with (security_invoker = true) as
  select g.cliente_id,
         count(*)::integer as total,
         count(*) filter (where g.estado = 'en_ruta')::integer as en_ruta,
         count(*) filter (where g.estado = 'entregada')::integer as entregadas
  from public.guias g
  where g.cliente_id is not null
  group by g.cliente_id;

-- ------------------------------------------------------------
-- 7) Seguridad por fila (RLS). Las migraciones 010, 012 y 013 agregan las políticas de
--    cliente, chófer, ubicaciones, solicitudes e historial de posiciones.
-- ------------------------------------------------------------
alter table public.recintos enable row level security;
alter table public.perfiles enable row level security;
alter table public.viajes enable row level security;
alter table public.guias enable row level security;
alter table public.historial enable row level security;
alter table public.pagos enable row level security;
alter table public.ubicaciones enable row level security;

-- Recintos: el personal ve el suyo; solo el superadmin crea y edita (no se borran, se desactivan)
create policy recintos_select on public.recintos for select to authenticated
  using (public.mi_rol() = 'superadmin' or id = public.mi_recinto());
create policy recintos_insert on public.recintos for insert to authenticated
  with check (public.mi_rol() = 'superadmin');
create policy recintos_update on public.recintos for update to authenticated
  using (public.mi_rol() = 'superadmin') with check (public.mi_rol() = 'superadmin');

-- Perfiles: cada uno el suyo; el personal, los de su recinto; recepción y admin buscan
-- clientes para asignarles guías. El trigger de la migración 009 limita qué columnas cambian.
create policy perfiles_select on public.perfiles for select to authenticated
  using (
    id = auth.uid()
    or public.mi_rol() = 'superadmin'
    or (public.mi_rol() in ('admin', 'logistica', 'recepcion') and recinto_id = public.mi_recinto())
    or (public.mi_rol() in ('admin', 'recepcion') and rol = 'cliente')
  );
create policy perfiles_update on public.perfiles for update to authenticated
  using (id = auth.uid() or public.mi_rol() = 'superadmin'
         or (public.mi_rol() = 'admin' and recinto_id = public.mi_recinto()))
  with check (id = auth.uid() or public.mi_rol() = 'superadmin'
              or (public.mi_rol() = 'admin' and recinto_id = public.mi_recinto()));
create policy perfiles_delete on public.perfiles for delete to authenticated
  using (public.mi_rol() = 'superadmin');
-- Sin política INSERT: los perfiles los crean handle_new_user, la Edge Function (service_role)
-- o la RPC reparar_mi_perfil (migración 011).

-- Viajes: logística y admin de su recinto (la 010 agrega chófer y cliente)
create policy viajes_personal_select on public.viajes for select to authenticated
  using (public.mi_rol() = 'superadmin'
         or (public.mi_rol() in ('admin', 'logistica') and recinto_id = public.mi_recinto()));
create policy viajes_personal_insert on public.viajes for insert to authenticated
  with check (public.mi_rol() = 'superadmin'
              or (public.mi_rol() in ('admin', 'logistica') and recinto_id = public.mi_recinto()));
create policy viajes_personal_update on public.viajes for update to authenticated
  using (public.mi_rol() = 'superadmin'
         or (public.mi_rol() in ('admin', 'logistica') and recinto_id = public.mi_recinto()))
  with check (public.mi_rol() = 'superadmin'
              or (public.mi_rol() in ('admin', 'logistica') and recinto_id = public.mi_recinto()));
create policy viajes_personal_delete on public.viajes for delete to authenticated
  using (estado = 'programado'
         and (public.mi_rol() = 'superadmin'
              or (public.mi_rol() = 'admin' and recinto_id = public.mi_recinto())));

-- Guías: personal de su recinto (la 010 agrega cliente dueño y chófer del viaje).
-- Recepción y admin editan solo mientras la guía no tiene viaje; el resto pasa por RPC.
create policy guias_personal_select on public.guias for select to authenticated
  using (public.mi_rol() = 'superadmin'
         or (public.mi_rol() in ('admin', 'recepcion', 'logistica') and recinto_id = public.mi_recinto()));
create policy guias_insert on public.guias for insert to authenticated
  with check (public.mi_rol() = 'superadmin'
              or (public.mi_rol() in ('admin', 'recepcion') and recinto_id = public.mi_recinto()));
create policy guias_update on public.guias for update to authenticated
  using (public.mi_rol() = 'superadmin'
         or (public.mi_rol() in ('admin', 'recepcion') and recinto_id = public.mi_recinto() and viaje_id is null))
  with check (public.mi_rol() = 'superadmin'
              or (public.mi_rol() in ('admin', 'recepcion') and recinto_id = public.mi_recinto()));
create policy guias_delete on public.guias for delete to authenticated
  using (viaje_id is null
         and (public.mi_rol() = 'superadmin'
              or (public.mi_rol() = 'admin' and recinto_id = public.mi_recinto())));

-- Historial de estados: lo escribe el trigger; se lee si se puede ver la guía
create policy historial_select on public.historial for select to authenticated
  using (public.puede_ver_guia(guia_id));

-- Pagos: recepción y admin de su recinto (el trigger 009 fija cobrado_por y limita cambios)
create policy pagos_select on public.pagos for select to authenticated
  using (public.mi_rol() = 'superadmin'
         or (public.mi_rol() in ('admin', 'recepcion')
             and exists (select 1 from public.guias g where g.id = guia_id and g.recinto_id = public.mi_recinto())));
create policy pagos_insert on public.pagos for insert to authenticated
  with check (public.mi_rol() = 'superadmin'
              or (public.mi_rol() in ('admin', 'recepcion')
                  and exists (select 1 from public.guias g where g.id = guia_id and g.recinto_id = public.mi_recinto())));
create policy pagos_admin_update on public.pagos for update to authenticated
  using (public.mi_rol() = 'superadmin'
         or (public.mi_rol() = 'admin'
             and exists (select 1 from public.guias g where g.id = guia_id and g.recinto_id = public.mi_recinto())))
  with check (public.mi_rol() = 'superadmin'
              or (public.mi_rol() = 'admin'
                  and exists (select 1 from public.guias g where g.id = guia_id and g.recinto_id = public.mi_recinto())));
create policy pagos_admin_delete on public.pagos for delete to authenticated
  using (public.mi_rol() = 'superadmin'
         or (public.mi_rol() = 'admin'
             and exists (select 1 from public.guias g where g.id = guia_id and g.recinto_id = public.mi_recinto())));

-- Ubicaciones: sin políticas aquí; la migración 010 crea lectura (puede_ver_ubicacion)
-- y escritura (solo el propio chófer).

-- Permisos de tabla para la app (RLS decide las filas). anon no recibe nada: ver el
-- endurecimiento final de 01_INSTALACION_COMPLETA.sql.
grant select, insert, update, delete on public.recintos, public.perfiles, public.viajes, public.guias,
  public.pagos, public.ubicaciones to authenticated;
grant select on public.historial, public.paradas_chofer, public.resumen_cliente to authenticated;

-- ============================================================
-- 002_rastreo_cliente.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 002: rastreo del cliente
-- Ejecutar DESPUÉS de aguila_envios_supabase_v2.sql (Supabase > SQL Editor).
-- No cambia tablas, columnas ni políticas RLS. Solo agrega la función rastrear_guia.
--
-- Motivo: el cliente no puede leer `viajes` (RLS), así que no sabría qué chófer
-- lleva su guía. Esta función devuelve el chófer SOLO mientras la guía y su viaje
-- están en ruta; la posición sigue saliendo de `ubicaciones` por RLS.
-- ============================================================

drop function if exists public.rastrear_guia(text, date);

create function public.rastrear_guia(p_numero text, p_fecha date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  g guias;
  v_chofer uuid;
  v_nombre text;
begin
  if mi_rol() is distinct from 'cliente' then
    raise exception 'Solo clientes pueden rastrear guías';
  end if;

  select * into g from guias
  where numero = upper(btrim(p_numero)) and fecha_recepcion = p_fecha;

  if not found or (g.cliente_id is not null and g.cliente_id <> auth.uid()) then
    raise exception 'Guía no encontrada para esa fecha';
  end if;

  -- Primera búsqueda: la guía queda vinculada a la cuenta (igual que vincular_guia)
  if g.cliente_id is null then
    update guias set cliente_id = auth.uid() where id = g.id;
  end if;

  -- El chófer solo se expone mientras la guía y su viaje están en ruta
  select v.chofer_id, p.nombres || coalesce(' ' || p.apellidos, '')
    into v_chofer, v_nombre
  from viajes v
  left join perfiles p on p.id = v.chofer_id
  where v.id = g.viaje_id and v.estado = 'en_ruta' and g.estado = 'en_ruta';

  return jsonb_build_object(
    'id', g.id,
    'numero', g.numero,
    'estado', g.estado,
    'destinatario', g.destinatario,
    'direccion_entrega', g.direccion_entrega,
    'fecha_recepcion', g.fecha_recepcion,
    'entregada_at', g.entregada_at,
    'chofer_id', v_chofer,
    'chofer_nombre', v_nombre
  );
end $$;

revoke execute on function public.rastrear_guia(text, date) from public, anon;
grant execute on function public.rastrear_guia(text, date) to authenticated;

-- ============================================================
-- 003_reordenar_paradas.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 003: reordenar paradas de un viaje
-- Ejecutar DESPUÉS de aguila_envios_supabase_v2.sql y 002_rastreo_cliente.sql
-- (Supabase > SQL Editor). No cambia tablas, columnas ni políticas RLS.
--
-- Motivo: la política guias_update solo deja editar guías a recepción/admin y
-- solo mientras no tienen viaje. Logística no puede cambiar orden_parada con un
-- UPDATE directo, así que "ordenar paradas" necesita esta función. Sigue las
-- mismas reglas que agregar_guias_a_viaje: rol, recinto y viaje aún programado.
-- ============================================================

drop function if exists public.reordenar_paradas(uuid, uuid[]);

-- p_guias: TODAS las guías del viaje, en el orden nuevo (la primera será la parada 1)
create function public.reordenar_paradas(p_viaje uuid, p_guias uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare
  v viajes;
  n integer;
begin
  -- "is null" primero: una cuenta desactivada no tiene rol y no debe pasar
  if mi_rol() is null or mi_rol() not in ('logistica', 'admin', 'superadmin') then
    raise exception 'Sin permiso';
  end if;
  select * into v from viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if mi_rol() <> 'superadmin' and v.recinto_id is distinct from mi_recinto() then
    raise exception 'Sin permiso';
  end if;
  if v.estado <> 'programado' then raise exception 'El viaje ya salió o terminó'; end if;

  -- La lista debe contener exactamente las guías del viaje, sin repetir ni faltar
  select count(*) into n from guias where viaje_id = p_viaje;
  if n <> coalesce(array_length(p_guias, 1), 0)
     or n <> (select count(distinct g.id) from guias g
              where g.viaje_id = p_viaje and g.id = any (p_guias)) then
    raise exception 'La lista de paradas no coincide con las guías del viaje';
  end if;

  update guias g set orden_parada = t.orden
  from unnest(p_guias) with ordinality as t(id, orden)
  where g.id = t.id and g.viaje_id = p_viaje;
end $$;

revoke execute on function public.reordenar_paradas(uuid, uuid[]) from public, anon;
grant execute on function public.reordenar_paradas(uuid, uuid[]) to authenticated;

-- ============================================================
-- 004_cuentas_inactivas.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 004 (OPCIONAL, recomendada): cuentas desactivadas
-- La app funciona sin esta migración. Corrige un hueco de seguridad del esquema v2.
--
-- Problema: mi_rol() devuelve NULL cuando la cuenta está desactivada (activo = false).
-- En SQL, "NULL not in (...)" y "NULL <> 'chofer'" dan NULL, y un IF con NULL no entra.
-- Resultado: una cuenta desactivada que conserve su sesión puede seguir llamando a
-- agregar_guias_a_viaje, asignar_chofer y marcar_en_ruta (de cualquier recinto), y un
-- chófer desactivado puede seguir confirmando entregas de su viaje.
--
-- Cambio: solo la primera comprobación de cada función ("mi_rol() is null or ...").
-- El resto del cuerpo es idéntico al de aguila_envios_supabase_v2.sql.
-- "create or replace" conserva los permisos (grant/revoke) ya definidos.
-- ============================================================

create or replace function public.agregar_guias_a_viaje(p_viaje uuid, p_guias uuid[]) returns integer
language plpgsql security definer set search_path = public as $$
declare v viajes; n integer;
begin
  if mi_rol() is null or mi_rol() not in ('logistica', 'admin', 'superadmin') then raise exception 'Sin permiso'; end if;
  select * into v from viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if mi_rol() <> 'superadmin' and v.recinto_id is distinct from mi_recinto() then
    raise exception 'Sin permiso'; end if;
  if v.estado <> 'programado' then raise exception 'El viaje ya salió o terminó'; end if;
  with sel as (
    select id, row_number() over (order by fecha_recepcion, created_at) rn
    from guias
    where id = any (p_guias) and recinto_id = v.recinto_id and estado = 'enviada_a_logistica'
      and fecha_recepcion between v.fecha_viaje - 2 and v.fecha_viaje),
  base as (select coalesce(max(orden_parada), 0) m from guias where viaje_id = p_viaje)
  update guias g set viaje_id = p_viaje, estado = 'asignada', orden_parada = base.m + sel.rn
  from sel, base where g.id = sel.id;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.asignar_chofer(p_viaje uuid, p_chofer uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v viajes;
begin
  if mi_rol() is null or mi_rol() not in ('logistica', 'admin', 'superadmin') then raise exception 'Sin permiso'; end if;
  select * into v from viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if mi_rol() <> 'superadmin' and v.recinto_id is distinct from mi_recinto() then
    raise exception 'Sin permiso'; end if;
  if v.estado <> 'programado' then raise exception 'El viaje ya salió o terminó'; end if;
  update viajes set chofer_id = p_chofer where id = p_viaje;  -- el trigger valida al chófer
end $$;

create or replace function public.marcar_en_ruta(p_viaje uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v viajes;
begin
  if mi_rol() is null or mi_rol() not in ('logistica', 'admin', 'superadmin') then raise exception 'Sin permiso'; end if;
  select * into v from viajes where id = p_viaje;
  if not found then raise exception 'Viaje no encontrado'; end if;
  if mi_rol() <> 'superadmin' and v.recinto_id is distinct from mi_recinto() then
    raise exception 'Sin permiso'; end if;
  if v.estado <> 'programado' then raise exception 'El viaje ya salió o terminó'; end if;
  if v.chofer_id is null then raise exception 'Asigna un chófer primero'; end if;
  if not exists (select 1 from guias where viaje_id = p_viaje) then
    raise exception 'El viaje no tiene guías'; end if;
  update viajes set estado = 'en_ruta', salida_at = now() where id = p_viaje;
  update guias set estado = 'en_ruta' where viaje_id = p_viaje and estado = 'asignada';
end $$;

create or replace function public.confirmar_entrega(p_guia uuid) returns void
language plpgsql security definer set search_path = public as $$
declare g guias;
begin
  if mi_rol() is distinct from 'chofer' then raise exception 'Solo el chófer confirma entregas'; end if;
  select gu.* into g from guias gu join viajes v on v.id = gu.viaje_id
  where gu.id = p_guia and v.chofer_id = auth.uid() and v.estado = 'en_ruta' and gu.estado = 'en_ruta';
  if not found then raise exception 'Guía no disponible para entrega'; end if;
  update guias set estado = 'entregada', entregada_at = now() where id = p_guia;
  if not exists (select 1 from guias where viaje_id = g.viaje_id and estado <> 'entregada') then
    update viajes set estado = 'finalizado' where id = g.viaje_id;
  end if;
end $$;

-- ============================================================
-- 005_auditoria_y_limites.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 005: auditoría y límites de acciones
-- Ejecutar DESPUÉS de aguila_envios_supabase_v2.sql (Supabase > SQL Editor).
-- Es aditiva: no modifica tablas ni políticas existentes.
--
-- 1) `auditoria`: bitácora de cambios administrativos. La escriben triggers
--    (security definer); desde el cliente solo el superadmin puede leerla.
-- 2) `limites_acciones`: conteo de acciones sensibles por cuenta, usado por la
--    Edge Function crear-usuario para limitar altas por hora.
--
-- Nota: la Edge Function funciona aunque esta migración no esté aplicada
-- (detecta la tabla ausente y omite el límite y la bitácora).
-- ============================================================

-- ------------------------------------------------------------
-- 1) Bitácora
-- ------------------------------------------------------------
create table if not exists public.auditoria (
  id         bigint generated always as identity primary key,
  actor_id   uuid,
  actor_rol  text,
  accion     text not null,
  entidad    text not null,
  entidad_id text,
  datos      jsonb,
  creado_en  timestamptz not null default now()
);

create index if not exists auditoria_creado_en_idx on public.auditoria (creado_en desc);
create index if not exists auditoria_entidad_idx on public.auditoria (entidad, entidad_id);

alter table public.auditoria enable row level security;

drop policy if exists "auditoria_lectura_superadmin" on public.auditoria;
create policy "auditoria_lectura_superadmin"
  on public.auditoria
  for select
  to authenticated
  using (public.mi_rol() = 'superadmin');

-- Solo lectura para la app; la inserción la hacen los triggers y la Edge Function
-- con la clave de servicio (que no pasa por RLS).
revoke all on public.auditoria from anon, authenticated;
grant select on public.auditoria to authenticated;

-- Función común de los triggers. Guarda solo los campos relevantes (no PII completa).
-- IMPORTANTE: en INSERT no existe OLD y en DELETE no existe NEW. Acceder al registro
-- que no existe lanza "record is not assigned yet" y haría fallar el INSERT del perfil
-- (es decir, rompería todos los registros). Por eso cada operación se trata aparte.
create or replace function public.registrar_auditoria() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_accion text := lower(tg_table_name) || '_' || lower(tg_op);
  v_entidad_id text;
  v_datos jsonb;
  v_antes jsonb;
  v_despues jsonb;
begin
  if tg_table_name = 'perfiles' then
    -- El IF del UPDATE va anidado: en INSERT no existe OLD y no se debe evaluar
    -- old.rol (PostgreSQL no garantiza el cortocircuito de AND).
    if tg_op = 'UPDATE' then
      if old.rol is not distinct from new.rol
         and old.recinto_id is not distinct from new.recinto_id
         and old.activo is not distinct from new.activo then
        return new;  -- nada relevante cambió
      end if;
    end if;

    if tg_op in ('UPDATE', 'DELETE') then
      v_antes := jsonb_build_object('rol', old.rol, 'recinto_id', old.recinto_id, 'activo', old.activo);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
      v_despues := jsonb_build_object('rol', new.rol, 'recinto_id', new.recinto_id, 'activo', new.activo);
    end if;
    v_datos := jsonb_build_object('antes', v_antes, 'despues', v_despues);
    v_entidad_id := case when tg_op = 'DELETE' then old.id::text else new.id::text end;
  elsif tg_table_name = 'recintos' then
    if tg_op in ('UPDATE', 'DELETE') then
      v_antes := jsonb_build_object('nombre', old.nombre, 'departamento', old.departamento, 'activo', old.activo);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
      v_despues := jsonb_build_object('nombre', new.nombre, 'departamento', new.departamento, 'activo', new.activo);
    end if;
    v_datos := jsonb_build_object('antes', v_antes, 'despues', v_despues);
    v_entidad_id := case when tg_op = 'DELETE' then old.id::text else new.id::text end;
  elsif tg_table_name = 'pagos' then
    if tg_op in ('UPDATE', 'DELETE') then
      v_antes := jsonb_build_object('guia_id', old.guia_id, 'monto', old.monto, 'metodo', old.metodo);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
      v_despues := jsonb_build_object('guia_id', new.guia_id, 'monto', new.monto, 'metodo', new.metodo);
    end if;
    v_datos := jsonb_build_object('antes', v_antes, 'despues', v_despues);
    v_entidad_id := case when tg_op = 'DELETE' then old.guia_id::text else new.guia_id::text end;
  end if;

  insert into public.auditoria (actor_id, actor_rol, accion, entidad, entidad_id, datos)
  values (auth.uid(), public.mi_rol()::text, v_accion, tg_table_name, v_entidad_id, v_datos);

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end $$;

drop trigger if exists auditoria_perfiles on public.perfiles;
create trigger auditoria_perfiles
  after insert or update or delete on public.perfiles
  for each row execute function public.registrar_auditoria();

drop trigger if exists auditoria_recintos on public.recintos;
create trigger auditoria_recintos
  after insert or update or delete on public.recintos
  for each row execute function public.registrar_auditoria();

drop trigger if exists auditoria_pagos on public.pagos;
create trigger auditoria_pagos
  after insert or update or delete on public.pagos
  for each row execute function public.registrar_auditoria();

-- ------------------------------------------------------------
-- 2) Límite de acciones por cuenta
-- ------------------------------------------------------------
create table if not exists public.limites_acciones (
  id        bigint generated always as identity primary key,
  actor_id  uuid not null,
  accion    text not null,
  creado_en timestamptz not null default now()
);

create index if not exists limites_acciones_busqueda_idx
  on public.limites_acciones (actor_id, accion, creado_en desc);

alter table public.limites_acciones enable row level security;

-- Sin políticas: ningún rol del cliente puede leer ni escribir.
-- La Edge Function usa la clave de servicio, que omite RLS.
revoke all on public.limites_acciones from anon, authenticated;

-- ============================================================
-- 006_codigo_rastreo.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 006: código aleatorio de rastreo
-- Ejecutar DESPUÉS de aguila_envios_supabase_v2.sql (Supabase > SQL Editor).
-- Es aditiva: agrega una columna, un índice único y una función nueva.
--
-- Motivación (auditoría 16): rastrear_guia permite enumerar números AE-000000
-- y vincula automáticamente la guía a la cuenta que la consulta. Eso permite
-- "robar" guías ajenas. El código de 12 caracteres hexadecimales (48 bits) no
-- es enumerable y rastrear_guia_codigo NO vincula la guía al consultarla.
-- Se mantiene rastrear_guia por compatibilidad; la app debe preferir el código.
-- ============================================================

alter table public.guias
  add column if not exists codigo_rastreo text;

-- Rellena las guías existentes con un código aleatorio
update public.guias
set codigo_rastreo = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
where codigo_rastreo is null;

alter table public.guias
  alter column codigo_rastreo set default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

alter table public.guias
  alter column codigo_rastreo set not null;

create unique index if not exists guias_codigo_rastreo_key
  on public.guias (codigo_rastreo);

alter table public.guias
  drop constraint if exists guias_codigo_rastreo_formato;
alter table public.guias
  add constraint guias_codigo_rastreo_formato
  check (codigo_rastreo ~ '^[A-F0-9]{12}$');

-- Rastreo por código: devuelve el mismo resumen que rastrear_guia, sin vincular la guía.
drop function if exists public.rastrear_guia_codigo(text);

create function public.rastrear_guia_codigo(p_codigo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  g guias;
  v_chofer uuid;
  v_nombre text;
begin
  if mi_rol() is distinct from 'cliente' then
    raise exception 'Solo clientes pueden rastrear guías';
  end if;

  select * into g from guias where codigo_rastreo = upper(btrim(p_codigo));

  -- Mismo mensaje para "no existe" y "es de otra cuenta": no se filtra nada.
  if not found or (g.cliente_id is not null and g.cliente_id <> auth.uid()) then
    raise exception 'Código de rastreo no encontrado';
  end if;

  -- A diferencia de rastrear_guia, aquí NO se actualiza cliente_id.

  select v.chofer_id, p.nombres || coalesce(' ' || p.apellidos, '')
    into v_chofer, v_nombre
  from viajes v
  left join perfiles p on p.id = v.chofer_id
  where v.id = g.viaje_id and v.estado = 'en_ruta' and g.estado = 'en_ruta';

  return jsonb_build_object(
    'id', g.id,
    'numero', g.numero,
    'codigo_rastreo', g.codigo_rastreo,
    'estado', g.estado,
    'destinatario', g.destinatario,
    'direccion_entrega', g.direccion_entrega,
    'fecha_recepcion', g.fecha_recepcion,
    'entregada_at', g.entregada_at,
    'chofer_id', v_chofer,
    'chofer_nombre', v_nombre
  );
end $$;

revoke execute on function public.rastrear_guia_codigo(text) from public, anon;
grant execute on function public.rastrear_guia_codigo(text) to authenticated;

-- Vínculo seguro: el cliente agrega una guía a "Mis envíos" con el código secreto,
-- no con el número correlativo. Evita que alguien reclame guías ajenas adivinando AE-000000.
drop function if exists public.vincular_guia_codigo(text);

create function public.vincular_guia_codigo(p_codigo text) returns void
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if mi_rol() is distinct from 'cliente' then
    raise exception 'Solo clientes pueden vincular guías';
  end if;

  -- Bandera de transacción que autoriza el cambio de dueño en el trigger de guias (migración 007)
  perform set_config('ae.vinculando_guia', 'on', true);

  update guias
  set cliente_id = auth.uid()
  where codigo_rastreo = upper(btrim(p_codigo))
    and (cliente_id is null or cliente_id = auth.uid());
  get diagnostics n = row_count;

  perform set_config('ae.vinculando_guia', 'off', true);

  if n = 0 then
    raise exception 'Código no encontrado o ya vinculado a otra cuenta';
  end if;
end $$;

revoke execute on function public.vincular_guia_codigo(text) from public, anon;
grant execute on function public.vincular_guia_codigo(text) to authenticated;

-- ============================================================
-- 007_endurecer_rastreo.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 007: cierre del secuestro de guías
-- Ejecutar DESPUÉS de 006_codigo_rastreo.sql.
--
-- Cierra el hallazgo crítico del análisis senior:
--   1) `rastrear_guia` ya NO vincula la guía a quien la consulta.
--   2) Si la guía no pertenece al cliente, `rastrear_guia` solo devuelve el estado:
--      nunca destinatario, dirección ni chófer (evita enumerar PII con AE-000000 + fecha).
--   3) `vincular_guia` (solo número correlativo) queda revocada: el vínculo seguro es
--      `vincular_guia_codigo` (código aleatorio de 12 caracteres).
--   4) Un trigger impide que un cliente cree, modifique o borre guías directamente por
--      PostgREST; la única excepción es la RPC segura por código.
-- ============================================================

-- ------------------------------------------------------------
-- 0) Contexto de servidor (lo usan 007, 009 y los triggers de 010)
--
-- No sirve `auth.uid() is null`: también es nulo para `anon`. Hay que distinguir:
--   - API con clave secreta (service_role): Edge Functions y tareas administrativas.
--   - SQL Editor / psql / migraciones: no hay solicitud PostgREST.
--   - `anon`: sí hay solicitud PostgREST, pero sin usuario. Nunca cuenta como servidor.
--
-- Es SECURITY INVOKER a propósito: solo lee los GUC que PostgREST deja en la sesión,
-- así que funciona igual dentro de funciones SECURITY DEFINER (que es donde se usa).
-- ------------------------------------------------------------
create or replace function public.contexto_servidor() returns boolean
language sql stable security invoker set search_path = public, pg_temp as $$
  select
    -- Clave secreta de la API (Edge Functions, scripts con service_role)
    coalesce(auth.role(), '') = 'service_role'
    or coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role'
    or coalesce(
         nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role',
         ''
       ) = 'service_role'
    -- SQL Editor, psql, migraciones y el trigger de auth.users (GoTrue no usa PostgREST)
    or (
      coalesce(current_setting('request.method', true), '') = ''
      and coalesce(auth.role(), '') = ''
      and auth.uid() is null
    );
$$;

comment on function public.contexto_servidor() is
  'true solo para service_role, SQL Editor/psql o conexiones internas. anon y authenticated devuelven false.';

revoke execute on function public.contexto_servidor() from public, anon;
grant execute on function public.contexto_servidor() to authenticated, service_role;

-- ------------------------------------------------------------
-- 1) Rastreo por número + fecha: sin auto-vínculo y sin PII ajena
-- ------------------------------------------------------------
create or replace function public.rastrear_guia(p_numero text, p_fecha date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  g guias;
  v_chofer uuid;
  v_nombre text;
  v_propia boolean;
begin
  if mi_rol() is distinct from 'cliente' then
    raise exception 'Solo clientes pueden rastrear guías';
  end if;

  select * into g from guias
  where numero = upper(btrim(p_numero)) and fecha_recepcion = p_fecha;

  -- Guía inexistente o ya vinculada a otra cuenta: mismo mensaje, sin filtrar información
  if not found or (g.cliente_id is not null and g.cliente_id <> auth.uid()) then
    raise exception 'Guía no encontrada para esa fecha';
  end if;

  -- Solo el dueño ve el detalle completo. Una guía sin dueño devuelve únicamente el estado.
  v_propia := coalesce(g.cliente_id = auth.uid(), false);

  if v_propia then
    select v.chofer_id, p.nombres || coalesce(' ' || p.apellidos, '')
      into v_chofer, v_nombre
    from viajes v
    left join perfiles p on p.id = v.chofer_id
    where v.id = g.viaje_id and v.estado = 'en_ruta' and g.estado = 'en_ruta';
  end if;

  return jsonb_build_object(
    'id',                case when v_propia then g.id else null end,
    'numero',            g.numero,
    'estado',            g.estado,
    'destinatario',      case when v_propia then g.destinatario else null end,
    'direccion_entrega', case when v_propia then g.direccion_entrega else null end,
    'fecha_recepcion',   g.fecha_recepcion,
    'entregada_at',      g.entregada_at,
    'chofer_id',         v_chofer,
    'chofer_nombre',     v_nombre
  );
end $$;

revoke execute on function public.rastrear_guia(text, date) from public, anon;
grant execute on function public.rastrear_guia(text, date) to authenticated;

-- ------------------------------------------------------------
-- 2) Retirar el vínculo por número correlativo (todas sus sobrecargas)
-- ------------------------------------------------------------
do $$
declare
  r record;
begin
  for r in
    select
      p.proname as nombre,
      pg_get_function_identity_arguments(p.oid) as argumentos
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'vincular_guia'
  loop
    execute format(
      'revoke execute on function public.%I(%s) from public, anon, authenticated',
      r.nombre, r.argumentos
    );
  end loop;
end $$;

-- ------------------------------------------------------------
-- 3) Vínculo seguro por código: autoriza el cambio con una bandera de transacción
-- ------------------------------------------------------------
create or replace function public.vincular_guia_codigo(p_codigo text) returns void
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if mi_rol() is distinct from 'cliente' then
    raise exception 'Solo clientes pueden vincular guías';
  end if;

  perform set_config('ae.vinculando_guia', 'on', true);

  update guias
  set cliente_id = auth.uid()
  where codigo_rastreo = upper(btrim(p_codigo))
    and (cliente_id is null or cliente_id = auth.uid());
  get diagnostics n = row_count;

  perform set_config('ae.vinculando_guia', 'off', true);

  if n = 0 then
    raise exception 'Código no encontrado o ya vinculado a otra cuenta';
  end if;
end $$;

revoke execute on function public.vincular_guia_codigo(text) from public, anon;
grant execute on function public.vincular_guia_codigo(text) to authenticated;

-- ------------------------------------------------------------
-- 4) Trigger anti-suplantación
--    - Los clientes no pueden crear, modificar ni borrar guías directamente.
--    - La RPC anterior pone ae.vinculando_guia = 'on' solo dentro de su transacción,
--      y únicamente se acepta si el único campo que cambió es cliente_id = auth.uid().
--    - El personal conserva sus permisos; RLS sigue limitando las filas que ve/edita.
--    - contexto_servidor() cubre service_role y el SQL Editor.
-- ------------------------------------------------------------
create or replace function public.proteger_guia_cliente() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if v_rol in ('superadmin', 'admin', 'recepcion', 'logistica') then
      return new;
    end if;
    raise exception 'No tienes permiso para crear guías';
  end if;

  if tg_op = 'DELETE' then
    if v_rol in ('superadmin', 'admin') then
      return old;
    end if;
    raise exception 'No tienes permiso para eliminar guías';
  end if;

  -- UPDATE: única vía permitida a un cliente (vincular_guia_codigo).
  -- Se exige que cliente_id pase a ser el propio usuario y que NINGÚN campo
  -- sensible cambie; así una RPC futura no puede reutilizar la bandera para
  -- alterar el dueño, el precio, el estado, la dirección ni el viaje.
  if coalesce(current_setting('ae.vinculando_guia', true), 'off') = 'on'
     and new.cliente_id is not distinct from auth.uid()
     and new.id is not distinct from old.id
     and new.numero is not distinct from old.numero
     and new.recinto_id is not distinct from old.recinto_id
     and new.remitente is not distinct from old.remitente
     and new.destinatario is not distinct from old.destinatario
     and new.telefono_destinatario is not distinct from old.telefono_destinatario
     and new.direccion_entrega is not distinct from old.direccion_entrega
     and new.lat is not distinct from old.lat
     and new.lng is not distinct from old.lng
     and new.cantidad_paquetes is not distinct from old.cantidad_paquetes
     and new.peso_kg is not distinct from old.peso_kg
     and new.costo is not distinct from old.costo
     and new.pagada is not distinct from old.pagada
     and new.estado is not distinct from old.estado
     and new.fecha_recepcion is not distinct from old.fecha_recepcion
     and new.viaje_id is not distinct from old.viaje_id
     and new.orden_parada is not distinct from old.orden_parada
     and new.entregada_at is not distinct from old.entregada_at
     and new.codigo_rastreo is not distinct from old.codigo_rastreo
     and new.created_at is not distinct from old.created_at then
    return new;
  end if;

  if v_rol in ('superadmin', 'admin', 'recepcion', 'logistica', 'chofer') then
    return new;
  end if;

  raise exception 'No tienes permiso para modificar guías';
end $$;

drop trigger if exists proteger_guia_cliente on public.guias;
create trigger proteger_guia_cliente
  before insert or update or delete on public.guias
  for each row execute function public.proteger_guia_cliente();

-- ------------------------------------------------------------
-- 5) Comprobación rápida (opcional, solo lectura)
-- ------------------------------------------------------------
-- select proname, proacl from pg_proc p
--   join pg_namespace n on n.oid = p.pronamespace
--   where n.nspname = 'public'
--     and p.proname in ('rastrear_guia', 'rastrear_guia_codigo', 'vincular_guia', 'vincular_guia_codigo');
-- select tgname, tgenabled from pg_trigger where tgname = 'proteger_guia_cliente';

-- ============================================================
-- 008_reparar_perfiles.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 008: reparar perfiles huérfanos
-- Ejecutar DESPUÉS de 007_endurecer_rastreo.sql. Es idempotente.
--
-- Problema: si el trigger handle_new_user no existe, falló o se deshabilitó, una
-- cuenta puede existir en auth.users sin fila en public.perfiles. Al iniciar sesión,
-- useAuth la trata como "sin perfil" y la expulsa. Este script crea el perfil que
-- falta con los datos que haya en user_metadata (full_name, apellidos, telefono).
--
-- No crea ni reemplaza el trigger handle_new_user: si no existe, restáuralo desde
-- aguila_envios_supabase_v2.sql. La app también sincroniza apellidos/teléfono en el
-- primer inicio de sesión (src/hooks/useAuth.tsx).
-- ============================================================

with base as (
  select
    u.id,
    btrim(regexp_replace(
      regexp_replace(coalesce(u.raw_user_meta_data->>'full_name', ''), '[^A-Za-zÁÉÍÓÚÜÑáéíóúüñ ]', '', 'g'),
      ' {2,}', ' ', 'g'
    )) as nombres,
    btrim(regexp_replace(
      regexp_replace(coalesce(u.raw_user_meta_data->>'apellidos', ''), '[^A-Za-zÁÉÍÓÚÜÑáéíóúüñ ]', '', 'g'),
      ' {2,}', ' ', 'g'
    )) as apellidos,
    regexp_replace(coalesce(u.raw_user_meta_data->>'telefono', ''), '\D', '', 'g') as telefono
  from auth.users u
  left join public.perfiles p on p.id = u.id
  where p.id is null
)
insert into public.perfiles (id, nombres, apellidos, telefono)
select
  id,
  -- El dominio de nombres exige letras y al menos 2 caracteres
  case when length(nombres) between 2 and 60 then nombres else 'Usuario' end,
  case when length(apellidos) between 2 and 60 then apellidos else null end,
  case when telefono ~ '^\d{7,15}$' then telefono else null end
from base
on conflict (id) do nothing;

-- Verificación (debe devolver 0 después de ejecutar):
-- select count(*) as huerfanos
-- from auth.users u
-- left join public.perfiles p on p.id = u.id
-- where p.id is null;

-- ============================================================
-- 009_blindar_privilegios.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 009: blindaje de privilegios y suplantación
-- Ejecutar DESPUÉS de 008_reparar_perfiles.sql. Es idempotente.
--
-- El esquema real no muestra las políticas RLS. Si una política de UPDATE de
-- `perfiles` permite `id = auth.uid()` sin restringir columnas, un cliente podría
-- ejecutar `update perfiles set rol = 'superadmin'` y escalar privilegios.
-- Estos triggers cierran esa vía aunque la política sea demasiado amplia:
--
--   1) perfiles: solo superadmin (o service_role) asigna roles administrativos.
--      Un admin gestiona únicamente usuarios de su recinto y nunca puede ascenderse
--      ni crear otro admin. El resto solo edita sus propios datos.
--   2) ubicaciones: un chófer solo escribe su propia posición; los clientes no escriben.
--   3) viajes: un chófer no puede reasignarse viajes ni cambiar el recinto/creador.
--   4) pagos: solo recepción/admin registran cobros; nadie fuera de administración
--      puede modificarlos o borrarlos, y el cobro queda a nombre de quien lo registra.
--
-- `auth.uid() is null` NO significa service_role: también es nulo para `anon`.
-- Por eso se usa public.contexto_servidor() (definido en 007; se recrea aquí para
-- que la migración sea autosuficiente).
-- ============================================================

-- ------------------------------------------------------------
-- 0) Contexto de servidor (idéntico a 007; create or replace es idempotente)
-- ------------------------------------------------------------
create or replace function public.contexto_servidor() returns boolean
language sql stable security invoker set search_path = public, pg_temp as $$
  select
    coalesce(auth.role(), '') = 'service_role'
    or coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role'
    or coalesce(
         nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role',
         ''
       ) = 'service_role'
    or (
      coalesce(current_setting('request.method', true), '') = ''
      and coalesce(auth.role(), '') = ''
      and auth.uid() is null
    );
$$;

revoke execute on function public.contexto_servidor() from public, anon;
grant execute on function public.contexto_servidor() to authenticated, service_role;

-- ------------------------------------------------------------
-- 1) Perfiles: impedir la auto-promoción de rol
-- ------------------------------------------------------------
create or replace function public.proteger_perfil_privilegios() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
  v_recinto uuid := public.mi_recinto()::uuid;
begin
  -- service_role / SQL Editor / conexiones internas
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  -- El superadmin puede todo
  if v_rol = 'superadmin' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  -- El admin solo gestiona su recinto y nunca asigna roles administrativos
  if v_rol = 'admin' then
    if tg_op = 'INSERT' then
      if new.rol in ('superadmin', 'admin') then
        raise exception 'Solo un superadmin puede crear administradores';
      end if;
      if v_recinto is not null and new.recinto_id is distinct from v_recinto then
        raise exception 'Solo puedes crear usuarios en tu recinto';
      end if;
      return new;
    end if;

    if tg_op = 'DELETE' then
      if old.rol in ('superadmin', 'admin') then
        raise exception 'Solo un superadmin puede eliminar administradores';
      end if;
      if v_recinto is not null and old.recinto_id is distinct from v_recinto then
        raise exception 'Solo puedes eliminar usuarios de tu recinto';
      end if;
      return old;
    end if;

    -- UPDATE: no tocar otros administradores
    if old.rol in ('superadmin', 'admin') and old.id is distinct from auth.uid() then
      raise exception 'Solo un superadmin puede gestionar administradores';
    end if;
    if new.rol in ('superadmin', 'admin') and new.rol is distinct from old.rol then
      raise exception 'Solo un superadmin puede asignar roles administrativos';
    end if;
    if v_recinto is not null
       and (old.recinto_id is distinct from v_recinto or new.recinto_id is distinct from v_recinto) then
      raise exception 'Solo puedes gestionar usuarios de tu recinto';
    end if;
    if old.id = auth.uid()
       and (new.id is distinct from old.id
            or new.rol is distinct from old.rol
            or new.activo is distinct from old.activo
            or new.recinto_id is distinct from old.recinto_id) then
      raise exception 'No puedes cambiar tu propio rol, estado o recinto';
    end if;
    return new;
  end if;

  -- Resto de roles (o cuenta sin perfil todavía): solo su propio perfil
  if tg_op = 'INSERT' then
    -- Única vía para que un usuario cree su propio perfil: la RPC reparar_mi_perfil()
    -- (migración 011), que marca la transacción. Un INSERT directo por PostgREST no
    -- puede activar esa bandera. El alta normal la hace handle_new_user o la Edge Function.
    if coalesce(current_setting('ae.reparando_perfil', true), 'off') = 'on'
       and new.id = auth.uid()
       and new.rol = 'cliente'
       and new.activo is true then
      return new;
    end if;
    raise exception 'No tienes permiso para crear perfiles';
  end if;

  if tg_op = 'DELETE' then
    raise exception 'No tienes permiso para eliminar perfiles';
  end if;

  -- UPDATE
  if new.id is distinct from old.id
     or new.rol is distinct from old.rol
     or new.activo is distinct from old.activo
     or new.recinto_id is distinct from old.recinto_id then
    raise exception 'No puedes cambiar tu rol, estado o recinto';
  end if;

  -- Sin privilegios de administración solo se edita el propio perfil
  if old.id is distinct from auth.uid() then
    raise exception 'Solo puedes editar tu propio perfil';
  end if;

  return new;
end $$;

drop trigger if exists proteger_perfil_privilegios on public.perfiles;
create trigger proteger_perfil_privilegios
  before insert or update or delete on public.perfiles
  for each row execute function public.proteger_perfil_privilegios();

-- ------------------------------------------------------------
-- 2) Ubicaciones: el chófer solo reporta su propia posición
-- ------------------------------------------------------------
create or replace function public.proteger_ubicacion_chofer() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  -- Clientes y cuentas sin perfil no escriben ubicaciones
  if v_rol not in ('chofer', 'logistica', 'admin', 'superadmin') then
    raise exception 'No tienes permiso para actualizar ubicaciones';
  end if;

  if tg_op = 'DELETE' then
    if v_rol = 'chofer' and old.chofer_id is distinct from auth.uid() then
      raise exception 'Solo puedes borrar tu propia ubicación';
    end if;
    return old;
  end if;

  -- Un chófer no puede mover el punto de otro chófer
  if v_rol = 'chofer' and new.chofer_id is distinct from auth.uid() then
    raise exception 'Solo puedes reportar tu propia ubicación';
  end if;

  return new;
end $$;

drop trigger if exists proteger_ubicacion_chofer on public.ubicaciones;
create trigger proteger_ubicacion_chofer
  before insert or update or delete on public.ubicaciones
  for each row execute function public.proteger_ubicacion_chofer();

-- ------------------------------------------------------------
-- 3) Viajes: evitar que un chófer se reasigne viajes ajenos
-- ------------------------------------------------------------
create or replace function public.proteger_viaje_chofer() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
  v_recinto uuid := public.mi_recinto()::uuid;
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if v_rol not in ('superadmin', 'admin', 'logistica') then
      raise exception 'No tienes permiso para crear viajes';
    end if;
    -- Admin/logística solo crean viajes en su propio recinto
    if v_rol in ('admin', 'logistica')
       and v_recinto is not null
       and new.recinto_id is distinct from v_recinto then
      raise exception 'Solo puedes crear viajes en tu recinto';
    end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if v_rol not in ('superadmin', 'admin') then
      raise exception 'No tienes permiso para eliminar viajes';
    end if;
    return old;
  end if;

  -- UPDATE
  if v_rol in ('superadmin', 'admin', 'logistica') then
    if v_rol in ('admin', 'logistica')
       and v_recinto is not null
       and (old.recinto_id is distinct from v_recinto or new.recinto_id is distinct from v_recinto) then
      raise exception 'Solo puedes gestionar viajes de tu recinto';
    end if;
    return new;
  end if;

  -- Un chófer solo actualiza el viaje que tiene asignado y no puede reasignarlo
  if v_rol = 'chofer' then
    if new.chofer_id is distinct from old.chofer_id
       or new.recinto_id is distinct from old.recinto_id
       or new.creado_por is distinct from old.creado_por then
      raise exception 'No puedes reasignar el chófer, el recinto ni el creador del viaje';
    end if;
    if old.chofer_id is distinct from auth.uid() then
      raise exception 'Solo puedes actualizar tus propios viajes';
    end if;
    return new;
  end if;

  raise exception 'No tienes permiso para modificar viajes';
end $$;

drop trigger if exists proteger_viaje_chofer on public.viajes;
create trigger proteger_viaje_chofer
  before insert or update or delete on public.viajes
  for each row execute function public.proteger_viaje_chofer();

-- ------------------------------------------------------------
-- 4) Pagos: un cliente no puede marcar su guía como pagada
--    El cobro lo registra recepción (o administración); el trigger `pago_registrado`
--    del esquema base es quien actualiza guias.pagada.
-- ------------------------------------------------------------
create or replace function public.proteger_pago() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if v_rol in ('superadmin', 'admin', 'recepcion') then
      -- El cobro queda a nombre de quien lo registra (recepción no puede suplantar)
      if v_rol = 'recepcion' then
        new.cobrado_por := auth.uid();
      end if;
      return new;
    end if;
    raise exception 'No tienes permiso para registrar pagos';
  end if;

  if tg_op = 'DELETE' then
    if v_rol in ('superadmin', 'admin') then
      return old;
    end if;
    raise exception 'No tienes permiso para eliminar pagos';
  end if;

  -- UPDATE: solo administración (recepción corrige registrando/eliminando, no editando)
  if v_rol in ('superadmin', 'admin') then
    return new;
  end if;
  raise exception 'No tienes permiso para modificar pagos';
end $$;

drop trigger if exists proteger_pago on public.pagos;
create trigger proteger_pago
  before insert or update or delete on public.pagos
  for each row execute function public.proteger_pago();

-- ------------------------------------------------------------
-- 5) Comprobación (opcional, solo lectura)
-- ------------------------------------------------------------
-- select tgname, tgenabled from pg_trigger
--  where tgname in ('proteger_perfil_privilegios','proteger_ubicacion_chofer',
--                   'proteger_viaje_chofer','proteger_pago');

-- ============================================================
-- 010_realtime_y_politicas.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 010: Realtime y políticas de lectura
-- Ejecutar DESPUÉS de 009_blindar_privilegios.sql. Es idempotente.
--
-- La app necesita tres cosas que el esquema base no garantiza:
--   1) `guias`, `viajes` y `ubicaciones` publicadas en supabase_realtime, con
--      replica identity full para que los UPDATE/DELETE lleguen con datos.
--   2) Políticas RLS aditivas y estrechas para que el cliente vea SOLO su guía,
--      el viaje de su guía y la ubicación del chófer SOLO mientras está en ruta;
--      y el chófer vea SOLO su viaje y sus guías.
--   3) Vistas con security_invoker = true. Si `resumen_cliente` o `paradas_chofer`
--      se crearon como vistas normales, por defecto se ejecutan con los permisos
--      del dueño (postgres) y saltan RLS: cualquier cliente vería filas ajenas.
--
-- No se elimina ninguna política existente: las nuevas se llaman ae_* y solo
-- amplían lo necesario. Si el diagnóstico muestra políticas demasiado abiertas,
-- se corrigen aparte con su definición real a la vista.
-- ============================================================

-- ------------------------------------------------------------
-- 0) Helpers SECURITY DEFINER para las políticas
--    Evitan la recursión de RLS al consultar guias/viajes/perfiles desde una
--    política de otra tabla. Solo devuelven booleanos, nunca filas.
-- ------------------------------------------------------------

-- ¿El viaje está asignado al chófer autenticado?
create or replace function public.mi_viaje_chofer(p_viaje uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from viajes v
    where v.id = p_viaje and v.chofer_id = auth.uid()
  );
$$;

-- ¿El cliente autenticado tiene alguna guía en este viaje? (solo para ver el viaje,
-- nunca para leer las guías de otros clientes del mismo viaje)
create or replace function public.cliente_en_viaje(p_viaje uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from guias g
    where g.viaje_id = p_viaje and g.cliente_id = auth.uid()
  );
$$;

-- ¿Puede el usuario autenticado ver la ubicación de este chófer?
create or replace function public.puede_ver_ubicacion(p_chofer uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select
    -- El propio chófer
    p_chofer = auth.uid()
    -- Cliente: solo mientras SU guía y el viaje están en ruta
    or exists (
      select 1
      from guias g
      join viajes v on v.id = g.viaje_id
      where g.cliente_id = auth.uid()
        and v.chofer_id = p_chofer
        and g.estado = 'en_ruta'
        and v.estado = 'en_ruta'
    )
    -- Administración: superadmin todo; admin/logística solo su recinto
    or (
      public.mi_rol() = 'superadmin'
    )
    or (
      public.mi_rol() in ('admin', 'logistica')
      and exists (
        select 1 from perfiles p
        where p.id = p_chofer
          and p.recinto_id is not distinct from public.mi_recinto()
      )
    );
$$;

revoke execute on function public.mi_viaje_chofer(uuid) from public, anon;
revoke execute on function public.cliente_en_viaje(uuid) from public, anon;
revoke execute on function public.puede_ver_ubicacion(uuid) from public, anon;
grant execute on function public.mi_viaje_chofer(uuid) to authenticated;
grant execute on function public.cliente_en_viaje(uuid) to authenticated;
grant execute on function public.puede_ver_ubicacion(uuid) to authenticated;

-- ------------------------------------------------------------
-- 1) Realtime
-- ------------------------------------------------------------
do $$
declare
  t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['guias', 'viajes', 'ubicaciones'] loop
      if not exists (
        select 1 from pg_publication_tables
        where pubname = 'supabase_realtime'
          and schemaname = 'public'
          and tablename = t
      ) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

-- UPDATE/DELETE completos para que Realtime pueda aplicar el filtro del cliente
alter table public.guias replica identity full;
alter table public.viajes replica identity full;
alter table public.ubicaciones replica identity full;

-- El GPS hace upsert con onConflict: 'chofer_id'. Si la tabla no trae una clave
-- única para esa columna, PostgREST devuelve 42P10 y el mapa nunca se actualiza.
-- Se conserva la fila más reciente de cada chófer antes de crear el índice.
do $$
begin
  if not exists (
    select 1
    from pg_index i
    join pg_attribute a
      on a.attrelid = i.indrelid
     and a.attnum = i.indkey[0]
    where i.indrelid = 'public.ubicaciones'::regclass
      and i.indisunique
      and i.indnkeyatts = 1
      and a.attname = 'chofer_id'
  ) then
    -- coalesce: una fila con `actualizado` NULL nunca cumplía la comparación
    -- y sobrevivía al borrado; luego el índice único fallaba y revertía TODO
    -- el script. Con '-infinity' las filas NULL se tratan como las más viejas.
    delete from public.ubicaciones a
    using public.ubicaciones b
    where a.chofer_id = b.chofer_id
      and (
        coalesce(a.actualizado, '-infinity'::timestamptz)
          < coalesce(b.actualizado, '-infinity'::timestamptz)
        or (
          coalesce(a.actualizado, '-infinity'::timestamptz)
            = coalesce(b.actualizado, '-infinity'::timestamptz)
          and a.ctid < b.ctid
        )
      );
    create unique index if not exists ubicaciones_chofer_id_key
      on public.ubicaciones (chofer_id);
  end if;
end $$;

-- ------------------------------------------------------------
-- 2) Políticas de lectura del cliente
-- ------------------------------------------------------------
drop policy if exists ae_guias_cliente_select on public.guias;
create policy ae_guias_cliente_select on public.guias
  for select to authenticated
  using (cliente_id = auth.uid());

drop policy if exists ae_viajes_cliente_select on public.viajes;
create policy ae_viajes_cliente_select on public.viajes
  for select to authenticated
  using (public.cliente_en_viaje(id));

drop policy if exists ae_ubicaciones_cliente_select on public.ubicaciones;
create policy ae_ubicaciones_cliente_select on public.ubicaciones
  for select to authenticated
  using (public.puede_ver_ubicacion(chofer_id));

-- ------------------------------------------------------------
-- 3) Políticas del chófer
-- ------------------------------------------------------------
drop policy if exists ae_guias_chofer_select on public.guias;
create policy ae_guias_chofer_select on public.guias
  for select to authenticated
  using (viaje_id is not null and public.mi_viaje_chofer(viaje_id));

drop policy if exists ae_viajes_chofer_select on public.viajes;
create policy ae_viajes_chofer_select on public.viajes
  for select to authenticated
  using (chofer_id = auth.uid());

drop policy if exists ae_ubicaciones_chofer_escritura on public.ubicaciones;
create policy ae_ubicaciones_chofer_escritura on public.ubicaciones
  for insert to authenticated
  with check (chofer_id = auth.uid() and public.mi_rol() = 'chofer');

drop policy if exists ae_ubicaciones_chofer_actualizar on public.ubicaciones;
create policy ae_ubicaciones_chofer_actualizar on public.ubicaciones
  for update to authenticated
  using (chofer_id = auth.uid())
  with check (chofer_id = auth.uid());

-- ------------------------------------------------------------
-- 4) Vistas: aplicar la RLS de quien consulta
-- ------------------------------------------------------------
do $$
declare
  v text;
begin
  foreach v in array array['resumen_cliente', 'paradas_chofer'] loop
    if exists (
      select 1
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public'
        and c.relname = v
        and c.relkind = 'v'
    ) then
      execute format('alter view public.%I set (security_invoker = true)', v);
    end if;
  end loop;
end $$;

-- ------------------------------------------------------------
-- 5) Comprobación (opcional, solo lectura)
-- ------------------------------------------------------------
-- select tablename from pg_publication_tables
--  where pubname = 'supabase_realtime' and schemaname = 'public';
-- select relname, relreplident from pg_class
--  where relname in ('guias','viajes','ubicaciones');
-- select relname, reloptions from pg_class
--  where relname in ('resumen_cliente','paradas_chofer');

-- ============================================================
-- 011_perfil_automatico.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 011: perfil automático y autorreparación
-- Ejecutar DESPUÉS de 010_realtime_y_politicas.sql. Es idempotente.
--
-- Dos problemas reales del proyecto:
--   1) Si el trigger `handle_new_user` no existe (o se perdió), una cuenta creada
--      en Auth queda sin fila en `perfiles` y la app la expulsa al iniciar sesión.
--   2) En la app no había forma segura de que el propio usuario reparara ese hueco.
--
-- Esta migración:
--   - recrea `handle_new_user` de forma tolerante (sanea nombres, limita longitudes,
--     nunca acepta roles desde metadatos y no pisa un perfil existente);
--   - crea la RPC `reparar_mi_perfil()`: devuelve el perfil actual o crea uno de
--     cliente activo con los metadatos de Auth. Solo se puede llamar con sesión.
--
-- El INSERT de la RPC se autoriza con la bandera de transacción
-- `ae.reparando_perfil`, que el trigger de la migración 009 exige. Un INSERT
-- directo por PostgREST no puede activar esa bandera.
-- ============================================================

-- ------------------------------------------------------------
-- 1) Normalizador común (evita duplicar el saneo en cada función)
-- ------------------------------------------------------------
create or replace function public.normalizar_nombre(p_texto text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select left(
    nullif(
      btrim(
        regexp_replace(
          regexp_replace(coalesce(p_texto, ''), '[^A-Za-zÁÉÍÓÚÜÑáéíóúüñ ]', '', 'g'),
          ' {2,}', ' ', 'g'
        )
      ),
      ''
    ),
    60
  );
$$;

revoke execute on function public.normalizar_nombre(text) from public, anon;
grant execute on function public.normalizar_nombre(text) to authenticated;

-- ------------------------------------------------------------
-- 2) handle_new_user: alta de cliente desde los metadatos de Auth
-- ------------------------------------------------------------
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_nombres text;
  v_apellidos text;
  v_telefono text;
begin
  v_nombres := public.normalizar_nombre(
    coalesce(new.raw_user_meta_data->>'nombres', new.raw_user_meta_data->>'full_name')
  );
  if v_nombres is null or length(v_nombres) < 2 then
    v_nombres := 'Usuario';
  end if;

  v_apellidos := public.normalizar_nombre(new.raw_user_meta_data->>'apellidos');
  if v_apellidos is not null and length(v_apellidos) < 2 then
    v_apellidos := null;
  end if;

  v_telefono := regexp_replace(coalesce(new.raw_user_meta_data->>'telefono', ''), '\D', '', 'g');
  if v_telefono !~ '^\d{7,15}$' then
    v_telefono := null;
  end if;

  -- El rol SIEMPRE es cliente: los roles de personal los asigna la Edge Function
  -- crear-usuario con service_role, nunca un metadato que pueda manipular el usuario.
  insert into public.perfiles (id, nombres, apellidos, telefono, rol, activo)
  values (new.id, v_nombres, v_apellidos, v_telefono, 'cliente', true)
  on conflict (id) do nothing;

  return new;
end $$;

-- Si el esquema base ya tenía un trigger apuntando a handle_new_user con otro nombre,
-- se retira para no duplicar inserciones. Solo se tocan triggers de esa función.
do $$
declare
  r record;
begin
  for r in
    select t.tgname
    from pg_trigger t
    join pg_proc p on p.oid = t.tgfoid
    where t.tgrelid = 'auth.users'::regclass
      and not t.tgisinternal
      and p.proname = 'handle_new_user'
  loop
    execute format('drop trigger if exists %I on auth.users', r.tgname);
  end loop;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ------------------------------------------------------------
-- 3) RPC reparar_mi_perfil(): autorreparación segura
-- ------------------------------------------------------------
create or replace function public.reparar_mi_perfil() returns public.perfiles
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := auth.uid();
  v_meta jsonb;
  v_nombres text;
  v_apellidos text;
  v_telefono text;
  v_perfil public.perfiles;
begin
  if v_id is null then
    raise exception 'Necesitas iniciar sesión para reparar tu perfil';
  end if;

  select * into v_perfil from public.perfiles where id = v_id;
  if found then
    return v_perfil;
  end if;

  -- La cuenta debe existir en Auth (auth.uid() ya lo garantiza, pero se leen metadatos)
  select coalesce(raw_user_meta_data, '{}'::jsonb)
    into v_meta
    from auth.users
    where id = v_id;

  if not found then
    raise exception 'La cuenta no existe';
  end if;

  v_nombres := public.normalizar_nombre(
    coalesce(v_meta->>'nombres', v_meta->>'full_name')
  );
  if v_nombres is null or length(v_nombres) < 2 then
    v_nombres := 'Usuario';
  end if;

  v_apellidos := public.normalizar_nombre(v_meta->>'apellidos');
  if v_apellidos is not null and length(v_apellidos) < 2 then
    v_apellidos := null;
  end if;

  v_telefono := regexp_replace(coalesce(v_meta->>'telefono', ''), '\D', '', 'g');
  if v_telefono !~ '^\d{7,15}$' then
    v_telefono := null;
  end if;

  -- Bandera que autoriza el INSERT en el trigger de la migración 009
  perform set_config('ae.reparando_perfil', 'on', true);

  insert into public.perfiles (id, nombres, apellidos, telefono, rol, activo)
  values (v_id, v_nombres, v_apellidos, v_telefono, 'cliente', true)
  on conflict (id) do nothing;

  perform set_config('ae.reparando_perfil', 'off', true);

  select * into v_perfil from public.perfiles where id = v_id;
  if not found then
    raise exception 'No se pudo crear el perfil';
  end if;

  return v_perfil;
end $$;

revoke execute on function public.reparar_mi_perfil() from public, anon;
grant execute on function public.reparar_mi_perfil() to authenticated;

-- ------------------------------------------------------------
-- 4) Reparación inmediata de cuentas ya existentes (idempotente)
--    Misma lógica que 008, por si 008 se ejecutó antes de recrear el trigger.
-- ------------------------------------------------------------
with base as (
  select
    u.id,
    public.normalizar_nombre(
      coalesce(u.raw_user_meta_data->>'nombres', u.raw_user_meta_data->>'full_name')
    ) as nombres,
    public.normalizar_nombre(u.raw_user_meta_data->>'apellidos') as apellidos,
    regexp_replace(coalesce(u.raw_user_meta_data->>'telefono', ''), '\D', '', 'g') as telefono
  from auth.users u
  left join public.perfiles p on p.id = u.id
  where p.id is null
)
insert into public.perfiles (id, nombres, apellidos, telefono, rol, activo)
select
  id,
  case when length(nombres) between 2 and 60 then nombres else 'Usuario' end,
  case when length(apellidos) between 2 and 60 then apellidos else null end,
  case when telefono ~ '^\d{7,15}$' then telefono else null end,
  'cliente',
  true
from base
on conflict (id) do nothing;

-- ------------------------------------------------------------
-- 5) Comprobación (opcional, solo lectura)
-- ------------------------------------------------------------
-- select count(*) as huerfanos
-- from auth.users u left join public.perfiles p on p.id = u.id
-- where p.id is null;
-- select tgname, tgenabled from pg_trigger where tgname = 'on_auth_user_created';

-- ============================================================
-- 012_correcciones_y_solicitudes.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 012: correcciones y solicitudes de ubicación
-- Ejecutar DESPUÉS de 011_perfil_automatico.sql. Es idempotente.
--
-- Esta migración cierra los cuatro problemas reportados:
--
--   1) Alta de la segunda guía (400 Bad Request):
--      · La secuencia `guias_numero_seq` se resincroniza con las guías existentes.
--      · Un trigger BEFORE INSERT asigna `numero` aunque la columna no tenga
--        default (o el default se haya perdido).
--      · `fecha_recepcion` y `codigo_rastreo` quedan con default y NOT NULL.
--      · El código de rastreo se regenera si falta, es inválido o ya existe.
--
--   2) Mapa/rastreo del cliente:
--      · `rastrear_guia` y `rastrear_guia_codigo` devuelven `vinculada` para
--        que la interfaz no dependa de que destinatario/dirección vengan vacíos.
--
--   3) Alta de personal:
--      · La validación de nombres ya no rechaza vocales repetidas (Isaac,
--        Aaron, Roosevelt, Cooper). Se corrige en el frontend y en la Edge
--        Function; aquí solo se refuerza la secuencia de guías.
--
--   4) GPS del chófer:
--      · Se garantiza el índice único de `ubicaciones(chofer_id)` que necesita
--        el upsert del GPS (onConflict: 'chofer_id').
--      · Se publica `solicitudes_ubicacion` en Realtime.
--
--   Además agrega la función nueva: el cliente puede PEDIR al chófer que
--   comparta su ubicación mediante un aviso en la pantalla del chófer.
--   Ningún navegador permite encender el GPS de otro dispositivo de forma
--   remota: el chófer sigue aceptando y tocando "Compartir ubicación".
-- ============================================================

-- ------------------------------------------------------------
-- 1) Numeración robusta de guías
-- ------------------------------------------------------------

create sequence if not exists public.guias_numero_seq;

-- Resincroniza la secuencia con el número más alto que ya existe y con el
-- último valor usado. Así el siguiente INSERT nunca repite un número.
do $$
declare
  v_max bigint;
  v_ultimo bigint;
  v_usado boolean;
  v_siguiente bigint;
begin
  select coalesce(max(nullif(regexp_replace(numero, '\D', '', 'g'), '')::bigint), 0)
    into v_max
    from public.guias;

  begin
    select last_value, is_called into v_ultimo, v_usado from public.guias_numero_seq;
  exception when others then
    v_ultimo := 0;
    v_usado := false;
  end;

  -- [BE · BASE DE DATOS] v1.1: el siguiente número es el mayor entre (máximo usado + 1) y el
  -- que la secuencia iba a entregar. Antes se sumaba 1 a last_value aunque la secuencia no
  -- se hubiera usado, y cada ejecución de la migración saltaba un número (base nueva: AE-000002).
  v_siguiente := greatest(
    v_max + 1,
    case when coalesce(v_usado, false) then coalesce(v_ultimo, 0) + 1 else coalesce(v_ultimo, 1) end
  );
  perform setval('public.guias_numero_seq', v_siguiente, false);
end $$;

-- Asigna número a filas viejas que hayan quedado en blanco (no debería haber,
-- pero deja la tabla lista para el índice único).
do $$
declare
  r record;
begin
  for r in
    select id from public.guias
    where numero is null or btrim(numero) = ''
  loop
    update public.guias
       set numero = 'AE-' || lpad(nextval('public.guias_numero_seq')::text, 6, '0')
     where id = r.id;
  end loop;
end $$;

-- Si por alguna razón hubiera números duplicados (sin restricción única),
-- se renumeran los repetidos antes de crear el índice.
with duplicados as (
  select id, row_number() over (partition by numero order by created_at, id) as rn
  from public.guias
  where numero is not null and btrim(numero) <> ''
)
update public.guias g
   set numero = 'AE-' || lpad(nextval('public.guias_numero_seq')::text, 6, '0')
  from duplicados d
 where d.id = g.id and d.rn > 1;

create or replace function public.asignar_numero_guia() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  -- Respeta un número explícito; si viene vacío o nulo, lo genera la secuencia.
  if new.numero is null or btrim(new.numero) = '' then
    new.numero := 'AE-' || lpad(nextval('public.guias_numero_seq')::text, 6, '0');
  end if;
  return new;
end $$;

revoke execute on function public.asignar_numero_guia() from public, anon, authenticated;

drop trigger if exists a_asignar_numero_guia on public.guias;
create trigger a_asignar_numero_guia
  before insert on public.guias
  for each row execute function public.asignar_numero_guia();

-- El trigger es ahora la única vía de generación. Sin default se evita que la
-- secuencia se consuma dos veces por cada INSERT.
alter table public.guias alter column numero drop default;
alter table public.guias alter column numero set not null;

create unique index if not exists guias_numero_key on public.guias (numero);

-- ------------------------------------------------------------
-- 2) Fecha de recepción con zona horaria de Bolivia
-- ------------------------------------------------------------

update public.guias
   set fecha_recepcion = (now() at time zone 'America/La_Paz')::date
 where fecha_recepcion is null;

alter table public.guias
  alter column fecha_recepcion
  set default ((now() at time zone 'America/La_Paz')::date);

alter table public.guias alter column fecha_recepcion set not null;

-- ------------------------------------------------------------
-- 3) Código de rastreo: columna, default, formato y unicidad
--    (la migración 006 pudo haberse aplicado a medias)
-- ------------------------------------------------------------

alter table public.guias add column if not exists codigo_rastreo text;

update public.guias
   set codigo_rastreo = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
 where codigo_rastreo is null
    or codigo_rastreo !~ '^[A-F0-9]{12}$';

-- Renumera códigos duplicados, si existieran, antes del índice único.
with duplicados as (
  select id, row_number() over (partition by codigo_rastreo order by created_at, id) as rn
  from public.guias
  where codigo_rastreo is not null
)
update public.guias g
   set codigo_rastreo = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
  from duplicados d
 where d.id = g.id and d.rn > 1;

alter table public.guias
  alter column codigo_rastreo
  set default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

alter table public.guias alter column codigo_rastreo set not null;

alter table public.guias drop constraint if exists guias_codigo_rastreo_formato;
alter table public.guias
  add constraint guias_codigo_rastreo_formato
  check (codigo_rastreo ~ '^[A-F0-9]{12}$');

create unique index if not exists guias_codigo_rastreo_key
  on public.guias (codigo_rastreo);

-- Si el código llega vacío, inválido o repetido, se genera otro antes del INSERT.
create or replace function public.asignar_codigo_rastreo() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.codigo_rastreo is null
     or new.codigo_rastreo = ''
     or new.codigo_rastreo !~ '^[A-F0-9]{12}$'
     or exists (
       select 1 from public.guias
       where codigo_rastreo = new.codigo_rastreo
     ) then
    loop
      new.codigo_rastreo := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
      exit when not exists (
        select 1 from public.guias
        where codigo_rastreo = new.codigo_rastreo
      );
    end loop;
  end if;
  return new;
end $$;

revoke execute on function public.asignar_codigo_rastreo() from public, anon, authenticated;

drop trigger if exists b_asignar_codigo_rastreo on public.guias;
create trigger b_asignar_codigo_rastreo
  before insert on public.guias
  for each row execute function public.asignar_codigo_rastreo();

-- ------------------------------------------------------------
-- 4) GPS: índice único de ubicaciones(chofer_id)
--    El upsert usa onConflict: 'chofer_id'. Sin este índice PostgREST
--    responde 42P10 y la ubicación nunca se guarda.
-- ------------------------------------------------------------

do $$
begin
  if not exists (
    select 1
    from pg_index i
    join pg_attribute a
      on a.attrelid = i.indrelid
     and a.attnum = i.indkey[0]
    where i.indrelid = 'public.ubicaciones'::regclass
      and i.indisunique
      and i.indnkeyatts = 1
      and a.attname = 'chofer_id'
  ) then
    delete from public.ubicaciones a
    using public.ubicaciones b
    where a.chofer_id = b.chofer_id
      and (
        coalesce(a.actualizado, '-infinity'::timestamptz)
          < coalesce(b.actualizado, '-infinity'::timestamptz)
        or (
          coalesce(a.actualizado, '-infinity'::timestamptz)
            = coalesce(b.actualizado, '-infinity'::timestamptz)
          and a.ctid < b.ctid
        )
      );

    create unique index if not exists ubicaciones_chofer_id_key
      on public.ubicaciones (chofer_id);
  end if;
end $$;

-- ------------------------------------------------------------
-- 5) Solicitudes de ubicación (cliente → chófer)
-- ------------------------------------------------------------

create table if not exists public.solicitudes_ubicacion (
  id uuid primary key default gen_random_uuid(),
  guia_id uuid not null references public.guias(id) on delete cascade,
  cliente_id uuid not null references public.perfiles(id) on delete cascade,
  chofer_id uuid references public.perfiles(id) on delete set null,
  viaje_id uuid references public.viajes(id) on delete set null,
  estado text not null default 'pendiente',
  mensaje text,
  creada_en timestamp with time zone not null default now(),
  vista_en timestamp with time zone,
  atendida_en timestamp with time zone,
  expira_en timestamp with time zone not null default (now() + interval '30 minutes')
);

-- Completa columnas si la tabla venía de una versión anterior incompleta.
alter table public.solicitudes_ubicacion add column if not exists mensaje text;
alter table public.solicitudes_ubicacion add column if not exists vista_en timestamp with time zone;
alter table public.solicitudes_ubicacion add column if not exists atendida_en timestamp with time zone;
alter table public.solicitudes_ubicacion add column if not exists expira_en timestamp with time zone;
alter table public.solicitudes_ubicacion alter column expira_en set default (now() + interval '30 minutes');

alter table public.solicitudes_ubicacion drop constraint if exists solicitudes_ubicacion_estado_check;
alter table public.solicitudes_ubicacion
  add constraint solicitudes_ubicacion_estado_check
  check (estado in ('pendiente', 'vista', 'atendida', 'expirada', 'cancelada'));

alter table public.solicitudes_ubicacion drop constraint if exists solicitudes_ubicacion_mensaje_check;
alter table public.solicitudes_ubicacion
  add constraint solicitudes_ubicacion_mensaje_check
  check (mensaje is null or char_length(mensaje) <= 200);

create index if not exists solicitudes_ubicacion_guia_idx
  on public.solicitudes_ubicacion (guia_id, creada_en desc);

create index if not exists solicitudes_ubicacion_viaje_idx
  on public.solicitudes_ubicacion (viaje_id, estado);

create index if not exists solicitudes_ubicacion_chofer_idx
  on public.solicitudes_ubicacion (chofer_id, estado);

-- Solo puede haber una solicitud activa por guía. Al atenderla o expirarla,
-- el cliente puede volver a pedir.
create unique index if not exists solicitudes_ubicacion_activa_key
  on public.solicitudes_ubicacion (guia_id)
  where estado in ('pendiente', 'vista');

alter table public.solicitudes_ubicacion enable row level security;

-- Helper SECURITY DEFINER: evita la recursión de RLS y deja la política simple.
create or replace function public.puede_ver_solicitud(
  p_guia uuid,
  p_cliente uuid,
  p_chofer uuid
) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select
    p_cliente = auth.uid()
    or p_chofer = auth.uid()
    or public.mi_rol() = 'superadmin'
    or (
      public.mi_rol() in ('admin', 'logistica')
      and exists (
        select 1
        from public.guias g
        where g.id = p_guia
          and g.recinto_id is not distinct from public.mi_recinto()
      )
    );
$$;

revoke execute on function public.puede_ver_solicitud(uuid, uuid, uuid) from public, anon;
grant execute on function public.puede_ver_solicitud(uuid, uuid, uuid) to authenticated;

drop policy if exists ae_solicitudes_ubicacion_select on public.solicitudes_ubicacion;
create policy ae_solicitudes_ubicacion_select on public.solicitudes_ubicacion
  for select to authenticated
  using (public.puede_ver_solicitud(guia_id, cliente_id, chofer_id));

-- La escritura solo ocurre por las RPC SECURITY DEFINER de abajo.
revoke all on public.solicitudes_ubicacion from anon;
revoke insert, update, delete on public.solicitudes_ubicacion from authenticated;
grant select on public.solicitudes_ubicacion to authenticated;

-- Realtime: el chófer recibe el aviso y el cliente ve el cambio de estado.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1
       from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'solicitudes_ubicacion'
     ) then
    alter publication supabase_realtime add table public.solicitudes_ubicacion;
  end if;
end $$;

alter table public.solicitudes_ubicacion replica identity full;

-- ------------------------------------------------------------
-- 6) RPC: el cliente pide la ubicación
-- ------------------------------------------------------------

create or replace function public.solicitar_ubicacion(
  p_guia uuid,
  p_mensaje text default null
) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_uid uuid := auth.uid();
  v_guia public.guias;
  v_viaje public.viajes;
  v_existente public.solicitudes_ubicacion;
  v_id uuid;
  v_estado text;
  v_creada timestamptz;
  v_expira timestamptz;
  v_mensaje text;
  v_reutilizada boolean := false;
begin
  if v_uid is null then
    raise exception 'Inicia sesión para pedir la ubicación';
  end if;

  if public.mi_rol() is distinct from 'cliente' then
    raise exception 'Solo los clientes pueden pedir la ubicación';
  end if;

  select * into v_guia
  from public.guias
  where id = p_guia and cliente_id = v_uid;

  if not found then
    raise exception 'Guía no encontrada o no vinculada a tu cuenta';
  end if;

  if v_guia.estado <> 'en_ruta' or v_guia.viaje_id is null then
    raise exception 'Tu envío todavía no está en ruta';
  end if;

  select * into v_viaje
  from public.viajes
  where id = v_guia.viaje_id;

  if not found or v_viaje.estado <> 'en_ruta' or v_viaje.chofer_id is null then
    raise exception 'Tu envío todavía no está en ruta';
  end if;

  -- Serializa las solicitudes de la misma guía para que dos toques rápidos
  -- no creen filas duplicadas.
  perform pg_advisory_xact_lock(hashtext('solicitud_ubicacion:' || p_guia::text)::bigint);

  -- Las solicitudes vencidas dejan de bloquear una nueva petición.
  update public.solicitudes_ubicacion
     set estado = 'expirada'
   where guia_id = p_guia
     and estado in ('pendiente', 'vista')
     and expira_en < now();

  v_mensaje := left(nullif(btrim(coalesce(p_mensaje, '')), ''), 200);

  select * into v_existente
  from public.solicitudes_ubicacion
  where guia_id = p_guia
    and estado in ('pendiente', 'vista')
  order by creada_en desc
  limit 1;

  if found then
    -- Ventana de 60 s: si el cliente vuelve a tocar, no se reenvía el aviso.
    if v_existente.creada_en > now() - interval '60 seconds' then
      return jsonb_build_object(
        'id', v_existente.id,
        'estado', v_existente.estado,
        'creada_en', v_existente.creada_en,
        'expira_en', v_existente.expira_en,
        'reutilizada', true,
        'puede_reintentar_en', v_existente.creada_en + interval '60 seconds'
      );
    end if;

    update public.solicitudes_ubicacion
       set estado = 'pendiente',
           mensaje = v_mensaje,
           creada_en = now(),
           expira_en = now() + interval '30 minutes',
           vista_en = null,
           atendida_en = null,
           chofer_id = v_viaje.chofer_id,
           viaje_id = v_viaje.id
     where id = v_existente.id
     returning id, estado, creada_en, expira_en
       into v_id, v_estado, v_creada, v_expira;

    return jsonb_build_object(
      'id', v_id,
      'estado', v_estado,
      'creada_en', v_creada,
      'expira_en', v_expira,
      'reutilizada', false,
      'puede_reintentar_en', v_creada + interval '60 seconds'
    );
  end if;

  insert into public.solicitudes_ubicacion (
    guia_id, cliente_id, chofer_id, viaje_id, mensaje
  )
  values (
    p_guia, v_uid, v_viaje.chofer_id, v_viaje.id, v_mensaje
  )
  returning id, estado, creada_en, expira_en
    into v_id, v_estado, v_creada, v_expira;

  return jsonb_build_object(
    'id', v_id,
    'estado', v_estado,
    'creada_en', v_creada,
    'expira_en', v_expira,
    'reutilizada', false,
    'puede_reintentar_en', v_creada + interval '60 seconds'
  );
end $$;

revoke execute on function public.solicitar_ubicacion(uuid, text) from public, anon;
grant execute on function public.solicitar_ubicacion(uuid, text) to authenticated;

-- ------------------------------------------------------------
-- 7) RPC: el chófer marca la solicitud como vista
-- ------------------------------------------------------------

create or replace function public.marcar_solicitud_vista(p_solicitud uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión para ver las solicitudes';
  end if;

  update public.solicitudes_ubicacion
     set estado = 'vista',
         vista_en = coalesce(vista_en, now())
   where id = p_solicitud
     and chofer_id = auth.uid()
     and estado = 'pendiente';
end $$;

revoke execute on function public.marcar_solicitud_vista(uuid) from public, anon;
grant execute on function public.marcar_solicitud_vista(uuid) to authenticated;

-- ------------------------------------------------------------
-- 8) RPC: el chófer ya comparte su ubicación; se atienden las solicitudes
-- ------------------------------------------------------------

create or replace function public.atender_solicitudes_ubicacion(p_viaje uuid) returns integer
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n integer;
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión para atender las solicitudes';
  end if;

  update public.solicitudes_ubicacion
     set estado = 'atendida',
         vista_en = coalesce(vista_en, now()),
         atendida_en = now()
   where viaje_id = p_viaje
     and chofer_id = auth.uid()
     and estado in ('pendiente', 'vista');

  get diagnostics n = row_count;
  return n;
end $$;

revoke execute on function public.atender_solicitudes_ubicacion(uuid) from public, anon;
grant execute on function public.atender_solicitudes_ubicacion(uuid) to authenticated;

-- ------------------------------------------------------------
-- 9) Rastreo: indicar si la guía está vinculada a la cuenta
--    (la interfaz ya no depende de que destinatario/dirección vengan vacíos)
-- ------------------------------------------------------------

create or replace function public.rastrear_guia(p_numero text, p_fecha date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  g guias;
  v_chofer uuid;
  v_nombre text;
  v_propia boolean;
begin
  if mi_rol() is distinct from 'cliente' then
    raise exception 'Solo clientes pueden rastrear guías';
  end if;

  select * into g from guias
  where numero = upper(btrim(p_numero)) and fecha_recepcion = p_fecha;

  -- Guía inexistente o ya vinculada a otra cuenta: mismo mensaje, sin filtrar información
  if not found or (g.cliente_id is not null and g.cliente_id <> auth.uid()) then
    raise exception 'Guía no encontrada para esa fecha';
  end if;

  -- Solo el dueño ve el detalle completo. Una guía sin dueño devuelve únicamente el estado.
  v_propia := coalesce(g.cliente_id = auth.uid(), false);

  if v_propia then
    select v.chofer_id, p.nombres || coalesce(' ' || p.apellidos, '')
      into v_chofer, v_nombre
    from viajes v
    left join perfiles p on p.id = v.chofer_id
    where v.id = g.viaje_id and v.estado = 'en_ruta' and g.estado = 'en_ruta';
  end if;

  return jsonb_build_object(
    'id',                case when v_propia then g.id else null end,
    'numero',            g.numero,
    'estado',            g.estado,
    'vinculada',         v_propia,
    'puede_ver_detalle', v_propia,
    'destinatario',      case when v_propia then g.destinatario else null end,
    'direccion_entrega', case when v_propia then g.direccion_entrega else null end,
    'fecha_recepcion',   g.fecha_recepcion,
    'entregada_at',      g.entregada_at,
    'chofer_id',         v_chofer,
    'chofer_nombre',     v_nombre
  );
end $$;

revoke execute on function public.rastrear_guia(text, date) from public, anon;
grant execute on function public.rastrear_guia(text, date) to authenticated;

create or replace function public.rastrear_guia_codigo(p_codigo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  g guias;
  v_chofer uuid;
  v_nombre text;
begin
  if mi_rol() is distinct from 'cliente' then
    raise exception 'Solo clientes pueden rastrear guías';
  end if;

  select * into g from guias where codigo_rastreo = upper(btrim(p_codigo));

  -- Mismo mensaje para "no existe" y "es de otra cuenta": no se filtra nada.
  if not found or (g.cliente_id is not null and g.cliente_id <> auth.uid()) then
    raise exception 'Código de rastreo no encontrado';
  end if;

  -- A diferencia de rastrear_guia, aquí NO se actualiza cliente_id.

  select v.chofer_id, p.nombres || coalesce(' ' || p.apellidos, '')
    into v_chofer, v_nombre
  from viajes v
  left join perfiles p on p.id = v.chofer_id
  where v.id = g.viaje_id and v.estado = 'en_ruta' and g.estado = 'en_ruta';

  return jsonb_build_object(
    'id', g.id,
    'numero', g.numero,
    'codigo_rastreo', g.codigo_rastreo,
    'estado', g.estado,
    'vinculada', coalesce(g.cliente_id = auth.uid(), false),
    -- El código es el secreto: quien lo tiene puede ver el detalle aunque
    -- todavía no haya vinculado la guía a su cuenta.
    'puede_ver_detalle', true,
    'destinatario', g.destinatario,
    'direccion_entrega', g.direccion_entrega,
    'fecha_recepcion', g.fecha_recepcion,
    'entregada_at', g.entregada_at,
    'chofer_id', v_chofer,
    'chofer_nombre', v_nombre
  );
end $$;

revoke execute on function public.rastrear_guia_codigo(text) from public, anon;
grant execute on function public.rastrear_guia_codigo(text) to authenticated;

-- ------------------------------------------------------------
-- 10) Recargar la caché de PostgREST para que vea la tabla y las columnas
-- ------------------------------------------------------------
notify pgrst, 'reload schema';

-- ------------------------------------------------------------
-- 11) Comprobación (opcional, solo lectura)
-- ------------------------------------------------------------
-- select numero, fecha_recepcion, codigo_rastreo from public.guias order by created_at desc limit 5;
-- select tgname, tgenabled from pg_trigger
--  where tgrelid = 'public.guias'::regclass and not tgisinternal;
-- select * from public.solicitudes_ubicacion order by creada_en desc limit 10;
-- select proname, proacl from pg_proc p
--  join pg_namespace n on n.oid = p.pronamespace
--  where n.nspname = 'public'
--    and p.proname in ('solicitar_ubicacion','marcar_solicitud_vista','atender_solicitudes_ubicacion');

-- ============================================================
-- 013_cierre_proyecto.sql
-- ============================================================
-- ============================================================
-- [BE · BASE DE DATOS] Águila Envíos · Migración 013: cierre del proyecto (versión 1.1)
-- Ejecutar DESPUÉS de 012_correcciones_y_solicitudes.sql. Es idempotente.
--
-- Lleva al sistema las ideas que el documento dejaba como propuesta
-- (capítulo 8 «Integración y limitaciones», tabla 13 y recomendaciones):
--
--   1) Ubicación del recinto (recintos.lat / recintos.lng, opcional): punto de
--      partida del agente «Sugerir orden», igual que en el prototipo.
--   2) Historial de posiciones del chófer (ubicaciones_historial): se guarda solo
--      mientras el viaje está en ruta, como máximo un punto cada 15 s, y se borra a
--      los 30 días. Solo lo lee administración del recinto. NO se publica en
--      Realtime, así que no consume mensajes del plan gratuito.
--   3) Velocidad calibrada por chófer a partir de ese historial (con respaldo de
--      20 km/h, el supuesto del prototipo, mientras no haya datos suficientes).
--   4) RPC eta_mi_guia: hora estimada de llegada para el CLIENTE dueño de la guía.
--      Se calcula en el servidor porque necesita las paradas previas, que son de
--      otros clientes: la respuesta solo trae totales (paradas antes, km, minutos)
--      y nunca coordenadas, nombres ni direcciones ajenas.
--   5) RPC indicadores_gestion: los indicadores de la tabla 13 del documento,
--      solo para admin/logística de su recinto y superadmin.
--
-- Seguridad: todas las funciones nuevas son SECURITY DEFINER con search_path fijo,
-- validan rol y recinto al inicio, y se revocan para public y anon.
-- ============================================================

-- ------------------------------------------------------------
-- 0) Índices de apoyo (el GPS consulta el viaje en ruta del chófer cada 4,5 s)
-- ------------------------------------------------------------
create index if not exists viajes_chofer_estado_idx on public.viajes (chofer_id, estado);
create index if not exists guias_viaje_orden_idx on public.guias (viaje_id, orden_parada);

-- ------------------------------------------------------------
-- 1) Ubicación del recinto (opcional)
-- ------------------------------------------------------------
alter table public.recintos add column if not exists lat double precision;
alter table public.recintos add column if not exists lng double precision;

alter table public.recintos drop constraint if exists recintos_coordenadas_check;
alter table public.recintos
  add constraint recintos_coordenadas_check
  check (
    -- Ambas o ninguna. Se exige "is not null" explícito: con un NULL, la comparación
    -- "between" da NULL y un CHECK con NULL NO rechaza la fila.
    (lat is null and lng is null)
    or (lat is not null and lng is not null
        and lat between -90 and 90 and lng between -180 and 180)
  );

comment on column public.recintos.lat is 'Latitud del recinto: punto de partida del agente «Sugerir orden» (opcional).';
comment on column public.recintos.lng is 'Longitud del recinto: punto de partida del agente «Sugerir orden» (opcional).';

-- ------------------------------------------------------------
-- 2) Distancia haversine en km (misma fórmula que el prototipo y la app)
-- ------------------------------------------------------------
create or replace function public.distancia_km(
  p_lat1 double precision, p_lng1 double precision,
  p_lat2 double precision, p_lng2 double precision
) returns double precision
language sql immutable parallel safe set search_path = public, pg_temp as $$
  select 2 * 6371.0088 * asin(sqrt(
    power(sin(radians(p_lat2 - p_lat1) / 2), 2)
    + cos(radians(p_lat1)) * cos(radians(p_lat2)) * power(sin(radians(p_lng2 - p_lng1) / 2), 2)
  ));
$$;

revoke execute on function public.distancia_km(double precision, double precision, double precision, double precision) from public, anon;
grant execute on function public.distancia_km(double precision, double precision, double precision, double precision) to authenticated;

-- ------------------------------------------------------------
-- 3) Historial de posiciones del chófer
-- ------------------------------------------------------------
create table if not exists public.ubicaciones_historial (
  id            bigint generated always as identity primary key,
  chofer_id     uuid not null references public.perfiles(id) on delete cascade,
  viaje_id      uuid not null references public.viajes(id) on delete cascade,
  lat           double precision not null check (lat between -90 and 90),
  lng           double precision not null check (lng between -180 and 180),
  registrado_en timestamptz not null default now()
);

create index if not exists ubicaciones_historial_chofer_idx
  on public.ubicaciones_historial (chofer_id, registrado_en desc);
create index if not exists ubicaciones_historial_viaje_idx
  on public.ubicaciones_historial (viaje_id, registrado_en);

comment on table public.ubicaciones_historial is
  'Recorrido del chófer SOLO durante viajes en ruta (1 punto cada 15 s como máximo). Retención: 30 días. Lectura: administración del recinto.';

alter table public.ubicaciones_historial enable row level security;

-- ¿El viaje pertenece al recinto de quien consulta? (o es superadmin)
create or replace function public.viaje_de_mi_recinto(p_viaje uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select
    public.mi_rol() = 'superadmin'
    or (
      public.mi_rol() in ('admin', 'logistica')
      and exists (
        select 1 from public.viajes v
        where v.id = p_viaje and v.recinto_id is not distinct from public.mi_recinto()
      )
    );
$$;

revoke execute on function public.viaje_de_mi_recinto(uuid) from public, anon;
grant execute on function public.viaje_de_mi_recinto(uuid) to authenticated;

drop policy if exists ae_ubicaciones_historial_select on public.ubicaciones_historial;
create policy ae_ubicaciones_historial_select on public.ubicaciones_historial
  for select to authenticated
  using (public.viaje_de_mi_recinto(viaje_id));

-- Nadie escribe desde la app: solo el trigger de abajo (SECURITY DEFINER).
revoke all on public.ubicaciones_historial from anon, authenticated;
grant select on public.ubicaciones_historial to authenticated;

-- Copia la posición al historial cuando el chófer tiene un viaje en ruta.
-- Usa la hora del servidor, no la que envía el teléfono.
create or replace function public.registrar_historial_ubicacion() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_viaje uuid;
  v_ultimo timestamptz;
begin
  select v.id into v_viaje
  from public.viajes v
  where v.chofer_id = new.chofer_id and v.estado = 'en_ruta'
  order by v.salida_at desc nulls last
  limit 1;

  if v_viaje is null then
    return null;  -- sin viaje en ruta no se guarda recorrido (privacidad del chófer)
  end if;

  select max(h.registrado_en) into v_ultimo
  from public.ubicaciones_historial h
  where h.chofer_id = new.chofer_id
    and h.registrado_en > now() - interval '1 minute';

  if v_ultimo is not null and v_ultimo > now() - interval '15 seconds' then
    return null;  -- límite de 1 punto cada 15 s
  end if;

  insert into public.ubicaciones_historial (chofer_id, viaje_id, lat, lng)
  values (new.chofer_id, v_viaje, new.lat, new.lng);

  return null;
end $$;

revoke execute on function public.registrar_historial_ubicacion() from public, anon, authenticated;

drop trigger if exists registrar_historial_ubicacion on public.ubicaciones;
create trigger registrar_historial_ubicacion
  after insert or update of lat, lng, actualizado on public.ubicaciones
  for each row execute function public.registrar_historial_ubicacion();

-- Retención: borra el recorrido con más de p_dias días (7 a 365).
create or replace function public.purgar_historial_ubicaciones(p_dias integer default 30) returns integer
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n integer;
begin
  if not public.contexto_servidor() and public.mi_rol() is distinct from 'superadmin' then
    raise exception 'Sin permiso';
  end if;
  if p_dias is null or p_dias < 7 or p_dias > 365 then
    raise exception 'La retención debe estar entre 7 y 365 días';
  end if;
  delete from public.ubicaciones_historial
  where registrado_en < now() - make_interval(days => p_dias);
  get diagnostics n = row_count;
  return n;
end $$;

revoke execute on function public.purgar_historial_ubicaciones(integer) from public, anon;
grant execute on function public.purgar_historial_ubicaciones(integer) to authenticated;

-- Si el proyecto tiene pg_cron (Database > Extensions), la purga queda diaria a las 04:15 UTC.
-- Sin pg_cron no falla: el superadmin puede ejecutarla a mano.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule(
      'ae_purgar_historial_ubicaciones',
      '15 4 * * *',
      'select public.purgar_historial_ubicaciones(30)'
    );
  end if;
exception when others then
  raise notice 'No se programó la purga automática: %', sqlerrm;
end $$;

-- ------------------------------------------------------------
-- 4) Velocidad calibrada del chófer (km/h) con su historial de 7 días.
--    Solo tramos en movimiento (3–90 km/h) entre puntos separados 5–120 s
--    del mismo viaje. Devuelve NULL con menos de 30 tramos.
--    Uso interno: la llaman eta_mi_guia e indicadores_gestion.
-- ------------------------------------------------------------
create or replace function public.velocidad_calibrada_kmh(p_chofer uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  with puntos as (
    select
      h.viaje_id, h.lat, h.lng, h.registrado_en,
      lag(h.viaje_id)      over w as viaje_prev,
      lag(h.lat)           over w as lat_prev,
      lag(h.lng)           over w as lng_prev,
      lag(h.registrado_en) over w as t_prev
    from public.ubicaciones_historial h
    where h.chofer_id = p_chofer
      and h.registrado_en > now() - interval '7 days'
    window w as (order by h.registrado_en)
  ),
  tramos as (
    select
      public.distancia_km(lat_prev, lng_prev, lat, lng) as km,
      extract(epoch from (registrado_en - t_prev)) / 3600.0 as horas
    from puntos
    where t_prev is not null
      and viaje_prev = viaje_id
      and registrado_en - t_prev between interval '5 seconds' and interval '120 seconds'
  ),
  en_movimiento as (
    select km, horas from tramos
    where horas > 0 and km / horas between 3 and 90
  )
  select case
    when count(*) >= 30 then least(60, greatest(5, round((sum(km) / sum(horas))::numeric, 1)))
  end
  from en_movimiento;
$$;

revoke execute on function public.velocidad_calibrada_kmh(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------
-- 5) RPC eta_mi_guia: hora estimada de llegada para el cliente dueño
--    ETA = Σ(dᵢ × 1,3 ÷ v) + (paradas antes) × 5 min, desde la última posición GPS.
-- ------------------------------------------------------------
create or replace function public.eta_mi_guia(p_guia uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  c_factor   constant numeric := 1.3;   -- factor de rodeo del prototipo
  c_servicio constant integer := 5;     -- minutos por parada previa
  c_vel_base constant numeric := 20;    -- km/h mientras no haya calibración
  g  public.guias;
  v  public.viajes;
  u  public.ubicaciones;
  r  record;
  v_lat double precision;
  v_lng double precision;
  v_km double precision := 0;
  v_antes integer := 0;
  v_sin_coord integer := 0;
  v_vel numeric;
  v_calibrada boolean;
  v_min integer;
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión para ver la hora estimada';
  end if;
  if public.mi_rol() is distinct from 'cliente' then
    raise exception 'Solo los clientes consultan la hora estimada de su envío';
  end if;

  select * into g from public.guias where id = p_guia and cliente_id = auth.uid();
  if not found then
    raise exception 'Guía no encontrada o no vinculada a tu cuenta';
  end if;

  if g.estado <> 'en_ruta' or g.viaje_id is null then
    return jsonb_build_object('disponible', false, 'motivo', 'no_en_ruta', 'estado', g.estado);
  end if;

  select * into v from public.viajes where id = g.viaje_id;
  if not found or v.estado <> 'en_ruta' or v.chofer_id is null then
    return jsonb_build_object('disponible', false, 'motivo', 'no_en_ruta', 'estado', g.estado);
  end if;

  -- Paradas pendientes antes de la mía (solo se cuentan; sus datos no salen de aquí)
  select count(*) into v_antes
  from public.guias x
  where x.viaje_id = v.id and x.estado = 'en_ruta'
    and x.orden_parada < g.orden_parada;

  if g.lat is null or g.lng is null then
    return jsonb_build_object(
      'disponible', false, 'motivo', 'sin_coordenadas',
      'paradas_antes', v_antes, 'estado', g.estado
    );
  end if;

  select * into u from public.ubicaciones where chofer_id = v.chofer_id;
  if not found then
    return jsonb_build_object(
      'disponible', false, 'motivo', 'sin_gps',
      'paradas_antes', v_antes, 'estado', g.estado,
      'destino_lat', g.lat, 'destino_lng', g.lng
    );
  end if;

  -- Recorrido: chófer → paradas previas con coordenadas → mi parada
  v_lat := u.lat;
  v_lng := u.lng;
  for r in
    select x.lat, x.lng
    from public.guias x
    where x.viaje_id = v.id and x.estado = 'en_ruta'
      and x.orden_parada < g.orden_parada
    order by x.orden_parada
  loop
    if r.lat is null or r.lng is null then
      v_sin_coord := v_sin_coord + 1;   -- cuenta su tiempo de servicio, no su distancia
    else
      v_km := v_km + public.distancia_km(v_lat, v_lng, r.lat, r.lng);
      v_lat := r.lat;
      v_lng := r.lng;
    end if;
  end loop;
  v_km := (v_km + public.distancia_km(v_lat, v_lng, g.lat, g.lng)) * c_factor;

  v_vel := public.velocidad_calibrada_kmh(v.chofer_id);
  v_calibrada := v_vel is not null;
  v_vel := coalesce(v_vel, c_vel_base);

  v_min := ceil((v_km / v_vel) * 60 + v_antes * c_servicio)::integer;

  return jsonb_build_object(
    'disponible', true,
    'paradas_antes', v_antes,
    'paradas_sin_coordenadas', v_sin_coord,
    'distancia_km', round(v_km::numeric, 2),
    'minutos', v_min,
    'eta', now() + make_interval(mins => v_min),
    'velocidad_kmh', v_vel,
    'velocidad_calibrada', v_calibrada,
    'servicio_min', c_servicio,
    'gps_actualizado', u.actualizado,
    'destino_lat', g.lat,
    'destino_lng', g.lng
  );
end $$;

revoke execute on function public.eta_mi_guia(uuid) from public, anon;
grant execute on function public.eta_mi_guia(uuid) to authenticated;

-- ------------------------------------------------------------
-- 6) RPC indicadores_gestion (tabla 13 del documento)
--    p_recinto NULL: el recinto propio (o todos, solo para superadmin).
--    Fechas en hora de Bolivia. Rango máximo: 366 días.
-- ------------------------------------------------------------
create or replace function public.indicadores_gestion(
  p_recinto uuid,
  p_desde date,
  p_hasta date
) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_rol text := public.mi_rol()::text;
  v_recinto uuid;
  v_todos boolean := false;
  v_recibidas jsonb;
  v_salidas jsonb;
  v_choferes jsonb;
  v_gps jsonb;
  v_dias jsonb;
begin
  if v_rol is null or v_rol not in ('admin', 'logistica', 'superadmin') then
    raise exception 'Sin permiso';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then
    raise exception 'Revisa el rango de fechas: la fecha final no puede ser anterior a la inicial';
  end if;
  if p_hasta - p_desde > 366 then
    raise exception 'El rango de fechas no puede superar un año';
  end if;

  if v_rol = 'superadmin' then
    v_recinto := p_recinto;
    v_todos := p_recinto is null;
  else
    v_recinto := public.mi_recinto();
    if v_recinto is null or (p_recinto is not null and p_recinto <> v_recinto) then
      raise exception 'Sin permiso';
    end if;
  end if;

  -- Guías recibidas en el período: volumen, incidencias y caja
  select jsonb_build_object(
    'total',        count(*),
    'entregadas',   count(*) filter (where estado = 'entregada'),
    'en_ruta',      count(*) filter (where estado = 'en_ruta'),
    'pendientes',   count(*) filter (where estado in ('enviada_a_logistica', 'asignada')),
    'incidencia',   count(*) filter (where estado = 'incidencia'),
    'pct_incidencia', case when count(*) > 0
      then round(100.0 * count(*) filter (where estado = 'incidencia') / count(*), 1) end,
    'cobrado',      coalesce(sum(costo) filter (where pagada), 0),
    'por_cobrar',   coalesce(sum(costo) filter (where not pagada), 0)
  ) into v_recibidas
  from public.guias
  where (v_todos or recinto_id = v_recinto)
    and fecha_recepcion between p_desde and p_hasta;

  -- Guías de viajes que salieron en el período: cumplimiento y tiempo de entrega
  select jsonb_build_object(
    'viajes',        count(distinct v.id),
    'guias_en_ruta', count(g.id),
    'entregadas',    count(g.id) filter (where g.estado = 'entregada'),
    'pct_entregas',  case when count(g.id) > 0
      then round(100.0 * count(g.id) filter (where g.estado = 'entregada') / count(g.id), 1) end,
    'tiempo_promedio_min', round(avg(extract(epoch from (g.entregada_at - v.salida_at)) / 60.0)
      filter (where g.estado = 'entregada' and g.entregada_at >= v.salida_at)::numeric, 1),
    'tiempo_mediana_min', round((percentile_cont(0.5) within group (
      order by extract(epoch from (g.entregada_at - v.salida_at)) / 60.0)
      filter (where g.estado = 'entregada' and g.entregada_at >= v.salida_at))::numeric, 1)
  ) into v_salidas
  from public.viajes v
  join public.guias g on g.viaje_id = v.id
  where (v_todos or v.recinto_id = v_recinto)
    and v.salida_at is not null
    and (v.salida_at at time zone 'America/La_Paz')::date between p_desde and p_hasta;

  -- Desempeño por chófer en el período (con la velocidad calibrada si existe)
  select coalesce(jsonb_agg(fila order by fila->>'nombre'), '[]'::jsonb) into v_choferes
  from (
    select jsonb_build_object(
      'chofer_id', p.id,
      'nombre', p.nombres || coalesce(' ' || p.apellidos, ''),
      'viajes', count(distinct v.id),
      'entregas', count(g.id) filter (where g.estado = 'entregada'),
      'tiempo_promedio_min', round(avg(extract(epoch from (g.entregada_at - v.salida_at)) / 60.0)
        filter (where g.estado = 'entregada' and g.entregada_at >= v.salida_at)::numeric, 1),
      'velocidad_kmh', public.velocidad_calibrada_kmh(p.id)
    ) as fila
    from public.viajes v
    join public.perfiles p on p.id = v.chofer_id
    left join public.guias g on g.viaje_id = v.id
    where (v_todos or v.recinto_id = v_recinto)
      and v.salida_at is not null
      and (v.salida_at at time zone 'America/La_Paz')::date between p_desde and p_hasta
    group by p.id, p.nombres, p.apellidos
  ) t;

  -- Frescura del GPS de los chóferes que están en ruta AHORA
  select jsonb_build_object(
    'en_ruta',   count(*),
    'con_senal', count(*) filter (where u.actualizado > now() - interval '60 seconds'),
    'sin_senal', count(*) filter (where u.actualizado is null or u.actualizado <= now() - interval '60 seconds'),
    'detalle', coalesce(jsonb_agg(jsonb_build_object(
      'chofer_id', p.id,
      'nombre', p.nombres || coalesce(' ' || p.apellidos, ''),
      'segundos', case when u.actualizado is not null
        then floor(extract(epoch from (now() - u.actualizado)))::integer end
    ) order by p.nombres), '[]'::jsonb)
  ) into v_gps
  from public.viajes v
  join public.perfiles p on p.id = v.chofer_id
  left join public.ubicaciones u on u.chofer_id = v.chofer_id
  where (v_todos or v.recinto_id = v_recinto)
    and v.estado = 'en_ruta';

  -- Serie diaria (recibidas y entregadas por día)
  select coalesce(jsonb_agg(jsonb_build_object(
    'fecha', d.dia,
    'recibidas', (select count(*) from public.guias g
                  where (v_todos or g.recinto_id = v_recinto) and g.fecha_recepcion = d.dia),
    'entregadas', (select count(*) from public.guias g
                   where (v_todos or g.recinto_id = v_recinto)
                     and g.entregada_at is not null
                     and (g.entregada_at at time zone 'America/La_Paz')::date = d.dia)
  ) order by d.dia), '[]'::jsonb) into v_dias
  from (
    select gs::date as dia
    from generate_series(p_desde::timestamp, p_hasta::timestamp, interval '1 day') as gs
  ) as d;

  return jsonb_build_object(
    'recinto_id', v_recinto,
    'desde', p_desde,
    'hasta', p_hasta,
    'recibidas', v_recibidas,
    'salidas', v_salidas,
    'choferes', v_choferes,
    'gps', v_gps,
    'por_dia', v_dias,
    'generado_en', now()
  );
end $$;

revoke execute on function public.indicadores_gestion(uuid, date, date) from public, anon;
grant execute on function public.indicadores_gestion(uuid, date, date) to authenticated;

-- ------------------------------------------------------------
-- 7) Recargar la caché de PostgREST (columnas y funciones nuevas)
-- ------------------------------------------------------------
notify pgrst, 'reload schema';

-- ------------------------------------------------------------
-- 8) Comprobación (opcional, solo lectura)
-- ------------------------------------------------------------
-- select column_name from information_schema.columns
--  where table_schema = 'public' and table_name = 'recintos' and column_name in ('lat', 'lng');
-- select tgname, tgenabled from pg_trigger where tgname = 'registrar_historial_ubicacion';
-- select proname, proacl from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--  where n.nspname = 'public'
--    and p.proname in ('eta_mi_guia', 'indicadores_gestion', 'purgar_historial_ubicaciones');

-- ============================================================
-- 014_ubicaciones_cliente.sql
-- ============================================================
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

-- ============================================================
-- 015_corregir_rol_enum.sql
-- ============================================================
-- ============================================================
-- [BE] Águila Envíos · Migración 015: corrección del tipo enum rol_usuario
-- Ejecutar DESPUÉS de 014_ubicaciones_cliente.sql. Es idempotente.
--
-- SÍNTOMAS QUE CORRIGE (los tres fallos reportados)
--   · "22P02: invalid input value for enum rol_usuario: \"\"" al crear guías.
--   · "Uno de los datos tiene un formato inválido (UUID o número)" al editar usuarios
--     (el navegador traduce cualquier 22P02 a ese mensaje).
--   · 500 "Database error creating new user" en la Edge Function crear-usuario.
--
-- CAUSA REAL
--   En el proyecto real `public.mi_rol()` devuelve el ENUM `public.rol_usuario`, pero
--   varias funciones estaban escritas así:
--
--       v_rol text := coalesce(public.mi_rol(), '');
--
--   PostgreSQL resuelve COALESCE por el tipo del primer argumento (el enum), así que
--   cuando `mi_rol()` es NULL intenta convertir el texto '' al enum y lanza 22P02.
--   El error ocurre al INICIALIZAR la variable, ANTES de que la función compruebe si la
--   llamada viene de service_role o del SQL Editor. Por eso:
--       · el trigger de perfiles rompía el alta de usuarios en Supabase Auth;
--       · el trigger de guías rompía la creación de guías;
--       · el trigger de perfiles rompía la edición de usuarios.
--
-- SOLUCIÓN
--   1) Se reescriben de forma segura TODAS las funciones de `public` que contienen el
--      patrón peligroso, forzando la conversión a texto: `public.mi_rol()::text`.
--      No se elimina ni se cambia `mi_rol()`: las políticas RLS dependen de ella.
--   2) Se recrean explícitamente las tres funciones críticas (perfiles, guías y alta
--      automática de perfil) para que el resultado no dependa del reemplazo textual.
--   3) Se garantiza que el trigger `on_auth_user_created` exista y esté habilitado.
-- ============================================================

-- ------------------------------------------------------------
-- 1) Reescritura segura y genérica de funciones con el patrón peligroso
--    (cubre también triggers antiguos que no estén en las migraciones actuales)
-- ------------------------------------------------------------
do $$
declare
  r record;
  v_def text;
  v_nuevo text;
begin
  for r in
    select p.oid, p.proname
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.prokind = 'f'
      and p.proname not in ('mi_rol', 'mi_recinto')
  loop
    begin
      v_def := pg_get_functiondef(r.oid);
      v_nuevo := v_def;

      -- v_rol <tipo> := coalesce(public.mi_rol(), '')  ->  v_rol text := coalesce(public.mi_rol()::text, '')
      v_nuevo := regexp_replace(
        v_nuevo,
        'v_rol[[:space:]]+[A-Za-z_][A-Za-z0-9_.]*[[:space:]]*:=[[:space:]]*coalesce\([[:space:]]*(public\.)?mi_rol\(\)[[:space:]]*,[[:space:]]*''''[[:space:]]*\)',
        'v_rol text := coalesce(public.mi_rol()::text, '''')',
        'gi'
      );

      -- v_rol <tipo> := public.mi_rol();  ->  v_rol text := public.mi_rol()::text;
      v_nuevo := regexp_replace(
        v_nuevo,
        'v_rol[[:space:]]+[A-Za-z_][A-Za-z0-9_.]*[[:space:]]*:=[[:space:]]*(public\.)?mi_rol\(\)[[:space:]]*;',
        'v_rol text := public.mi_rol()::text;',
        'gi'
      );

      -- Cualquier coalesce(mi_rol(), '') que quede en una expresión
      v_nuevo := regexp_replace(
        v_nuevo,
        'coalesce\([[:space:]]*(public\.)?mi_rol\(\)[[:space:]]*,[[:space:]]*''''[[:space:]]*\)',
        'coalesce(public.mi_rol()::text, '''')',
        'gi'
      );

      -- Inserción en auditoría: values (auth.uid(), public.mi_rol(), ...
      v_nuevo := regexp_replace(
        v_nuevo,
        'values[[:space:]]*\([[:space:]]*auth\.uid\(\)[[:space:]]*,[[:space:]]*(public\.)?mi_rol\(\)[[:space:]]*,',
        'values (auth.uid(), public.mi_rol()::text,',
        'gi'
      );

      if v_nuevo is distinct from v_def then
        execute v_nuevo;
        raise notice 'Corregida función public.%', r.proname;
      end if;
    exception when others then
      -- Nunca se aborta la migración por una función ajena; se avisa para revisarla.
      raise warning 'No se pudo corregir public.%: %', r.proname, sqlerrm;
    end;
  end loop;
end $$;

-- ------------------------------------------------------------
-- 2) Funciones críticas recreadas explícitamente
-- ------------------------------------------------------------

-- 2.1) Normalizador de nombres (lo usa handle_new_user)
create or replace function public.normalizar_nombre(p_texto text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select left(
    nullif(
      btrim(
        regexp_replace(
          regexp_replace(coalesce(p_texto, ''), '[^A-Za-zÁÉÍÓÚÜÑáéíóúüñ ]', '', 'g'),
          ' {2,}', ' ', 'g'
        )
      ),
      ''
    ),
    60
  );
$$;

revoke execute on function public.normalizar_nombre(text) from public, anon;
grant execute on function public.normalizar_nombre(text) to authenticated;

-- 2.2) Alta automática de perfil cuando Supabase Auth crea una cuenta.
--      Es tolerante con los metadatos y SIEMPRE crea rol cliente; el personal
--      lo asigna después la Edge Function crear-usuario con service_role.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_nombres text;
  v_apellidos text;
  v_telefono text;
begin
  v_nombres := public.normalizar_nombre(
    coalesce(new.raw_user_meta_data->>'nombres', new.raw_user_meta_data->>'full_name')
  );
  if v_nombres is null or length(v_nombres) < 2 then
    v_nombres := 'Usuario';
  end if;

  v_apellidos := public.normalizar_nombre(new.raw_user_meta_data->>'apellidos');
  if v_apellidos is not null and length(v_apellidos) < 2 then
    v_apellidos := null;
  end if;

  v_telefono := regexp_replace(coalesce(new.raw_user_meta_data->>'telefono', ''), '\D', '', 'g');
  if v_telefono !~ '^\d{7,15}$' then
    v_telefono := null;
  end if;

  insert into public.perfiles (id, nombres, apellidos, telefono, rol, activo)
  values (new.id, v_nombres, v_apellidos, v_telefono, 'cliente', true)
  on conflict (id) do nothing;

  return new;
end $$;

-- 2.3) Bitácora (se ejecuta en cada alta/edición de perfil, recinto y pago)
create or replace function public.registrar_auditoria() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_accion text := lower(tg_table_name) || '_' || lower(tg_op);
  v_entidad_id text;
  v_datos jsonb;
  v_antes jsonb;
  v_despues jsonb;
begin
  if tg_table_name = 'perfiles' then
    if tg_op = 'UPDATE' then
      if old.rol is not distinct from new.rol
         and old.recinto_id is not distinct from new.recinto_id
         and old.activo is not distinct from new.activo then
        return new;
      end if;
    end if;

    if tg_op in ('UPDATE', 'DELETE') then
      v_antes := jsonb_build_object('rol', old.rol, 'recinto_id', old.recinto_id, 'activo', old.activo);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
      v_despues := jsonb_build_object('rol', new.rol, 'recinto_id', new.recinto_id, 'activo', new.activo);
    end if;
    v_datos := jsonb_build_object('antes', v_antes, 'despues', v_despues);
    v_entidad_id := case when tg_op = 'DELETE' then old.id::text else new.id::text end;
  elsif tg_table_name = 'recintos' then
    if tg_op in ('UPDATE', 'DELETE') then
      v_antes := jsonb_build_object('nombre', old.nombre, 'departamento', old.departamento, 'activo', old.activo);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
      v_despues := jsonb_build_object('nombre', new.nombre, 'departamento', new.departamento, 'activo', new.activo);
    end if;
    v_datos := jsonb_build_object('antes', v_antes, 'despues', v_despues);
    v_entidad_id := case when tg_op = 'DELETE' then old.id::text else new.id::text end;
  elsif tg_table_name = 'pagos' then
    if tg_op in ('UPDATE', 'DELETE') then
      v_antes := jsonb_build_object('guia_id', old.guia_id, 'monto', old.monto, 'metodo', old.metodo);
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
      v_despues := jsonb_build_object('guia_id', new.guia_id, 'monto', new.monto, 'metodo', new.metodo);
    end if;
    v_datos := jsonb_build_object('antes', v_antes, 'despues', v_despues);
    v_entidad_id := case when tg_op = 'DELETE' then old.guia_id::text else new.guia_id::text end;
  end if;

  insert into public.auditoria (actor_id, actor_rol, accion, entidad, entidad_id, datos)
  values (auth.uid(), public.mi_rol()::text, v_accion, tg_table_name, v_entidad_id, v_datos);

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end $$;

-- 2.4) Trigger anti-suplantación de guías
create or replace function public.proteger_guia_cliente() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if v_rol in ('superadmin', 'admin', 'recepcion', 'logistica') then
      return new;
    end if;
    raise exception 'No tienes permiso para crear guías';
  end if;

  if tg_op = 'DELETE' then
    if v_rol in ('superadmin', 'admin') then
      return old;
    end if;
    raise exception 'No tienes permiso para eliminar guías';
  end if;

  -- UPDATE: única vía permitida a un cliente (vincular_guia_codigo).
  if coalesce(current_setting('ae.vinculando_guia', true), 'off') = 'on'
     and new.cliente_id is not distinct from auth.uid()
     and new.id is not distinct from old.id
     and new.numero is not distinct from old.numero
     and new.recinto_id is not distinct from old.recinto_id
     and new.remitente is not distinct from old.remitente
     and new.destinatario is not distinct from old.destinatario
     and new.telefono_destinatario is not distinct from old.telefono_destinatario
     and new.direccion_entrega is not distinct from old.direccion_entrega
     and new.lat is not distinct from old.lat
     and new.lng is not distinct from old.lng
     and new.cantidad_paquetes is not distinct from old.cantidad_paquetes
     and new.peso_kg is not distinct from old.peso_kg
     and new.costo is not distinct from old.costo
     and new.pagada is not distinct from old.pagada
     and new.estado is not distinct from old.estado
     and new.fecha_recepcion is not distinct from old.fecha_recepcion
     and new.viaje_id is not distinct from old.viaje_id
     and new.orden_parada is not distinct from old.orden_parada
     and new.entregada_at is not distinct from old.entregada_at
     and new.codigo_rastreo is not distinct from old.codigo_rastreo
     and new.created_at is not distinct from old.created_at then
    return new;
  end if;

  if v_rol in ('superadmin', 'admin', 'recepcion', 'logistica', 'chofer') then
    return new;
  end if;

  raise exception 'No tienes permiso para modificar guías';
end $$;

-- 2.5) Trigger anti-escalada de privilegios en perfiles
create or replace function public.proteger_perfil_privilegios() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
  v_recinto uuid := public.mi_recinto()::uuid;
begin
  -- service_role / SQL Editor / conexiones internas (incluye el alta desde Auth)
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if v_rol = 'superadmin' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if v_rol = 'admin' then
    if tg_op = 'INSERT' then
      if new.rol in ('superadmin', 'admin') then
        raise exception 'Solo un superadmin puede crear administradores';
      end if;
      if v_recinto is not null and new.recinto_id is distinct from v_recinto then
        raise exception 'Solo puedes crear usuarios en tu recinto';
      end if;
      return new;
    end if;

    if tg_op = 'DELETE' then
      if old.rol in ('superadmin', 'admin') then
        raise exception 'Solo un superadmin puede eliminar administradores';
      end if;
      if v_recinto is not null and old.recinto_id is distinct from v_recinto then
        raise exception 'Solo puedes eliminar usuarios de tu recinto';
      end if;
      return old;
    end if;

    if old.rol in ('superadmin', 'admin') and old.id is distinct from auth.uid() then
      raise exception 'Solo un superadmin puede gestionar administradores';
    end if;
    if new.rol in ('superadmin', 'admin') and new.rol is distinct from old.rol then
      raise exception 'Solo un superadmin puede asignar roles administrativos';
    end if;
    if v_recinto is not null
       and (old.recinto_id is distinct from v_recinto or new.recinto_id is distinct from v_recinto) then
      raise exception 'Solo puedes gestionar usuarios de tu recinto';
    end if;
    if old.id = auth.uid()
       and (new.id is distinct from old.id
            or new.rol is distinct from old.rol
            or new.activo is distinct from old.activo
            or new.recinto_id is distinct from old.recinto_id) then
      raise exception 'No puedes cambiar tu propio rol, estado o recinto';
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if coalesce(current_setting('ae.reparando_perfil', true), 'off') = 'on'
       and new.id = auth.uid()
       and new.rol = 'cliente'
       and new.activo is true then
      return new;
    end if;
    raise exception 'No tienes permiso para crear perfiles';
  end if;

  if tg_op = 'DELETE' then
    raise exception 'No tienes permiso para eliminar perfiles';
  end if;

  if new.id is distinct from old.id
     or new.rol is distinct from old.rol
     or new.activo is distinct from old.activo
     or new.recinto_id is distinct from old.recinto_id then
    raise exception 'No puedes cambiar tu rol, estado o recinto';
  end if;

  if old.id is distinct from auth.uid() then
    raise exception 'Solo puedes editar tu propio perfil';
  end if;

  return new;
end $$;

-- 2.6) Trigger de ubicaciones del chófer
create or replace function public.proteger_ubicacion_chofer() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if v_rol not in ('chofer', 'logistica', 'admin', 'superadmin') then
    raise exception 'No tienes permiso para actualizar ubicaciones';
  end if;

  if tg_op = 'DELETE' then
    if v_rol = 'chofer' and old.chofer_id is distinct from auth.uid() then
      raise exception 'Solo puedes borrar tu propia ubicación';
    end if;
    return old;
  end if;

  if v_rol = 'chofer' and new.chofer_id is distinct from auth.uid() then
    raise exception 'Solo puedes reportar tu propia ubicación';
  end if;

  return new;
end $$;

-- 2.7) Trigger de viajes (un chófer no puede reasignarse viajes)
create or replace function public.proteger_viaje_chofer() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
  v_recinto uuid := public.mi_recinto()::uuid;
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if v_rol not in ('superadmin', 'admin', 'logistica') then
      raise exception 'No tienes permiso para crear viajes';
    end if;
    if v_rol in ('admin', 'logistica')
       and v_recinto is not null
       and new.recinto_id is distinct from v_recinto then
      raise exception 'Solo puedes crear viajes en tu recinto';
    end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if v_rol not in ('superadmin', 'admin') then
      raise exception 'No tienes permiso para eliminar viajes';
    end if;
    return old;
  end if;

  if v_rol in ('superadmin', 'admin', 'logistica') then
    if v_rol in ('admin', 'logistica')
       and v_recinto is not null
       and (old.recinto_id is distinct from v_recinto or new.recinto_id is distinct from v_recinto) then
      raise exception 'Solo puedes gestionar viajes de tu recinto';
    end if;
    return new;
  end if;

  if v_rol = 'chofer' then
    if new.chofer_id is distinct from old.chofer_id
       or new.recinto_id is distinct from old.recinto_id
       or new.creado_por is distinct from old.creado_por then
      raise exception 'No puedes reasignar el chófer, el recinto ni el creador del viaje';
    end if;
    if old.chofer_id is distinct from auth.uid() then
      raise exception 'Solo puedes actualizar tus propios viajes';
    end if;
    return new;
  end if;

  raise exception 'No tienes permiso para modificar viajes';
end $$;

-- 2.8) Trigger de pagos
create or replace function public.proteger_pago() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rol text := coalesce(public.mi_rol()::text, '');
begin
  if public.contexto_servidor() then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if v_rol in ('superadmin', 'admin', 'recepcion') then
      if v_rol = 'recepcion' then
        new.cobrado_por := auth.uid();
      end if;
      return new;
    end if;
    raise exception 'No tienes permiso para registrar pagos';
  end if;

  if tg_op = 'DELETE' then
    if v_rol in ('superadmin', 'admin') then
      return old;
    end if;
    raise exception 'No tienes permiso para eliminar pagos';
  end if;

  if v_rol in ('superadmin', 'admin') then
    return new;
  end if;
  raise exception 'No tienes permiso para modificar pagos';
end $$;

-- ------------------------------------------------------------
-- 3) Triggers: se recrean para asegurar que apuntan a las funciones corregidas
-- ------------------------------------------------------------
drop trigger if exists proteger_perfil_privilegios on public.perfiles;
create trigger proteger_perfil_privilegios
  before insert or update or delete on public.perfiles
  for each row execute function public.proteger_perfil_privilegios();

drop trigger if exists proteger_guia_cliente on public.guias;
create trigger proteger_guia_cliente
  before insert or update or delete on public.guias
  for each row execute function public.proteger_guia_cliente();

-- Alta automática de perfil: se retiran TODOS los triggers duplicados de auth.users
-- que creen perfiles (aunque tengan otro nombre o una versión antigua que exija
-- metadatos distintos). Si se dejara uno antiguo, seguiría rompiendo el alta.
do $$
declare
  r record;
begin
  for r in
    select t.tgname
    from pg_trigger t
    join pg_proc p on p.oid = t.tgfoid
    where t.tgrelid = 'auth.users'::regclass
      and not t.tgisinternal
      and t.tgname <> 'on_auth_user_created'
      and (
        p.proname = 'handle_new_user'
        or p.prosrc ilike '%insert into public.perfiles%'
        or p.prosrc ilike '%insert into perfiles%'
      )
  loop
    begin
      execute format('drop trigger if exists %I on auth.users', r.tgname);
      raise notice 'Retirado trigger duplicado % de auth.users', r.tgname;
    exception when others then
      raise warning 'No se pudo retirar el trigger %.%: %', 'auth.users', r.tgname, sqlerrm;
    end;
  end loop;

  begin
    execute 'drop trigger if exists on_auth_user_created on auth.users';
    execute 'create trigger on_auth_user_created after insert on auth.users '
         || 'for each row execute function public.handle_new_user()';
    raise notice 'Trigger on_auth_user_created asegurado';
  exception when others then
    -- Sin permiso sobre auth.users: la Edge Function sigue pudiendo crear el perfil
    -- con su upsert, así que se avisa y se continúa.
    raise warning 'No se pudo crear on_auth_user_created: %', sqlerrm;
  end;
end $$;

-- ------------------------------------------------------------
-- 4) Recargar la caché de PostgREST (para que use las funciones nuevas)
-- ------------------------------------------------------------
notify pgrst, 'reload schema';

-- ------------------------------------------------------------
-- 5) Verificación (todo debe salir en false / enabled)
-- ------------------------------------------------------------
-- Tipo de retorno de mi_rol(): si es rol_usuario, esta migración es la que hacía falta.
select p.proname, pg_get_function_result(p.oid) as tipo_retorno
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname in ('mi_rol', 'mi_recinto')
order by p.proname;

-- Ninguna función debe conservar el patrón que lanzaba 22P02.
select p.proname,
       strpos(p.prosrc, 'coalesce(public.mi_rol(), '''')') > 0 as patron_peligroso,
       strpos(p.prosrc, 'v_rol text := public.mi_rol();') > 0 as asignacion_peligrosa
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.prokind = 'f'
order by p.proname;

-- Triggers críticos habilitados.
select tgname, tgenabled
from pg_trigger
where tgrelid in ('public.perfiles'::regclass, 'public.guias'::regclass)
  and not tgisinternal
order by tgname;

-- ============================================================
-- Endurecimiento final: anon (visitante sin sesión) no usa tablas, vistas, secuencias ni
-- funciones de public. Toda la app requiere iniciar sesión; el registro va por Supabase Auth.
-- ============================================================
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke execute on all functions in schema public from public, anon;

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

-- Esquema base (cada columna debe ser true)
select
  to_regclass('public.guias') is not null                         as tabla_guias,
  to_regprocedure('public.guias_disponibles(uuid)') is not null    as guias_disponibles,
  exists (select 1 from pg_trigger where tgname = 'registrar_estado_guia') as trigger_historial,
  exists (select 1 from pg_trigger where tgname = 'on_auth_user_created')  as alta_automatica_perfil,
  (select bool_and(c.relrowsecurity) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r')                 as rls_en_todas_las_tablas,
  not has_table_privilege('anon', 'public.guias', 'SELECT')        as anon_sin_acceso;
