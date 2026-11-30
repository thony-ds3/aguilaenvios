-- ============================================================
-- [BE · BASE DE DATOS] SOLO PARA PRUEBAS LOCALES. NO EJECUTAR EN SUPABASE.
-- Pruebas del esquema base reconstruido (instalacion_nueva/00_esquema_base.sql).
-- Se ejecuta DESPUÉS de 10_pruebas_013.sql sobre la misma base (reutiliza sus usuarios:
-- 01 superadmin, 02 recepción, 03 logística, 04 chófer, 05 Ana y 06 Beto clientes,
-- 07 logística de otro recinto). Cada bloque imprime "OK ..." o aborta con "FALLO ...".
-- ============================================================
\set ON_ERROR_STOP 1
\pset pager off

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

-- Datos extra: una guía del recinto Norte y un chófer de ese recinto
select pg_temp.servidor();
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000000008', 'chofer2@x', '{"full_name":"Nora"}');
update perfiles set rol = 'chofer', recinto_id = '10000000-0000-0000-0000-000000000002'
  where id = '00000000-0000-0000-0000-000000000008';
insert into guias (recinto_id, remitente, destinatario, direccion_entrega, peso_kg, costo)
  values ('10000000-0000-0000-0000-000000000002', 'Tienda Norte', 'Destino Norte', 'Calle Norte 9', 1, 5);
insert into viajes (id, recinto_id, fecha_viaje)
  values ('20000000-0000-0000-0000-000000000009', '10000000-0000-0000-0000-000000000001', current_date);

do $$ begin
  if (select min(numero) from guias) <> 'AE-000001' then
    raise exception 'FALLO: la primera guía es % (la numeración salta)', (select min(numero) from guias);
  end if;
  raise notice 'OK numeración: la primera guía de una base nueva es AE-000001';
  if not (select pagada from guias where destinatario = 'Destino Uno') then
    raise exception 'FALLO: el pago no marcó la guía como pagada';
  end if;
  raise notice 'OK el trigger de pagos marca la guía como pagada';
end $$;

-- ---------- Cliente (Beto) ----------
select pg_temp.como('00000000-0000-0000-0000-000000000006');
set role authenticated;
do $$
declare n integer;
begin
  select count(*) into n from guias;
  if n <> 1 then raise exception 'FALLO: Beto ve % guías (debe ver solo la suya)', n; end if;
  if exists (select 1 from guias where destinatario = 'Destino Tres') then raise exception 'FALLO: Beto ve la guía de Ana'; end if;
  raise notice 'OK el cliente solo ve su guía';

  select count(*) into n from perfiles;
  if n <> 1 then raise exception 'FALLO: Beto ve % perfiles', n; end if;
  raise notice 'OK el cliente solo ve su perfil';

  select count(*) into n from historial h join guias g on g.id = h.guia_id where g.destinatario = 'Destino Tres';
  if n <> 0 then raise exception 'FALLO: Beto ve el historial de Ana'; end if;
  if (select count(*) from historial) = 0 then raise exception 'FALLO: Beto no ve el historial de su guía'; end if;
  raise notice 'OK historial: el cliente ve el de su guía y no el ajeno';

  update guias set costo = 0 where destinatario = 'Destino Uno';
  if (select costo from guias where destinatario = 'Destino Uno') = 0 then raise exception 'FALLO: el cliente cambió el costo'; end if;
  raise notice 'OK el cliente no puede modificar su guía';

  begin
    insert into guias (recinto_id, remitente, destinatario, direccion_entrega, peso_kg, costo)
      values ('10000000-0000-0000-0000-000000000001', 'Beto', 'Alguien', 'Calle falsa 1', 1, 1);
    raise exception 'FALLO: el cliente creó una guía';
  exception when insufficient_privilege or raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK el cliente no crea guías';
  end;

  begin
    insert into pagos (guia_id, monto) select id, 10 from guias where destinatario = 'Destino Uno';
    raise exception 'FALLO: el cliente registró un pago';
  exception when insufficient_privilege or raise_exception or unique_violation then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK el cliente no registra pagos';
  end;

  update perfiles set rol = 'superadmin' where id = auth.uid();
  raise exception 'FALLO: el cliente se cambió el rol';
exception when raise_exception then
  if sqlerrm like 'FALLO%' then raise; end if;
  raise notice 'OK el cliente no puede cambiarse el rol (%)', sqlerrm;
end $$;
reset role;

-- ---------- Recepción (recinto Central) ----------
select pg_temp.como('00000000-0000-0000-0000-000000000002');
set role authenticated;
do $$
declare n integer;
begin
  if exists (select 1 from guias where destinatario = 'Destino Norte') then
    raise exception 'FALLO: recepción ve guías de otro recinto';
  end if;
  raise notice 'OK recepción no ve guías de otro recinto';

  select count(*) into n from perfiles where rol = 'cliente';
  if n < 2 then raise exception 'FALLO: recepción no encuentra clientes para asignar guías'; end if;
  if exists (select 1 from perfiles where rol = 'superadmin') then
    raise exception 'FALLO: recepción ve al superadmin';
  end if;
  raise notice 'OK recepción busca clientes y no ve perfiles ajenos a su recinto';

  begin
    insert into guias (recinto_id, remitente, destinatario, direccion_entrega, peso_kg, costo)
      values ('10000000-0000-0000-0000-000000000001', 'Tienda', 'Juan123', 'Calle 1 A', 1, 1);
    raise exception 'FALLO: aceptó un nombre con números';
  exception when check_violation then
    raise notice 'OK dominio d_letras rechaza nombres con números';
  end;

  begin
    insert into guias (recinto_id, remitente, destinatario, direccion_entrega, peso_kg, costo)
      values ('10000000-0000-0000-0000-000000000002', 'Tienda', 'Otro', 'Calle 1 A', 1, 1);
    raise exception 'FALLO: recepción creó una guía en otro recinto';
  exception when insufficient_privilege then
    raise notice 'OK recepción no crea guías en otro recinto';
  end;
end $$;
reset role;

-- ---------- Logística (recinto Central) ----------
select pg_temp.como('00000000-0000-0000-0000-000000000003');
set role authenticated;
do $$ begin
  update guias set estado = 'entregada' where destinatario = 'Destino Tres';
  if (select estado from guias where destinatario = 'Destino Tres') = 'entregada' then
    raise exception 'FALLO: logística cambió el estado sin pasar por las funciones';
  end if;
  raise notice 'OK logística no cambia estados directamente (solo por RPC)';

  begin
    perform asignar_chofer('20000000-0000-0000-0000-000000000009', '00000000-0000-0000-0000-000000000008');
    raise exception 'FALLO: se asignó un chófer de otro recinto';
  exception when raise_exception then
    if sqlerrm like 'FALLO%' then raise; end if;
    raise notice 'OK no se asigna un chófer de otro recinto (%)', sqlerrm;
  end;

  if (select count(*) from guias_disponibles('20000000-0000-0000-0000-000000000009')) <> 0 then
    raise exception 'FALLO: guias_disponibles devolvió guías ya asignadas';
  end if;
  raise notice 'OK guias_disponibles solo ofrece guías sin viaje';
end $$;
reset role;

-- ---------- Chófer ----------
select pg_temp.como('00000000-0000-0000-0000-000000000004');
set role authenticated;
do $$ begin
  if (select count(*) from guias) <> 4 then
    raise exception 'FALLO: el chófer ve % guías (debe ver las 4 de su viaje)', (select count(*) from guias);
  end if;
  if (select count(*) from paradas_chofer) <> 4 then raise exception 'FALLO: paradas_chofer'; end if;
  raise notice 'OK el chófer ve solo las paradas de su viaje';
end $$;
reset role;

-- ---------- Reglas de servidor ----------
select pg_temp.servidor();
do $$ begin
  begin
    update perfiles set rol = 'recepcion', recinto_id = null where id = '00000000-0000-0000-0000-000000000006';
    raise exception 'FALLO: personal sin recinto';
  exception when check_violation then
    raise notice 'OK perfiles_check exige recinto al personal';
  end;
  if has_table_privilege('anon', 'public.perfiles', 'SELECT')
     or has_table_privilege('anon', 'public.paradas_chofer', 'SELECT')
     or has_function_privilege('anon', 'public.rastrear_guia_codigo(text)', 'EXECUTE')
     or has_function_privilege('anon', 'public.mi_rol()', 'EXECUTE') then
    raise exception 'FALLO: anon conserva permisos';
  end if;
  raise notice 'OK anon no tiene acceso a tablas, vistas ni funciones';
  if not has_function_privilege('authenticated', 'public.rastrear_guia_codigo(text)', 'EXECUTE') then
    raise exception 'FALLO: authenticated perdió una RPC de la app';
  end if;
  if has_function_privilege('authenticated', 'public.velocidad_calibrada_kmh(uuid)', 'EXECUTE') then
    raise exception 'FALLO: velocidad_calibrada_kmh quedó expuesta';
  end if;
  raise notice 'OK la app conserva sus RPC y las internas siguen cerradas';
end $$;

\echo 'PRUEBAS DEL ESQUEMA BASE TERMINARON'
