// [FE · SISTEMA] Logística · Tarjeta «Sugerir orden» (agente del capítulo 8, versión 1.1).
// Calcula en el navegador el orden de menor distancia con las guías que logística ya ve y,
// si se acepta, lo guarda con la RPC existente reordenar_paradas (la base valida rol,
// recinto, viaje programado y que la lista tenga exactamente las guías del viaje).
import { useMemo, useState } from 'react';
import { Alerta, Boton, Tarjeta } from '@/components/ui';
import { sugerirOrden, VELOCIDAD_KMH, SERVICIO_MIN, FACTOR_RODEO, type PuntoGeo, type Sugerencia } from '@/lib/planificador';
import type { Guia } from '@/lib/tipos';

const METODO: Record<Sugerencia['metodo'], string> = {
  a_estrella: 'A* con heurística MST (orden óptimo)',
  voraz_2opt: 'Voraz + 2-opt (aproximación para más de 12 paradas)',
  sin_cambios: 'El orden actual ya es el de menor distancia',
};

const km = (valor: number) => `${valor.toFixed(2).replace('.', ',')} km`;

export function SugerenciaOrden({
  paradas,
  inicio,
  ocupado,
  onAplicar,
}: {
  paradas: Guia[];
  inicio: PuntoGeo | null;
  ocupado: boolean;
  onAplicar: (ids: string[]) => Promise<void>;
}) {
  // Firma de las paradas: si cambian (Realtime u otra persona), la sugerencia anterior caduca
  const firma = paradas.map((g) => `${g.id}:${g.lat ?? ''},${g.lng ?? ''}`).join('|');
  const [calculada, setCalculada] = useState<{ firma: string; sugerencia: Sugerencia } | null>(null);
  const [aplicada, setAplicada] = useState(false);
  const sugerencia = calculada?.firma === firma ? calculada.sugerencia : null;
  const porId = useMemo(() => new Map(paradas.map((g) => [g.id, g])), [paradas]);
  const conPunto = paradas.filter((g) => g.lat !== null && g.lng !== null).length;
  const mismoOrden = sugerencia ? sugerencia.orden.every((id, i) => paradas[i]?.id === id) : false;

  const calcular = () => {
    setAplicada(false);
    setCalculada({ firma, sugerencia: sugerirOrden(paradas, inicio) });
  };

  const aplicar = async () => {
    if (!sugerencia) return;
    try {
      await onAplicar(sugerencia.orden);
      setAplicada(true);
      setCalculada(null);
    } catch {
      // El error lo muestra la página (errorAccion)
    }
  };

  return (
    <Tarjeta className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-lg font-extrabold text-ink">Sugerencia del agente</h2>
          <p className="text-sm text-ink-2">
            Propone el orden de paradas de menor distancia y la hora estimada de cada entrega. Tú decides si se aplica.
          </p>
        </div>
        <Boton variante="secundaria" onClick={calcular} disabled={ocupado || conPunto < 2}>
          Sugerir orden
        </Boton>
      </div>

      {conPunto < 2 ? (
        <p className="text-sm text-ink-2">
          Se necesitan al menos 2 guías con punto de entrega marcado en el mapa para sugerir un orden.
        </p>
      ) : null}
      {aplicada ? <Alerta tipo="ok">Se aplicó el orden sugerido. El chófer verá las paradas en este orden.</Alerta> : null}

      {sugerencia ? (
        <div className="space-y-3">
          <dl className="grid gap-3 rounded-[14px] border border-line p-3 text-sm sm:grid-cols-3">
            <div>
              <dt className="font-bold text-ink">Orden actual</dt>
              <dd className="text-ink-2">{km(sugerencia.kmActual)}</dd>
            </div>
            <div>
              <dt className="font-bold text-ink">Orden sugerido</dt>
              <dd className="text-ink-2">{km(sugerencia.kmSugerido)}</dd>
            </div>
            <div>
              <dt className="font-bold text-ink">Ahorro</dt>
              <dd className="font-extrabold text-ok-fg">{sugerencia.ahorroPct.toFixed(1).replace('.', ',')} %</dd>
            </div>
          </dl>
          <p className="text-xs text-ink-2">
            Método: {METODO[sugerencia.metodo]}
            {sugerencia.metodo === 'a_estrella' ? ` · ${sugerencia.nodosExpandidos} nodos expandidos` : ''}.
          </p>

          {!sugerencia.conInicio ? (
            <Alerta tipo="info">
              El recinto no tiene su ubicación marcada: el agente también eligió la primera parada. El superadmin puede
              marcarla en Recintos para que la ruta parta del recinto.
            </Alerta>
          ) : null}
          {sugerencia.sinCoordenadas > 0 ? (
            <Alerta tipo="info">
              {sugerencia.sinCoordenadas} guía(s) sin punto en el mapa quedan al final, en su orden actual.
            </Alerta>
          ) : null}

          <ol className="space-y-2">
            {sugerencia.orden.map((id, i) => {
              const g = porId.get(id);
              const eta = sugerencia.etaMin[i];
              return (
                <li key={id} className="flex items-center gap-3 rounded-[12px] border border-line p-2 text-sm">
                  <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-brand text-xs font-extrabold text-white">
                    {i + 1}
                  </span>
                  <span className="min-w-0 flex-1">
                    <span className="block font-extrabold text-ink">{g?.numero ?? 'Guía'}</span>
                    <span className="block truncate text-ink-2">{g?.direccion_entrega}</span>
                  </span>
                  <span className="shrink-0 text-xs font-bold text-ink">
                    {eta === null ? 'Sin punto' : `~${eta} min`}
                  </span>
                </li>
              );
            })}
          </ol>
          <p className="text-xs text-ink-2">
            Estimación: distancia en línea recta × {String(FACTOR_RODEO).replace('.', ',')}, {VELOCIDAD_KMH} km/h y{' '}
            {SERVICIO_MIN} min por entrega, contando desde la salida. No considera tráfico ni sentido de las calles.
          </p>

          <div className="flex flex-wrap gap-3">
            <Boton onClick={() => void aplicar()} disabled={ocupado || mismoOrden}>
              {mismoOrden ? 'Ya es el orden actual' : 'Aplicar este orden'}
            </Boton>
            <Boton variante="secundaria" onClick={() => setCalculada(null)} disabled={ocupado}>
              Descartar
            </Boton>
          </div>
        </div>
      ) : null}
    </Tarjeta>
  );
}
