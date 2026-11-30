// [FE · SISTEMA] v1.1 · Indicadores de gestión (tabla 13 del documento) con la RPC
// indicadores_gestion (migración 013). La base valida rol y recinto: admin y logística
// solo ven su recinto; el superadmin, el que elija en el menú.
import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/lib/supabase';
import { traducirError } from '@/lib/errores';
import type { IndicadoresGestion } from '@/lib/tipos';

export function useIndicadores(recintoId: string | null, desde: string, hasta: string) {
  return useQuery({
    queryKey: ['indicadores', recintoId, desde, hasta],
    enabled: Boolean(recintoId && desde && hasta && desde <= hasta),
    // La frescura del GPS cambia a cada momento: se refresca cada 30 s
    refetchInterval: 30000,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('indicadores_gestion', {
        p_recinto: recintoId as string,
        p_desde: desde,
        p_hasta: hasta,
      });
      if (error) throw new Error(traducirError(error));
      return data as IndicadoresGestion;
    },
  });
}
