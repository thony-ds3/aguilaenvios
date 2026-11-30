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
