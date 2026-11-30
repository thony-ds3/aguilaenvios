-- ============================================================
-- [BE · BASE DE DATOS] SOLO PARA PRUEBAS LOCALES. NO EJECUTAR EN SUPABASE.
-- Pruebas de la migración 013 (y del flujo 002–012 que usa) por rol.
-- Cada bloque imprime "OK ..." o aborta con "FALLO ...". Lo ejecuta scripts/probar-sql.sh.
-- ============================================================
\set ON_ERROR_STOP 1
\pset pager off

-- Ayudantes de prueba: "entrar como" un usuario autenticado vía PostgREST, y volver al servidor
create or replace function pg_temp.como(p_id uuid) returns void language sql as $$
  select set_config('request.jwt.claim.sub', p_id::text, false),
         set_config('request.jwt.claim.role', 'authenticated', false),
         set_config('request.method', 'POST', false);
$$;
create or replace function pg_temp.servidor() returns void language sql as $$
  select set_config('request.jwt.claim.sub', '', false),
         set_config('request.jwt.claim.role', '', false),
         set_config('request.method', '', false);
$$;

-- ---------- Datos: 2 recintos, personal, 2 clientes ----------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000000001', 'super@x', '{"full_name":"Sara"}'),
  ('00000000-0000-0000-0000-000000000002', 'recep@x', '{"full_name":"Rene"}'),
  ('00000000-0000-0000-0000-000000000003', 'logi@x',  '{"full_name":"Luis"}'),
  ('00000000-0000-0000-0000-000000000004', 'chofer@x','{"full_name":"Carlos","apellidos":"Mamani"}'),
  ('00000000-0000-0000-0000-000000000005', 'ana@x',   '{"full_name":"Ana"}'),
  ('00000000-0000-0000-0000-000000000006', 'beto@x',  '{"full_name":"Beto"}'),
  ('00000000-0000-0000-0000-000000000007', 'logi2@x', '{"full_name":"Lucia"}');

insert into recintos (id, nombre, departamento) values
  ('10000000-0000-0000-0000-000000000001', 'Recinto Central', 'La Paz'),
  ('10000000-0000-0000-0000-000000000002', 'Recinto Norte', 'La Paz');

update perfiles set rol = 'superadmin' where id = '00000000-0000-0000-0000-000000000001';
update perfiles set rol = 'recepcion', recinto_id = '10000000-0000-0000-0000-000000000001' where id = '00000000-0000-0000-0000-000000000002';
update perfiles set rol = 'logistica', recinto_id = '10000000-0000-0000-0000-000000000001' where id = '00000000-0000-0000-0000-000000000003';
update perfiles set rol = 'chofer',    recinto_id = '10000000-0000-0000-0000-000000000001' where id = '00000000-0000-0000-0000-000000000004';
update perfiles set rol = 'logistica', recinto_id = '10000000-0000-0000-0000-000000000002' where id = '00000000-0000-0000-0000-000000000007';

select 'OK perfiles creados por handle_new_user: ' || count(*) from perfiles;

-- ---------- Recinto con coordenadas (superadmin) y regla lat/lng juntas ----------
select pg_temp.como('00000000-0000-0000-0000-000000000001');
set role authenticated;
update recintos set lat = -16.4990, lng = -68.1350 where id = '10000000-0000-0000-0000-000000000001';
do $$ begin
  update recintos set lat = -16.5, lng = null where id = '10000000-0000-0000-0000-000000000002';
  raise exception 'FALLO: aceptó lat sin lng';
exception when check_violation then raise notice 'OK recintos_coordenadas_check rechaza lat sin lng';
end $$;
reset role;

-- ---------- Recepción registra 4 guías (número y código los genera la base) ----------
select pg_temp.como('00000000-0000-0000-0000-000000000002');
set role authenticated;
insert into guias (recinto_id, remitente, destinatario, direccion_entrega, lat, lng, peso_kg, costo) values
  ('10000000-0000-0000-0000-000000000001', 'Tienda', 'Destino Uno',  'Calle 1', -16.5000, -68.1300, 1, 10),
  ('10000000-0000-0000-0000-000000000001', 'Tienda', 'Destino Dos',  'Calle 2', -16.5050, -68.1250, 1, 12),
  ('10000000-0000-0000-0000-000000000001', 'Tienda', 'Destino Tres', 'Calle 3', -16.5100, -68.1200, 2, 15),
  ('10000000-0000-0000-0000-000000000001', 'Tienda', 'Destino Cuatro','Calle 4', null, null, 1, 9);
insert into pagos (guia_id, monto, metodo)
  select id, costo, 'efectivo' from guias where destinatario in ('Destino Uno', 'Destino Tres');
reset role;
select pg_temp.servidor();
select 'OK guías: ' || string_agg(numero, ', ' order by numero) from guias;

-- Ana (cliente) es dueña de la guía 3; Beto de la 1
update guias set cliente_id = '00000000-0000-0000-0000-000000000005' where destinatario = 'Destino Tres';
update guias set cliente_id = '00000000-0000-0000-0000-000000000006' where destinatario = 'Destino Uno';

-- ---------- Logística arma el viaje y lo marca en ruta ----------
select pg_temp.como('00000000-0000-0000-0000-000000000003');
set role authenticated;
insert into viajes (id, recinto_id, fecha_viaje)
  values ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', (now() at time zone 'America/La_Paz')::date);
select agregar_guias_a_viaje('20000000-0000-0000-0000-000000000001', array(select id from guias order by numero));
select asignar_chofer('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000004');
-- Orden fijo (las 4 guías se crearon en el mismo instante): Uno, Dos, Tres, Cuatro
select reordenar_paradas('20000000-0000-0000-0000-000000000001', array[
  (select id from guias where destinatario = 'Destino Uno'),
  (select id from guias where destinatario = 'Destino Dos'),
  (select id from guias where destinatario = 'Destino Tres'),
  (select id from guias where destinatario = 'Destino Cuatro')]);

-- El chófer comparte GPS ANTES de salir: no debe guardarse historial
reset role;
select pg_temp.como('00000000-0000-0000-0000-000000000004');
set role authenticated;
insert into ubicaciones (chofer_id, lat, lng) values ('00000000-0000-0000-0000-000000000004', -16.4990, -68.1350)
  on conflict (chofer_id) do update set lat = excluded.lat, lng = excluded.lng, actualizado = now();
reset role;
select pg_temp.servidor();
do $$ begin
  if (select count(*) from ubicaciones_historial) <> 0 then
    raise exception 'FALLO: guardó recorrido sin viaje en ruta';
  end if;
  raise notice 'OK sin viaje en ruta no se guarda historial';
end $$;

select pg_temp.como('00000000-0000-0000-0000-000000000003');
set role authenticated;
select marcar_en_ruta('20000000-0000-0000-0000-000000000001');
reset role;

-- ---------- GPS en ruta: 3 envíos seguidos → 1 punto (límite de 15 s) ----------
select pg_temp.como('00000000-0000-0000-0000-000000000004');
set role authenticated;
insert into ubicaciones (chofer_id, lat, lng) values ('00000000-0000-0000-0000-000000000004', -16.4991, -68.1349)
  on conflict (chofer_id) do update set lat = excluded.lat, lng = excluded.lng, actualizado = now();
update ubicaciones set lat = -16.4992, actualizado = now() where chofer_id = '00000000-0000-0000-0000-000000000004';
update ubicaciones set lat = -16.4993, actualizado = now() where chofer_id = '00000000-0000-0000-0000-000000000004';
do $$ begin
  -- El chófer NO puede leer ni escribir el historial
  begin
    insert into ubicaciones_historial (chofer_id, viaje_id, lat, lng)
      values ('00000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000001', 0, 0);
    raise exception 'FALLO: el chófer escribió en el historial';
  exception when insufficient_privilege then raise notice 'OK el chófer no puede escribir el historial';
  end;
  if (select count(*) from ubicaciones_historial) <> 0 then
    raise exception 'FALLO: el chófer ve el historial';
  end if;
  raise notice 'OK el chófer no lee el historial';
end $$;
reset role;
select pg_temp.servidor();
do $$ begin
  if (select count(*) from ubicaciones_historial) <> 1 then
    raise exception 'FALLO: se esperaba 1 punto y hay %', (select count(*) from ubicaciones_historial);
  end if;
  raise notice 'OK límite de 1 punto cada 15 s';
end $$;

-- ---------- ETA para Ana (dueña de la guía 3, parada 3) ----------
select pg_temp.como('00000000-0000-0000-0000-000000000005');
set role authenticated;
\echo '--- eta_mi_guia de Ana (sin calibración: 20 km/h) ---'
select jsonb_pretty(eta_mi_guia((select id from guias where destinatario = 'Destino Tres')));
do $$
declare r jsonb;
begin
  r := eta_mi_guia((select id from guias where destinatario = 'Destino Tres'));
  if not (r->>'disponible')::boolean then raise exception 'FALLO: ETA no disponible: %', r; end if;
  if (r->>'paradas_antes')::int <> 2 then raise exception 'FALLO: paradas_antes = %', r->>'paradas_antes'; end if;
  if (r->>'velocidad_kmh')::numeric <> 20 then raise exception 'FALLO: velocidad base distinta de 20'; end if;
  -- La respuesta no puede traer datos de otras guías
  if r::text ~* 'Destino Uno|Destino Dos|Calle 1|Calle 2|-68\.13[^5]|-68\.125' then
    raise exception 'FALLO: la ETA filtra datos de otras guías: %', r;
  end if;
  raise notice 'OK ETA de Ana: % min, % km, % paradas antes, sin datos ajenos',
    r->>'minutos', r->>'distancia_km', r->>'paradas_antes';
  -- Ana NO ve el historial de posiciones ni puede consultar indicadores
  if (select count(*) from ubicaciones_historial) <> 0 then raise exception 'FALLO: el cliente ve el historial'; end if;
  begin
    perform indicadores_gestion(null, current_date - 7, current_date);
    raise exception 'FALLO: el cliente obtuvo indicadores';
  exception when raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK el cliente no obtiene indicadores (%).', sqlerrm;
  end;
  -- Ana no puede pedir la ETA de la guía de Beto
  begin
    perform eta_mi_guia((select g.id from guias g where g.destinatario = 'Destino Uno'));
    raise exception 'FALLO: Ana obtuvo la ETA de una guía ajena';
  exception when raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK guía ajena rechazada: %', sqlerrm;
  end;
  begin
    perform purgar_historial_ubicaciones(30);
    raise exception 'FALLO: el cliente purgó el historial';
  exception when raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK el cliente no puede purgar';
  end;
end $$;
reset role;

-- La guía de Beto no es visible por el SELECT de Ana, así que su id llega NULL: se prueba con el id real
select pg_temp.servidor();
select set_config('ae.guia_beto', (select id::text from guias where destinatario = 'Destino Uno'), false);
select pg_temp.como('00000000-0000-0000-0000-000000000005');
set role authenticated;
do $$ begin
  perform eta_mi_guia(current_setting('ae.guia_beto')::uuid);
  raise exception 'FALLO: Ana obtuvo la ETA de la guía de Beto';
exception when raise_exception then
  if sqlerrm like 'FALLO%' then raise; end if;
  raise notice 'OK ETA de guía ajena (id real) rechazada: %', sqlerrm;
end $$;
reset role;

-- ---------- Calibración: 40 tramos de 10 s a ~25 km/h en el historial ----------
select pg_temp.servidor();
insert into ubicaciones_historial (chofer_id, viaje_id, lat, lng, registrado_en)
select '00000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000001',
       -16.4990 - i * (0.0694 / 111.195), -68.1350,             -- 69,4 m cada 10 s ≈ 25 km/h
       now() - interval '1 hour' + make_interval(secs => i * 10)
from generate_series(1, 41) as i;
do $$
declare v numeric := velocidad_calibrada_kmh('00000000-0000-0000-0000-000000000004');
begin
  if v is null or v < 24 or v > 26 then raise exception 'FALLO: velocidad calibrada = %', v; end if;
  raise notice 'OK velocidad calibrada = % km/h', v;
end $$;

select pg_temp.como('00000000-0000-0000-0000-000000000005');
set role authenticated;
do $$
declare r jsonb := eta_mi_guia((select id from guias where destinatario = 'Destino Tres'));
begin
  if not (r->>'velocidad_calibrada')::boolean then raise exception 'FALLO: no usó la velocidad calibrada'; end if;
  raise notice 'OK ETA con velocidad calibrada: % km/h → % min', r->>'velocidad_kmh', r->>'minutos';
end $$;
reset role;

-- ---------- Logística: lee el historial de SU recinto e indicadores ----------
select pg_temp.como('00000000-0000-0000-0000-000000000003');
set role authenticated;
do $$
declare r jsonb;
begin
  if (select count(*) from ubicaciones_historial) = 0 then raise exception 'FALLO: logística no ve el historial'; end if;
  raise notice 'OK logística ve % puntos de su recinto', (select count(*) from ubicaciones_historial);
  r := indicadores_gestion(null, current_date - 7, current_date);
  if (r->'recibidas'->>'total')::int <> 4 then raise exception 'FALLO: total = %', r->'recibidas'->>'total'; end if;
  if (r->'recibidas'->>'cobrado')::numeric <> 25 then raise exception 'FALLO: cobrado = %', r->'recibidas'->>'cobrado'; end if;
  if (r->'recibidas'->>'por_cobrar')::numeric <> 21 then raise exception 'FALLO: por cobrar = %', r->'recibidas'->>'por_cobrar'; end if;
  if (r->'gps'->>'en_ruta')::int <> 1 then raise exception 'FALLO: gps en ruta = %', r->'gps'->>'en_ruta'; end if;
  raise notice 'OK indicadores de logística: total %, cobrado %, por cobrar %',
    r->'recibidas'->>'total', r->'recibidas'->>'cobrado', r->'recibidas'->>'por_cobrar';
  begin
    perform indicadores_gestion('10000000-0000-0000-0000-000000000002', current_date - 7, current_date);
    raise exception 'FALLO: logística consultó otro recinto';
  exception when raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK logística no consulta otro recinto';
  end;
  begin
    perform indicadores_gestion(null, current_date, current_date - 1);
    raise exception 'FALLO: aceptó un rango invertido';
  exception when raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK rango invertido rechazado';
  end;
end $$;
reset role;

-- Logística de OTRO recinto no ve el historial
select pg_temp.como('00000000-0000-0000-0000-000000000007');
set role authenticated;
do $$ begin
  if (select count(*) from ubicaciones_historial) <> 0 then raise exception 'FALLO: otro recinto ve el historial'; end if;
  raise notice 'OK logística de otro recinto no ve el historial';
end $$;
reset role;

-- ---------- Entregas: el chófer confirma 1 y 2; la ETA de Ana baja a 0 paradas antes ----------
select pg_temp.como('00000000-0000-0000-0000-000000000004');
set role authenticated;
select confirmar_entrega((select id from guias where destinatario = 'Destino Uno'));
select confirmar_entrega((select id from guias where destinatario = 'Destino Dos'));
reset role;
select pg_temp.como('00000000-0000-0000-0000-000000000005');
set role authenticated;
do $$
declare r jsonb := eta_mi_guia((select id from guias where destinatario = 'Destino Tres'));
begin
  if (r->>'paradas_antes')::int <> 0 then raise exception 'FALLO: paradas_antes tras entregar = %', r->>'paradas_antes'; end if;
  raise notice 'OK tras dos entregas, Ana es la próxima parada (% min)', r->>'minutos';
end $$;
reset role;

-- ---------- Superadmin: indicadores de todos los recintos y purga ----------
select pg_temp.como('00000000-0000-0000-0000-000000000001');
set role authenticated;
\echo '--- indicadores_gestion (superadmin, todos los recintos) ---'
select jsonb_pretty(indicadores_gestion(null, current_date - 2, current_date) - 'por_dia');
do $$
declare n integer;
begin
  n := purgar_historial_ubicaciones(30);
  raise notice 'OK superadmin purgó % puntos con más de 30 días', n;
  begin
    perform purgar_historial_ubicaciones(1);
    raise exception 'FALLO: aceptó retención de 1 día';
  exception when raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK retención mínima de 7 días';
  end;
end $$;
reset role;

-- ---------- anon no ejecuta nada nuevo ----------
select pg_temp.servidor();
do $$
declare f text;
begin
  foreach f in array array['eta_mi_guia(uuid)', 'indicadores_gestion(uuid,date,date)',
                           'purgar_historial_ubicaciones(integer)', 'velocidad_calibrada_kmh(uuid)',
                           'registrar_historial_ubicacion()'] loop
    if has_function_privilege('anon', 'public.' || f, 'execute') then
      raise exception 'FALLO: anon puede ejecutar %', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'public.velocidad_calibrada_kmh(uuid)', 'execute') then
    raise exception 'FALLO: authenticated ejecuta velocidad_calibrada_kmh directamente';
  end if;
  if has_table_privilege('anon', 'public.ubicaciones_historial', 'select') then
    raise exception 'FALLO: anon lee el historial';
  end if;
  if exists (select 1 from pg_publication_tables where tablename = 'ubicaciones_historial') then
    raise exception 'FALLO: el historial está en Realtime';
  end if;
  raise notice 'OK permisos: anon sin acceso; historial fuera de Realtime';
end $$;

\echo 'TODAS LAS PRUEBAS TERMINARON'
