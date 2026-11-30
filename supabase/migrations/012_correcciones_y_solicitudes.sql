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
