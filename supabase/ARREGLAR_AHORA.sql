-- ============================================================
-- [BE] AGUILA ENVIOS - ARREGLAR AHORA (015 + diagnostico)
-- Generado automaticamente. No editar a mano: edita
--   migrations/015_corregir_rol_enum.sql  y  diagnostico_enum.sql
-- y vuelve a generar este archivo.
--
-- USO: Supabase -> SQL Editor -> New query -> pegar TODO -> Run.
-- 1) Aplica la correccion del enum rol_usuario (idempotente).
-- 2) Devuelve UNA fila JSON con el resultado de las pruebas.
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
-- DIAGNOSTICO FINAL
-- ============================================================

-- ============================================================
-- [BE] Águila Envíos · Diagnóstico del error 22P02 / enum rol_usuario
--
-- CÓMO USARLO
--   1. Supabase → SQL Editor → New query.
--   2. Copia TODO este archivo y pulsa Run.
--   3. Devuelve UNA fila con una columna `diagnostico` (JSON).
--      Cópiala completa y pásala al chat.
--
-- QUÉ HACE
--   · Muestra el tipo real de mi_rol()/mi_recinto().
--   · Lista las funciones que todavía tienen el patrón peligroso.
--   · Lista los triggers de guias, perfiles y auth.users.
--   · Simula (dentro de una subtransacción que se revierte) el INSERT de una
--     guía, el UPDATE de un perfil y el INSERT de perfil que hace GoTrue al
--     crear una cuenta. Así vemos el SQLSTATE y el mensaje exactos.
--   No deja datos de prueba: todo lo simulado se revierte.
-- ============================================================

create or replace function public.ae_diagnostico_015()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid      uuid;
  v_recinto  uuid;
  v_cliente  uuid;
  v_guia_ok  boolean := false;
  v_guia_st  text;
  v_guia_err text;
  v_perf_ok  boolean := false;
  v_perf_st  text;
  v_perf_err text;
  v_alta_ok  boolean := false;
  v_alta_st  text;
  v_alta_err text;
  v_json     jsonb;
begin
  -- Actor de prueba: el superadmin activo (o el primer perfil activo).
  select id into v_uid
  from public.perfiles
  where rol = 'superadmin' and activo
  order by created_at
  limit 1;
  if v_uid is null then
    select id into v_uid from public.perfiles where activo order by created_at limit 1;
  end if;

  select recinto_id into v_recinto from public.perfiles where id = v_uid;
  if v_recinto is null then
    select id into v_recinto from public.recintos order by created_at limit 1;
  end if;

  select id into v_cliente
  from public.perfiles
  where rol = 'cliente'
  order by created_at
  limit 1;
  if v_cliente is null then
    select id into v_cliente from public.perfiles order by created_at limit 1;
  end if;

  -- ==========================================================
  -- 1) Simular la sesión de la app (superadmin autenticado)
  -- ==========================================================
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config(
    'request.jwt.claims',
    jsonb_build_object('sub', v_uid, 'role', 'authenticated')::text,
    true
  );
  perform set_config('request.method', 'POST', true);

  -- 1.a) INSERT de guía (igual que la pantalla Nueva guía)
  begin
    insert into public.guias (
      recinto_id, cliente_id, remitente, destinatario, telefono_destinatario,
      direccion_entrega, lat, lng, cantidad_paquetes, peso_kg, costo, pagada,
      estado, fecha_recepcion, creada_por
    ) values (
      v_recinto, v_cliente, 'Prueba', 'Prueba', '59163387438',
      'Calle de prueba 123', -16.5, -68.1, 1, 1.5, 10, false,
      'enviada_a_logistica', current_date, v_uid
    );
    -- Todo se revierte al lanzar esta excepción (subtransacción).
    raise exception 'ae_rollback_guia';
  exception when others then
    if sqlerrm = 'ae_rollback_guia' then
      v_guia_ok := true;
    else
      v_guia_st := sqlstate;
      v_guia_err := sqlerrm;
    end if;
  end;

  -- 1.b) UPDATE de perfil (igual que la pantalla Usuarios)
  begin
    update public.perfiles set activo = activo where id = v_cliente;
    v_perf_ok := true;
  exception when others then
    v_perf_st := sqlstate;
    v_perf_err := sqlerrm;
  end;

  -- ==========================================================
  -- 2) Simular el contexto de GoTrue al crear una cuenta:
  --    sin JWT, sin request.method. El trigger de perfiles debe
  --    inicializarse sin lanzar 22P02.
  -- ==========================================================
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.method', '', true);

  begin
    -- ON CONFLICT evita tocar la fila; el trigger BEFORE INSERT se ejecuta igual.
    insert into public.perfiles (id, nombres, apellidos, telefono, rol, activo)
    values (v_uid, 'Prueba', 'Prueba', null, 'cliente', true)
    on conflict (id) do nothing;
    v_alta_ok := true;
  exception when others then
    v_alta_st := sqlstate;
    v_alta_err := sqlerrm;
  end;

  -- ==========================================================
  -- 3) Estado real de funciones, triggers, políticas y vistas
  -- ==========================================================
  select jsonb_build_object(
    'actor_id', v_uid,
    'recinto_id', v_recinto,
    'cliente_id', v_cliente,

    'mi_rol_tipo', (
      select pg_get_function_result(p.oid)
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'mi_rol'
      limit 1
    ),
    'mi_recinto_tipo', (
      select pg_get_function_result(p.oid)
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'mi_recinto'
      limit 1
    ),

    'funciones_con_patron_peligroso', coalesce((
      select jsonb_agg(p.proname order by p.proname)
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public'
        and p.proname <> 'ae_diagnostico_015'  -- se excluye a sí misma (contiene los patrones como texto)
        and (
          strpos(p.prosrc, 'coalesce(public.mi_rol(), '''')') > 0
          or strpos(p.prosrc, 'coalesce(mi_rol(), '''')') > 0
          or strpos(p.prosrc, 'v_rol text := public.mi_rol();') > 0
        )
    ), '[]'::jsonb),

    'funciones_con_cast_enum', coalesce((
      select jsonb_agg(p.proname order by p.proname)
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.prosrc ilike '%::rol_usuario%'
        and p.proname <> 'ae_diagnostico_015'  -- se excluye a sí misma
    ), '[]'::jsonb),

    'triggers_guias', coalesce((
      select jsonb_agg(jsonb_build_object(
        'nombre', t.tgname, 'funcion', p.proname, 'habilitado', t.tgenabled
      ) order by t.tgname)
      from pg_trigger t
      join pg_proc p on p.oid = t.tgfoid
      where t.tgrelid = 'public.guias'::regclass and not t.tgisinternal
    ), '[]'::jsonb),

    'triggers_perfiles', coalesce((
      select jsonb_agg(jsonb_build_object(
        'nombre', t.tgname, 'funcion', p.proname, 'habilitado', t.tgenabled
      ) order by t.tgname)
      from pg_trigger t
      join pg_proc p on p.oid = t.tgfoid
      where t.tgrelid = 'public.perfiles'::regclass and not t.tgisinternal
    ), '[]'::jsonb),

    'triggers_auth_users', coalesce((
      select jsonb_agg(jsonb_build_object(
        'nombre', t.tgname, 'funcion', p.proname, 'habilitado', t.tgenabled
      ) order by t.tgname)
      from pg_trigger t
      join pg_proc p on p.oid = t.tgfoid
      where t.tgrelid = 'auth.users'::regclass and not t.tgisinternal
    ), '[]'::jsonb),

    'handle_new_user_patron_peligroso', coalesce((
      select strpos(p.prosrc, 'coalesce(public.mi_rol(), '''')') > 0
             or strpos(p.prosrc, 'v_rol text := public.mi_rol();') > 0
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'handle_new_user'
      limit 1
    ), false),
    'handle_new_user_usa_full_name', coalesce((
      select p.prosrc ilike '%full_name%'
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'handle_new_user'
      limit 1
    ), false),

    'politicas_con_rol_usuario', coalesce((
      select jsonb_agg(jsonb_build_object(
        'tabla', tablename, 'politica', policyname, 'qual', qual, 'with_check', with_check
      ) order by tablename, policyname)
      from pg_policies
      where schemaname = 'public'
        and (qual ilike '%rol_usuario%' or with_check ilike '%rol_usuario%')
    ), '[]'::jsonb),

    'vistas_con_rol_usuario', coalesce((
      select jsonb_agg(viewname order by viewname)
      from pg_views
      where schemaname = 'public' and definition ilike '%rol_usuario%'
    ), '[]'::jsonb),

    'prueba_insertar_guia', jsonb_build_object(
      'ok', v_guia_ok, 'sqlstate', v_guia_st, 'error', v_guia_err
    ),
    'prueba_actualizar_perfil', jsonb_build_object(
      'ok', v_perf_ok, 'sqlstate', v_perf_st, 'error', v_perf_err
    ),
    'prueba_insertar_perfil_gotrue', jsonb_build_object(
      'ok', v_alta_ok, 'sqlstate', v_alta_st, 'error', v_alta_err
    )
  ) into v_json;

  return v_json;
end $$;

select public.ae_diagnostico_015() as diagnostico;

drop function if exists public.ae_diagnostico_015();
