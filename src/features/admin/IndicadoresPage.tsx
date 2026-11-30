// [FE · SISTEMA] v1.1 · Indicadores de gestión (capítulo 9, tabla 13): cumplimiento de entregas,
// tiempo de entrega, caja, incidencias y frescura del GPS, con detalle por chófer y por día.
// Para admin y logística de su recinto, y para el superadmin con el recinto elegido en el menú.
import { useState } from 'react';
import { LayoutEscritorio } from '@/components/LayoutEscritorio';
import { Campo } from '@/components/Campo';
import { Alerta, Cargando, ErrorMsg, Tarjeta } from '@/components/ui';
import { CELDA, Chip, SinRecinto, Tabla } from '@/components/escritorio';
import { useRecinto } from '@/hooks/useRecinto';
import { useIndicadores } from '@/hooks/useIndicadores';
import { formatearFecha, formatearFechaHora, formatearMonto, restarDias } from '@/lib/formato';
import { hoyISO } from '@/lib/validacion';

const pct = (v: number | null | undefined) => (v === null || v === undefined ? '—' : `${String(v).replace('.', ',')} %`);
const min = (v: number | null | undefined) => (v === null || v === undefined ? '—' : `${String(v).replace('.', ',')} min`);

function Indicador({ titulo, valor, detalle }: { titulo: string; valor: string; detalle: string }) {
  return (
    <Tarjeta className="space-y-1">
      <p className="text-xs font-bold uppercase tracking-wide text-ink-2">{titulo}</p>
      <p className="text-3xl font-extrabold text-ink">{valor}</p>
      <p className="text-xs text-ink-2">{detalle}</p>
    </Tarjeta>
  );
}

export default function IndicadoresPage() {
  const { recintoId, recinto, cargando } = useRecinto();
  const hoy = hoyISO();
  const [desde, setDesde] = useState(() => restarDias(hoy, 6));
  const [hasta, setHasta] = useState(hoy);
  const rangoValido = Boolean(desde && hasta && desde <= hasta);
  const datos = useIndicadores(recintoId, desde, hasta);
  const d = datos.data;

  return (
    <LayoutEscritorio titulo="Indicadores de gestión" subtitulo={recinto ? recinto.nombre : 'Recinto de trabajo'}>
      {cargando ? <Cargando mensaje="Cargando tu recinto…" /> : null}
      {!cargando && !recintoId ? <SinRecinto /> : null}

      {recintoId ? (
        <>
          <Tarjeta className="grid items-end gap-4 sm:grid-cols-[1fr_1fr_2fr]">
            <Campo etiqueta="Desde" type="date" max={hasta || hoy} value={desde} onChange={(e) => setDesde(e.target.value)} />
            <Campo etiqueta="Hasta" type="date" min={desde} max={hoy} value={hasta} onChange={(e) => setHasta(e.target.value)} />
            <p className="text-sm text-ink-2">
              Guías recibidas y viajes que salieron entre ambas fechas (hora de Bolivia). La frescura del GPS es del
              momento actual y se refresca cada 30 s.
            </p>
          </Tarjeta>
          {!rangoValido ? <Alerta tipo="error">La fecha final no puede ser anterior a la inicial.</Alerta> : null}

          {datos.isPending && rangoValido ? <Cargando mensaje="Calculando indicadores…" /> : null}
          {datos.isError ? <ErrorMsg mensaje={datos.error.message} onReintentar={() => void datos.refetch()} /> : null}

          {d ? (
            <>
              <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-5">
                <Indicador
                  titulo="Entregas cumplidas"
                  valor={pct(d.salidas.pct_entregas)}
                  detalle={`${d.salidas.entregadas} de ${d.salidas.guias_en_ruta} guías que salieron a ruta`}
                />
                <Indicador
                  titulo="Tiempo de entrega"
                  valor={min(d.salidas.tiempo_promedio_min)}
                  detalle={`Promedio desde la salida del viaje · mediana ${min(d.salidas.tiempo_mediana_min)}`}
                />
                <Indicador
                  titulo="Cobrado"
                  valor={formatearMonto(Number(d.recibidas.cobrado))}
                  detalle={`Por cobrar: ${formatearMonto(Number(d.recibidas.por_cobrar))}`}
                />
                <Indicador
                  titulo="Guías con incidencia"
                  valor={pct(d.recibidas.pct_incidencia)}
                  detalle={`${d.recibidas.incidencia} de ${d.recibidas.total} guías recibidas`}
                />
                <Indicador
                  titulo="GPS en vivo"
                  valor={`${d.gps.con_senal}/${d.gps.en_ruta}`}
                  detalle="Chóferes en ruta con posición de hace menos de 60 s"
                />
              </div>

              <Tarjeta className="space-y-3">
                <h2 className="text-lg font-extrabold text-ink">Chóferes en ruta ahora</h2>
                {d.gps.detalle.length === 0 ? (
                  <p className="text-sm text-ink-2">No hay viajes en ruta en este momento.</p>
                ) : (
                  <ul className="flex flex-wrap gap-2">
                    {d.gps.detalle.map((c) => (
                      <li key={c.chofer_id}>
                        <Chip tono={c.segundos !== null && c.segundos <= 60 ? 'ok' : 'alerta'}>
                          {c.nombre} · {c.segundos === null ? 'sin GPS' : c.segundos <= 60 ? `hace ${c.segundos} s` : `sin señal hace ${Math.round(c.segundos / 60)} min`}
                        </Chip>
                      </li>
                    ))}
                  </ul>
                )}
              </Tarjeta>

              <Tabla
                etiqueta="Desempeño por chófer"
                columnas={['Chófer', 'Viajes', 'Entregas', 'Tiempo promedio', 'Velocidad real (7 días)']}
              >
                {d.choferes.length === 0 ? (
                  <tr>
                    <td className={CELDA} colSpan={5}>
                      Ningún viaje salió en este período.
                    </td>
                  </tr>
                ) : (
                  d.choferes.map((c) => (
                    <tr key={c.chofer_id}>
                      <td className={`${CELDA} font-extrabold`}>{c.nombre}</td>
                      <td className={CELDA}>{c.viajes}</td>
                      <td className={CELDA}>{c.entregas}</td>
                      <td className={CELDA}>{min(c.tiempo_promedio_min)}</td>
                      <td className={CELDA}>
                        {c.velocidad_kmh === null ? 'Sin datos suficientes' : `${String(c.velocidad_kmh).replace('.', ',')} km/h`}
                      </td>
                    </tr>
                  ))
                )}
              </Tabla>

              <Tabla etiqueta="Guías por día" columnas={['Fecha', 'Recibidas', 'Entregadas']}>
                {d.por_dia.map((f) => (
                  <tr key={f.fecha}>
                    <td className={CELDA}>{formatearFecha(f.fecha)}</td>
                    <td className={CELDA}>{f.recibidas}</td>
                    <td className={CELDA}>{f.entregadas}</td>
                  </tr>
                ))}
              </Tabla>

              <p className="text-xs text-ink-2">
                Calculado por la base de datos ({formatearFechaHora(d.generado_en)}). La velocidad real sale del historial
                de posiciones, que se guarda solo durante los viajes en ruta y se borra a los 30 días.
              </p>
            </>
          ) : null}
        </>
      ) : null}
    </LayoutEscritorio>
  );
}
