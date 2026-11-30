// [FE→BE] Solicitudes de ubicación (migración 012): el cliente pide al chófer que
// comparta su GPS y el chófer recibe el aviso en su pantalla. Ningún navegador
// permite activar el GPS de otro dispositivo: el chófer siempre acepta y toca
// "Compartir ubicación".
// [FE→BE] Migración 014: el cliente también puede compartir SU propia ubicación
// con el chófer para coordinar la entrega (punto de encuentro, etc.).
import { useEffect, useId } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/lib/supabase';
import { traducirError } from '@/lib/errores';
import { useAuth } from '@/hooks/useAuth';
import type { SolicitudUbicacion, SolicitudUbicacionRespuesta, UbicacionCliente } from '@/lib/tipos';

const CLAVE_CLIENTE = ['solicitud'] as const;
const CLAVE_CHOFER = ['solicitudes-chofer'] as const;

// Última solicitud de una guía (vista del cliente). Realtime refresca el estado
// cuando el chófer la ve o la atiende.
export function useMiSolicitud(guiaId: string | null) {
  const qc = useQueryClient();
  const id = useId().replace(/[^a-zA-Z0-9]/g, '');

  useEffect(() => {
    if (!guiaId) return;
    const canal = supabase
      .channel(`solicitud-guia-${guiaId}-${id}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'solicitudes_ubicacion', filter: `guia_id=eq.${guiaId}` },
        () => {
          void qc.invalidateQueries({ queryKey: [...CLAVE_CLIENTE, guiaId] });
        },
      )
      .subscribe();
    return () => {
      void supabase.removeChannel(canal);
    };
  }, [guiaId, id, qc]);

  return useQuery({
    queryKey: [...CLAVE_CLIENTE, guiaId],
    enabled: Boolean(guiaId),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('solicitudes_ubicacion')
        .select('*')
        .eq('guia_id', guiaId as string)
        .order('creada_en', { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) throw new Error(traducirError(error));
      return (data as SolicitudUbicacion | null) ?? null;
    },
  });
}

// El cliente pide la ubicación. La base aplica una ventana de 60 s para no
// reenviar el mismo aviso si se toca varias veces.
export function useSolicitarUbicacion(guiaId: string | null) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (mensaje?: string) => {
      if (!guiaId) throw new Error('Primero vincula la guía a tu cuenta con el código de 12 caracteres.');
      const { data, error } = await supabase.rpc('solicitar_ubicacion', {
        p_guia: guiaId,
        p_mensaje: mensaje?.trim() || null,
      });
      if (error) throw new Error(traducirError(error));
      return data as SolicitudUbicacionRespuesta;
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: CLAVE_CLIENTE });
      void qc.invalidateQueries({ queryKey: CLAVE_CHOFER });
    },
  });
}

// Solicitudes activas del viaje del chófer. Se refrescan por Realtime.
export function useSolicitudesChofer(viajeId: string | null) {
  const qc = useQueryClient();
  const id = useId().replace(/[^a-zA-Z0-9]/g, '');

  useEffect(() => {
    if (!viajeId) return;
    const canal = supabase
      .channel(`solicitudes-viaje-${viajeId}-${id}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'solicitudes_ubicacion', filter: `viaje_id=eq.${viajeId}` },
        () => {
          void qc.invalidateQueries({ queryKey: [...CLAVE_CHOFER, viajeId] });
        },
      )
      .subscribe();
    return () => {
      void supabase.removeChannel(canal);
    };
  }, [viajeId, id, qc]);

  return useQuery({
    queryKey: [...CLAVE_CHOFER, viajeId],
    enabled: Boolean(viajeId),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('solicitudes_ubicacion')
        .select('*')
        .eq('viaje_id', viajeId as string)
        .in('estado', ['pendiente', 'vista'])
        .order('creada_en', { ascending: true });
      if (error) throw new Error(traducirError(error));
      return (data ?? []) as SolicitudUbicacion[];
    },
  });
}

// El chófer abre el aviso: queda como "vista" para que el cliente sepa que lo leyó.
export function useMarcarSolicitudVista() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (solicitudId: string) => {
      const { error } = await supabase.rpc('marcar_solicitud_vista', { p_solicitud: solicitudId });
      if (error) throw new Error(traducirError(error));
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: CLAVE_CLIENTE });
      void qc.invalidateQueries({ queryKey: CLAVE_CHOFER });
    },
  });
}

// Al empezar a compartir el GPS se cierran todas las solicitudes activas del viaje.
export function useAtenderSolicitudes() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (viajeId: string) => {
      const { data, error } = await supabase.rpc('atender_solicitudes_ubicacion', { p_viaje: viajeId });
      if (error) throw new Error(traducirError(error));
      return typeof data === 'number' ? data : 0;
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: CLAVE_CLIENTE });
      void qc.invalidateQueries({ queryKey: CLAVE_CHOFER });
    },
  });
}

// ---------- Ubicación compartida del cliente (migración 014) ----------

// Última ubicación conocida del cliente. Se usa para mostrarla al chófer.
export function useUbicacionCliente(clienteId: string | null, guiaId: string | null) {
  const qc = useQueryClient();
  const id = useId().replace(/[^a-zA-Z0-9]/g, '');

  useEffect(() => {
    if (!clienteId || !guiaId) return;
    const canal = supabase
      .channel(`ubicacion-cliente-${clienteId}-${id}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'ubicaciones_cliente', filter: `cliente_id=eq.${clienteId}` },
        (payload) => {
          const nueva = payload.new as Partial<UbicacionCliente>;
          if (typeof nueva.lat === 'number' && typeof nueva.lng === 'number') {
            void qc.invalidateQueries({ queryKey: ['ubicacion-cliente', clienteId] });
          }
        },
      )
      .subscribe();
    return () => {
      void supabase.removeChannel(canal);
    };
  }, [clienteId, guiaId, id, qc]);

  return useQuery({
    queryKey: ['ubicacion-cliente', clienteId],
    enabled: Boolean(clienteId) && Boolean(guiaId),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('ubicaciones_cliente')
        .select('*')
        .eq('cliente_id', clienteId as string)
        .maybeSingle();
      if (error) throw new Error(traducirError(error));
      return (data as UbicacionCliente | null) ?? null;
    },
  });
}

// Todas las ubicaciones de clientes para un conjunto de guías (para el chófer).
// Se usa en RutaPage para mostrar dónde está cada cliente de la ruta.
export function useUbicacionesClientes(guiaIds: string[]) {
  const qc = useQueryClient();
  const firma = guiaIds.join(',');
  const id = useId().replace(/[^a-zA-Z0-9]/g, '');

  useEffect(() => {
    if (guiaIds.length === 0) return;
    const canal = supabase
      .channel(`ubicaciones-clientes-${firma}-${id}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'ubicaciones_cliente', filter: `guia_id=in.(${firma})` },
        () => {
          void qc.invalidateQueries({ queryKey: ['ubicaciones-clientes', firma] });
        },
      )
      .subscribe();
    return () => {
      void supabase.removeChannel(canal);
    };
  }, [guiaIds, firma, id, qc]);

  return useQuery({
    queryKey: ['ubicaciones-clientes', firma],
    enabled: guiaIds.length > 0,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('ubicaciones_cliente')
        .select('*')
        .in('guia_id', guiaIds);
      if (error) throw new Error(traducirError(error));
      return (data ?? []) as UbicacionCliente[];
    },
  });
}

// El cliente activa/desactiva el envío de su ubicación. Solo puede escribir su
// propia fila (RLS lo impone) y solo mientras la guía está en ruta.
export function useCompartirUbicacionCliente(guiaId: string | null) {
  const { user } = useAuth();
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (activar: boolean) => {
      if (!guiaId) throw new Error('Primero vincula la guía a tu cuenta.');
      const uid = user?.id;
      if (!uid) throw new Error('Tu sesión expiró. Vuelve a iniciar sesión.');

      if (activar) {
        if (!window.isSecureContext) {
          throw new Error('La ubicación solo funciona con conexión segura (HTTPS).');
        }
        if (!('geolocation' in navigator)) {
          throw new Error('Este navegador no permite obtener la ubicación. Usa Chrome en Android.');
        }
        const p = await new Promise<GeolocationPosition>((resolve, reject) => {
          navigator.geolocation.getCurrentPosition(resolve, reject, {
            enableHighAccuracy: true,
            maximumAge: 0,
            timeout: 20000,
          });
        });
        const { error } = await supabase.from('ubicaciones_cliente').upsert({
          cliente_id: uid,
          lat: p.coords.latitude,
          lng: p.coords.longitude,
          actualizado: new Date().toISOString(),
          guia_id: guiaId,
        });
        if (error) throw new Error(traducirError(error));
      } else {
        const { error } = await supabase
          .from('ubicaciones_cliente')
          .delete()
          .eq('cliente_id', uid);
        if (error) throw new Error(traducirError(error));
      }
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['ubicacion-cliente'] });
    },
  });
}
