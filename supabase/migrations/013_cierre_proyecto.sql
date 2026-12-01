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
