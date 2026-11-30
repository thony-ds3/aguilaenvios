-- ============================================================
-- [BE · BASE DE DATOS] Águila Envíos · Datos de ENSAYO (opcional)
-- Ejecutar en el proyecto de ensayo DESPUÉS de 01_INSTALACION_COMPLETA.sql.
--
-- Antes de ejecutar:
--   1) En Supabase > Authentication > Users > Add user > Create new user, crea 5 cuentas
--      (marca "Auto Confirm User"): superadmin, recepción, logística, chófer y cliente.
--   2) Reemplaza abajo los 5 correos (CORREO_...).
--
-- Qué hace: crea el «Recinto de Ensayo» con ubicación, asigna los roles, registra 10 guías
-- con punto en el mapa (8 en un viaje programado en orden de registro, para probar
-- «Sugerir orden», y 2 libres para «Agregar al viaje») y muestra los códigos de rastreo.
--
-- Protección: se detiene si la base tiene recintos o guías que no sean del ensayo, así que
-- no puede mezclar datos de prueba con datos reales. Se puede ejecutar varias veces.
-- ============================================================

do $ensayo$
declare
  -- >>> Reemplaza estos correos <<<
  c_superadmin text := 'CORREO_SUPERADMIN';
  c_recepcion  text := 'CORREO_RECEPCION';
  c_logistica  text := 'CORREO_LOGISTICA';
  c_chofer     text := 'CORREO_CHOFER';
  c_cliente    text := 'CORREO_CLIENTE';

  c_nombre_recinto constant text := 'Recinto de Ensayo';
  v_correos text[];
  v_faltan text;
  v_recinto uuid;
  v_chofer uuid;
  v_cliente uuid;
  v_viaje uuid;
  v_guia uuid;
  i integer;
  -- 10 puntos de entrega en el centro de La Paz, en orden de registro (zigzag a propósito)
  v_lat double precision[] := array[-16.5205, -16.5003, -16.5160, -16.5051, -16.5232, -16.5098, -16.5124, -16.5020, -16.5180, -16.5070];
  v_lng double precision[] := array[-68.1180, -68.1322, -68.1215, -68.1290, -68.1149, -68.1257, -68.1236, -68.1305, -68.1200, -68.1275];
  v_destino text[] := array['Ana Ensayo', 'Bruno Ensayo', 'Carla Ensayo', 'Diego Ensayo', 'Elena Ensayo',
                            'Fabio Ensayo', 'Gina Ensayo', 'Hugo Ensayo', 'Irene Ensayo', 'Julio Ensayo'];
begin
  v_correos := array[c_superadmin, c_recepcion, c_logistica, c_chofer, c_cliente];

  if exists (select 1 from unnest(v_correos) c where c like 'CORREO_%') then
    raise exception 'Reemplaza los 5 correos CORREO_... al inicio del script antes de ejecutarlo.';
  end if;

  -- PROTECCIÓN: nada de datos reales en esta base
  if exists (select 1 from public.recintos where nombre <> c_nombre_recinto)
     or exists (select 1 from public.guias g join public.recintos r on r.id = g.recinto_id
                where r.nombre <> c_nombre_recinto) then
    raise exception 'PROTECCIÓN: esta base tiene recintos o guías que no son de ensayo. Los datos de ensayo solo se cargan en el proyecto de ensayo; no se cambió nada.';
  end if;

  select string_agg(c, ', ') into v_faltan
  from unnest(v_correos) c
  where not exists (select 1 from auth.users u where lower(u.email) = lower(c));
  if v_faltan is not null then
    raise exception 'Primero crea estas cuentas en Authentication > Users (Add user, Auto Confirm User): %', v_faltan;
  end if;

  -- Recinto con ubicación (punto de partida del agente)
  insert into public.recintos (nombre, departamento, direccion, lat, lng)
  values (c_nombre_recinto, 'La Paz', 'Dirección de ensayo', -16.4990, -68.1350)
  on conflict (nombre) do update set lat = excluded.lat, lng = excluded.lng, activo = true
  returning id into v_recinto;

  -- Roles (los nombres solo se cambian si la cuenta quedó como «Usuario»)
  update public.perfiles p set
    rol = x.rol::public.rol_usuario,
    recinto_id = case when x.rol = 'superadmin' or x.rol = 'cliente' then null else v_recinto end,
    activo = true,
    nombres = case when p.nombres = 'Usuario' then x.nombre else p.nombres end,
    apellidos = coalesce(p.apellidos, 'Ensayo')
  from (values (c_superadmin, 'superadmin', 'Superadmin'), (c_recepcion, 'recepcion', 'Recepción'),
               (c_logistica, 'logistica', 'Logística'), (c_chofer, 'chofer', 'Chófer'),
               (c_cliente, 'cliente', 'Cliente')) as x(correo, rol, nombre)
  join auth.users u on lower(u.email) = lower(x.correo)
  where p.id = u.id;

  select u.id into v_chofer from auth.users u where lower(u.email) = lower(c_chofer);
  select u.id into v_cliente from auth.users u where lower(u.email) = lower(c_cliente);

  if exists (select 1 from public.guias where recinto_id = v_recinto) then
    raise notice 'El recinto de ensayo ya tiene guías: solo se actualizaron roles y recinto.';
    return;
  end if;

  insert into public.viajes (recinto_id, fecha_viaje, chofer_id)
  values (v_recinto, (now() at time zone 'America/La_Paz')::date, v_chofer)
  returning id into v_viaje;

  for i in 1..10 loop
    insert into public.guias (recinto_id, cliente_id, remitente, destinatario, telefono_destinatario,
                              direccion_entrega, lat, lng, cantidad_paquetes, peso_kg, costo)
    values (v_recinto, case when i = 3 then v_cliente end, 'Comercial Ensayo', v_destino[i], '70000000',
            'Dirección de ensayo número ' || i, v_lat[i], v_lng[i], 1 + (i % 3), 1.5, 10 + i)
    returning id into v_guia;

    if i % 3 <> 0 then
      insert into public.pagos (guia_id, monto, metodo) values (v_guia, 10 + i, 'efectivo');
    end if;

    -- Las 8 primeras van al viaje en su orden de registro; 9 y 10 quedan para «Agregar al viaje»
    if i <= 8 then
      update public.guias set viaje_id = v_viaje, estado = 'asignada', orden_parada = i where id = v_guia;
    end if;
  end loop;

  raise notice 'Listo: recinto, roles, 10 guías y un viaje programado para hoy con 8 paradas.';
end $ensayo$;

-- Códigos para probar el rastreo (la guía de «Carla Ensayo» ya es del cliente de ensayo)
select g.numero, g.codigo_rastreo, g.destinatario, g.estado,
       case when g.cliente_id is not null then 'vinculada al cliente' else '' end as nota
from public.guias g
join public.recintos r on r.id = g.recinto_id
where r.nombre = 'Recinto de Ensayo'
order by g.numero;
