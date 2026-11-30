// [FE→BE] Administración: usuarios (perfiles), alta de cuentas por Edge Function y recintos.
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { FunctionsFetchError, FunctionsHttpError, FunctionsRelayError } from '@supabase/supabase-js';
import { supabase } from '@/lib/supabase';
import { traducirError } from '@/lib/errores';
import type { Perfil, Rol } from '@/lib/tipos';

// Perfiles de un recinto (admin) o de todo el sistema (superadmin). RLS decide qué filas llegan.
// Hallazgo 13: columnas explícitas para no traer datos que la tabla no necesita (p. ej. correo).
export function useUsuarios(filtro: { recintoId: string | null } | 'todos') {
  const clave = filtro === 'todos' ? 'todos' : filtro.recintoId;
  return useQuery({
    queryKey: ['usuarios', clave],
    enabled: filtro === 'todos' || Boolean(filtro.recintoId),
    queryFn: async () => {
      let consulta = supabase.from('perfiles').select('id,nombres,apellidos,telefono,rol,recinto_id,activo,created_at');
      if (filtro !== 'todos') consulta = consulta.eq('recinto_id', filtro.recintoId as string);
      const { data, error } = await consulta.order('nombres').limit(1000);
      if (error) throw new Error(traducirError(error));
      return (data ?? []) as Perfil[];
    },
  });
}

// Cambia rol, recinto o estado. El trigger proteger_perfil valida qué puede hacer cada quien.
export function useActualizarUsuario() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (v: { id: string; cambios: Partial<Pick<Perfil, 'rol' | 'recinto_id' | 'activo'>> }) => {
      const { data, error } = await supabase.from('perfiles').update(v.cambios).eq('id', v.id).select('id');
      if (error) throw new Error(traducirError(error));
      // RLS no devuelve error cuando no permite la fila: simplemente no actualiza nada
      if (!data || data.length === 0) throw new Error('No tienes permiso para modificar a este usuario.');
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['usuarios'] });
      void qc.invalidateQueries({ queryKey: ['choferes'] });
    },
  });
}

export interface NuevoUsuario {
  nombres: string;
  apellidos: string;
  telefono: string;
  correo: string;
  clave: string;
  rol: Rol;
  recinto_id: string | null;
}

// [FE · SISTEMA] v1.1: proyecto de Supabase al que apunta la app (para los mensajes de la función)
function proyectoSupabase(): string {
  try {
    return new URL(import.meta.env.VITE_SUPABASE_URL ?? '').hostname.split('.')[0] || 'sin configurar';
  } catch {
    return 'sin configurar';
  }
}

async function mensajeDeFuncion(error: unknown): Promise<string> {
  if (error instanceof FunctionsHttpError) {
    const respuesta = error.context as Response;
    if (respuesta.status === 404) return 'La función crear-usuario todavía no está desplegada en Supabase.';
    try {
      const cuerpo = (await respuesta.json()) as { error?: string };
      if (cuerpo.error) return cuerpo.error;
    } catch {
      // La respuesta no era JSON: se usa el mensaje genérico
    }
    return 'El servidor rechazó la solicitud. Inténtalo de nuevo.';
  }
  // [FE · SISTEMA] v1.1: mensajes con el proyecto y la causa probable. Desde esta versión, un
  // origen no autorizado o una clave mal configurada llegan como FunctionsHttpError con su motivo.
  if (typeof navigator !== 'undefined' && !navigator.onLine) {
    return 'No hay conexión a internet. Revisa la red e inténtalo de nuevo.';
  }
  if (error instanceof FunctionsRelayError) {
    return `La función crear-usuario del proyecto ${proyectoSupabase()} no pudo arrancar. Revisa en Supabase: Edge Functions > crear-usuario > Logs.`;
  }
  if (error instanceof FunctionsFetchError) {
    return (
      `No hubo respuesta de la función crear-usuario en el proyecto ${proyectoSupabase()}. ` +
      'Lo más común: no está desplegada en ESE proyecto o quedó con «Verify JWT» activado. ' +
      'Para saber cuál, ejecuta en la carpeta del sistema: npm run diagnosticar:funcion'
    );
  }
  return traducirError(error);
}

// Alta de usuario: la crea la Edge Function crear-usuario (la clave secreta vive solo en el servidor)
export function useCrearUsuario() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (usuario: NuevoUsuario) => {
      const { data, error } = await supabase.functions.invoke('crear-usuario', { body: usuario });
      if (error) throw new Error(await mensajeDeFuncion(error));
      return data as { id: string; correo: string };
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['usuarios'] });
      void qc.invalidateQueries({ queryKey: ['choferes'] });
    },
  });
}

export interface DatosRecinto {
  id?: string;
  nombre: string;
  departamento: string;
  direccion: string | null;
  // [FE · SISTEMA] Migración 013: ubicación opcional (ambas o ninguna; la base lo exige con un CHECK)
  lat?: number | null;
  lng?: number | null;
  activo: boolean;
}

// Crear o editar un recinto (RLS: solo superadmin)
export function useGuardarRecinto() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (r: DatosRecinto) => {
      const datos = {
        nombre: r.nombre,
        departamento: r.departamento,
        direccion: r.direccion,
        activo: r.activo,
        // [FE · SISTEMA] v1.1: solo se envían si el formulario las trae (compatibilidad sin migración 013)
        ...(r.lat !== undefined ? { lat: r.lat, lng: r.lng ?? null } : {}),
      };
      if (r.id) {
        const { data, error } = await supabase.from('recintos').update(datos).eq('id', r.id).select('id');
        if (error) throw new Error(traducirError(error));
        if (!data || data.length === 0) throw new Error('No tienes permiso para editar recintos.');
      } else {
        const { error } = await supabase.from('recintos').insert(datos);
        if (error) throw new Error(traducirError(error));
      }
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['recintos'] }),
  });
}
