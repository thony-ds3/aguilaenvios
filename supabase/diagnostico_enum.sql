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
