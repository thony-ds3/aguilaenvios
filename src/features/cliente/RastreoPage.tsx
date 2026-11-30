// [FE] Cliente 1/4 · Seguimiento en tiempo real: guía + fecha de exportación → chófer en el mapa (Realtime)
// [FE · SISTEMA] v1.1: hora estimada de llegada (RPC eta_mi_guia), punto de entrega en el mapa y
// botón para vincular la guía cuando se rastrea con el código de 12 caracteres. La ubicación del
// chófer sigue siendo solo para el dueño de la guía (RLS puede_ver_ubicacion, migración 010).
import { useEffect, useState } from 'react';
import { useForm } from 'react-hook-form';
import { zodResolver } from '@hookform/resolvers/zod';
import { z } from 'zod';
import { Link } from 'react-router-dom';
import { LayoutMovil } from '@/components/LayoutMovil';
import { useAuth } from '@/hooks/useAuth';
import { Campo, CampoControlado } from '@/components/Campo';
import { Alerta, Boton, ChipEstado, Cargando, ErrorMsg, Tarjeta, Vacio } from '@/components/ui';
import { MapaRastreo } from '@/components/MapaRastreo';
import { SelectorTipoMapa, type TipoMapa } from '@/components/Mapas';
import { useEtaGuia, useRastrearGuia, useVincularGuia } from '@/hooks/useCliente';
import { useCanalGuia, useUbicacionEnVivo } from '@/hooks/useRastreo';
import { useMiSolicitud, useSolicitarUbicacion, useUbicacionCliente, useCompartirUbicacionCliente } from '@/hooks/useSolicitudes';
import { busquedaRastreoSchema, filtrarGuia, hoyISO, RE_CODIGO_RASTREO } from '@/lib/validacion';
import { formatearFechaHora, formatearHora } from '@/lib/formato';
import type { EtaGuia } from '@/lib/tipos';

const rastreoSchema = busquedaRastreoSchema;

// [FE · SISTEMA] v1.1 · Hora estimada de llegada. Es una estimación (sin tráfico): se muestra
// como rango aproximado y con la cantidad de paradas que faltan antes de la del cliente.
function HoraEstimada({ eta, cargando }: { eta: EtaGuia | undefined; cargando: boolean }) {
  if (cargando && !eta) return <p className="text-sm text-ink-2">Calculando la hora estimada…</p>;
  if (!eta) return null;
  if (!eta.disponible) {
    if (eta.motivo === 'sin_gps') {
      return (
        <p className="text-sm text-ink-2">
          La hora estimada aparecerá cuando el chófer comparta su ubicación
          {typeof eta.paradas_antes === 'number' ? ` (faltan ${eta.paradas_antes} parada(s) antes de la tuya)` : ''}.
        </p>
      );
    }
    if (eta.motivo === 'sin_coordenadas') {
      return (
        <p className="text-sm text-ink-2">
          Tu guía no tiene el punto de entrega marcado en el mapa, así que no podemos estimar la hora
          {typeof eta.paradas_antes === 'number' ? `. Faltan ${eta.paradas_antes} parada(s) antes de la tuya` : ''}.
        </p>
      );
    }
    return null;
  }
  const antes = eta.paradas_antes ?? 0;
  return (
    <div className="space-y-1 rounded-[14px] border border-line bg-soft/40 p-3">
      <p className="text-sm font-bold text-ink">
        Llegada estimada: {formatearHora(eta.eta)} <span className="font-semibold text-ink-2">(en ~{eta.minutos} min)</span>
      </p>
      <p className="text-xs text-ink-2">
        {antes === 0 ? 'Tu entrega es la próxima parada.' : `Faltan ${antes} parada(s) antes de la tuya.`} Distancia
        estimada: {String(eta.distancia_km ?? 0).replace('.', ',')} km.{' '}
        {eta.velocidad_calibrada
          ? `Calculada con la velocidad real reciente del chófer (${String(eta.velocidad_kmh).replace('.', ',')} km/h).`
          : `Calculada con ${eta.velocidad_kmh ?? 20} km/h promedio.`}{' '}
        No considera el tráfico: puede variar.
      </p>
    </div>
  );
}
type RastreoValores = z.infer<typeof rastreoSchema>;

export default function RastreoPage() {
  const { user } = useAuth();
  const rastrear = useRastrearGuia();
  const [busqueda, setBusqueda] = useState<RastreoValores | null>(null);
  const [ahora, setAhora] = useState(() => Date.now());

  const { control, register, handleSubmit, formState: { errors } } = useForm<RastreoValores>({
    resolver: zodResolver(rastreoSchema),
    defaultValues: { consulta: '', fecha: '' },
  });

  const resultado = rastrear.data ?? null;
  // Migración 012: la RPC devuelve `vinculada`. Se mantiene el respaldo anterior
  // para que la pantalla siga funcionando si la migración aún no está aplicada.
  const vinculada = resultado?.vinculada ?? Boolean(resultado?.destinatario || resultado?.direccion_entrega);
  const [tipoMapa, setTipoMapa] = useState<TipoMapa>('osm');
  // [FE · SISTEMA] v1.1: por código (secreto) la base entrega el detalle aunque la guía no esté
  // vinculada; por número + fecha, solo al dueño.
  const puedeVerDetalle = resultado?.puede_ver_detalle ?? vinculada;
  const porCodigo = Boolean(busqueda && RE_CODIGO_RASTREO.test(busqueda.consulta.trim().toUpperCase()));
  const enRuta = resultado?.estado === 'en_ruta' && Boolean(resultado.chofer_id);
  // La posición del chófer solo se consulta si la guía es del cliente: RLS la negaría igual.
  const ubicacion = useUbicacionEnVivo(enRuta && vinculada ? (resultado?.chofer_id ?? null) : null);
  const vincular = useVincularGuia();
  const eta = useEtaGuia(enRuta && vinculada ? (resultado?.id ?? null) : null, ubicacion.data?.actualizado ?? null);
  const destino =
    typeof eta.data?.destino_lat === 'number' && typeof eta.data?.destino_lng === 'number'
      ? { lat: eta.data.destino_lat, lng: eta.data.destino_lng }
      : null;
  const solicitud = useMiSolicitud(vinculada ? (resultado?.id ?? null) : null);
  const pedirUbicacion = useSolicitarUbicacion(vinculada ? (resultado?.id ?? null) : null);
  const clienteId = vinculada ? (user?.id ?? null) : null;
  const guiaId = vinculada ? (resultado?.id ?? null) : null;
  const ubicacionCliente = useUbicacionCliente(clienteId, guiaId);
  const compartirUbicacionCliente = useCompartirUbicacionCliente(guiaId);
  const [compartiendoMiUbicacion, setCompartiendoMiUbicacion] = useState(false);

  // Si la guía cambia de estado mientras se mira, se vuelve a consultar sola
  useCanalGuia(resultado?.numero ?? null, () => {
    if (busqueda) rastrear.mutate(busqueda);
  });

  // Reloj para mostrar "hace N segundos" de la última actualización
  useEffect(() => {
    const t = setInterval(() => setAhora(Date.now()), 1000);
    return () => clearInterval(t);
  }, []);

  const onSubmit = (v: RastreoValores) => {
    vincular.reset();
    setBusqueda(v);
    rastrear.mutate(v);
  };

  // [FE · SISTEMA] v1.1: vincula con el código (RPC vincular_guia_codigo) y vuelve a rastrear
  const agregarYVer = async () => {
    if (!busqueda) return;
    try {
      await vincular.mutateAsync(busqueda.consulta);
      rastrear.mutate(busqueda);
    } catch {
      // El mensaje se muestra desde vincular.error
    }
  };

  const segundos = ubicacion.data
    ? Math.max(0, Math.round((ahora - new Date(ubicacion.data.actualizado).getTime()) / 1000))
    : null;

  // Una ubicación de más de 45 s puede ser de una pestaña cerrada o sin señal.
  const ubicacionFresca = Boolean(ubicacion.data && segundos !== null && segundos <= 45);
  const solicitudActiva =
    solicitud.data?.estado === 'pendiente' || solicitud.data?.estado === 'vista';
  const segundosParaReintentar = solicitud.data
    ? Math.max(0, 60 - Math.round((ahora - new Date(solicitud.data.creada_en).getTime()) / 1000))
    : 0;
  const pedidoBloqueado = Boolean(solicitudActiva && segundosParaReintentar > 0);

  return (
    <LayoutMovil titulo="Rastreo en vivo" subtitulo="Busca tu guía con la fecha de exportación y sigue a tu chófer.">
      <Tarjeta>
        <form onSubmit={handleSubmit(onSubmit)} noValidate className="space-y-4">
          <CampoControlado
            control={control}
            name="consulta"
            filtro={filtrarGuia}
            etiqueta="Número de guía o código de rastreo"
            placeholder="AE-000001 o 1A2B3C4D5E6F"
            autoCapitalize="characters"
            ayuda="El número AE-000000 necesita la fecha. El código de 12 caracteres no."
            error={errors.consulta?.message}
          />
          <Campo
            etiqueta="Fecha de exportación"
            type="date"
            max={hoyISO()}
            error={errors.fecha?.message}
            {...register('fecha')}
          />
          <Boton type="submit" className="w-full" disabled={rastrear.isPending}>
            {rastrear.isPending ? 'Buscando…' : 'Rastrear envío'}
          </Boton>
        </form>
      </Tarjeta>

      {rastrear.isPending ? <Cargando mensaje="Buscando tu guía…" /> : null}

      {rastrear.isError && !rastrear.isPending ? (
        <ErrorMsg mensaje={rastrear.error.message} onReintentar={() => busqueda && rastrear.mutate(busqueda)} />
      ) : null}

      {resultado && !rastrear.isPending ? (
        <Tarjeta className="space-y-4">
          <div className="flex items-center justify-between gap-2">
            <p className="text-lg font-extrabold text-ink">{resultado.numero}</p>
            <ChipEstado estado={resultado.estado} />
          </div>
          {puedeVerDetalle && (resultado.destinatario || resultado.direccion_entrega) ? (
            <div className="space-y-1 text-sm text-ink-2">
              <p>
                <span className="font-bold text-ink">Destinatario:</span> {resultado.destinatario}
              </p>
              <p>
                <span className="font-bold text-ink">Dirección:</span> {resultado.direccion_entrega}
              </p>
            </div>
          ) : null}
          {vinculada ? null : porCodigo && puedeVerDetalle ? (
            <div className="space-y-2 rounded-[14px] border border-line bg-soft/40 p-3">
              <p className="text-sm text-ink-2">
                Para ver al chófer en el mapa y la hora estimada, agrega esta guía a tu cuenta. Por privacidad, solo el
                dueño de la guía ve la ubicación del chófer.
              </p>
              {vincular.isError ? <Alerta tipo="error">{vincular.error.message}</Alerta> : null}
              <Boton className="w-full" onClick={() => void agregarYVer()} disabled={vincular.isPending}>
                {vincular.isPending ? 'Agregando…' : 'Agregar a Mis envíos y ver al chófer'}
              </Boton>
            </div>
          ) : (
            <Alerta tipo="info">
              Esta guía aún no está vinculada a tu cuenta. Por seguridad solo mostramos el estado.
              <Link to="/cliente/guias" className="ml-1 font-bold text-brand underline underline-offset-4">
                Agrégala con tu código de 12 caracteres
              </Link>{' '}
              para ver destinatario, dirección y chófer.
            </Alerta>
          )}

          {enRuta && !vinculada ? (
            <Alerta tipo="info">Tu envío está en ruta{resultado.chofer_nombre ? ` con ${resultado.chofer_nombre}` : ''}.</Alerta>
          ) : enRuta ? (
            <div className="space-y-3">
              {ubicacion.isPending ? <Cargando mensaje="Buscando la ubicación del chófer…" /> : null}
              {ubicacion.isError ? (
                <ErrorMsg mensaje={ubicacion.error.message} onReintentar={() => void ubicacion.refetch()} />
              ) : null}
              {ubicacion.data ? (
                <div className="space-y-2">
                  <div className="flex items-center gap-2">
                    <SelectorTipoMapa tipoMapa={tipoMapa} onCambio={setTipoMapa} />
                  </div>
                  <MapaRastreo
                    lat={ubicacion.data.lat}
                    lng={ubicacion.data.lng}
                    destino={destino}
                    tipoMapa={tipoMapa}
                    etiqueta={`Ubicación del chófer de la guía ${resultado.numero}`}
                  />
                </div>
              ) : null}
              {!ubicacion.isPending && !ubicacion.isError && !ubicacion.data ? (
                <Vacio
                  titulo="Esperando al chófer"
                  texto="El chófer todavía no comparte su ubicación GPS. Puedes pedírsela con el botón de abajo."
                />
              ) : null}
              {ubicacion.data && !ubicacionFresca ? (
                <Alerta tipo="info">
                  La última ubicación tiene {segundos} s. El chófer pudo cerrar la app o perder la señal; puedes pedirle
                  que la comparta de nuevo.
                </Alerta>
              ) : null}
              <p className="text-sm text-ink">
                <span className="font-bold">Chófer:</span> {resultado.chofer_nombre ?? 'Asignado'}
              </p>
              <HoraEstimada eta={eta.data} cargando={eta.isPending} />
              <p className="text-xs text-ink-2">
                {ubicacion.data
                  ? `Última actualización: hace ${segundos} s (${formatearFechaHora(ubicacion.data.actualizado)})`
                  : 'Sin actualizaciones todavía'}
              </p>

              {!ubicacionFresca && vinculada && resultado.id ? (
                <div className="space-y-2 rounded-[14px] border border-line bg-soft/40 p-3">
                  <p className="text-sm font-bold text-ink">¿Dónde está mi pedido?</p>
                  <p className="text-sm text-ink-2">
                    Pídele al chófer que comparta su ubicación. Le llegará un aviso en su pantalla.
                  </p>
                  {solicitud.data?.estado === 'pendiente' ? (
                    <Alerta tipo="info">Solicitud enviada. Esperando que el chófer comparta su ubicación.</Alerta>
                  ) : null}
                  {solicitud.data?.estado === 'vista' ? (
                    <Alerta tipo="info">
                      El chófer vio tu solicitud. En cuanto comparta su ubicación, la verás aquí.
                    </Alerta>
                  ) : null}
                  {solicitud.data?.estado === 'atendida' ? (
                    <Alerta tipo="ok">
                      El chófer atendió tu solicitud. La ubicación aparecerá en unos segundos.
                    </Alerta>
                  ) : null}
                  {solicitud.isError ? <Alerta tipo="info">{solicitud.error.message}</Alerta> : null}
                  {pedirUbicacion.isError ? <Alerta tipo="error">{pedirUbicacion.error.message}</Alerta> : null}
                  <Boton
                    variante="secundaria"
                    className="w-full"
                    disabled={solicitud.isPending || pedirUbicacion.isPending || pedidoBloqueado}
                    onClick={() => pedirUbicacion.mutate(undefined)}
                  >
                    {pedirUbicacion.isPending
                      ? 'Enviando…'
                      : pedidoBloqueado
                        ? `Pedir de nuevo en ${segundosParaReintentar} s`
                        : 'Pedir ubicación al chófer'}
                  </Boton>
                </div>
              ) : null}

              {ubicacionFresca ? (
                <Alerta tipo="ok">El chófer está compartiendo su ubicación en vivo.</Alerta>
              ) : null}

              {/* Cliente comparte SU ubicación con el chófer */}
              {ubicacionCliente.data || compartiendoMiUbicacion ? (
                <div className="space-y-2 rounded-[14px] border border-brand/40 bg-soft/60 p-3">
                  <p className="text-sm font-bold text-ink">¿El chófer sabe dónde estás tú?</p>
                  <p className="text-sm text-ink-2">
                    Comparte tu ubicación para que el chófer pueda coordinar la entrega contigo.
                  </p>
                  {ubicacionCliente.data ? (
                    <>
                      <Alerta tipo="ok">
                        Compartiendo tu ubicación. Última actualización:{' '}
                        {formatearFechaHora(ubicacionCliente.data.actualizado)}
                      </Alerta>
                      <Boton
                        variante="peligro"
                        className="w-full"
                        disabled={compartirUbicacionCliente.isPending}
                        onClick={() => compartirUbicacionCliente.mutate(false)}
                      >
                        {compartirUbicacionCliente.isPending ? 'Deteniendo…' : 'Dejar de compartir'}
                      </Boton>
                    </>
                  ) : (
                    <Boton
                      className="w-full"
                      disabled={compartirUbicacionCliente.isPending}
                      onClick={() => {
                        setCompartiendoMiUbicacion(true);
                        compartirUbicacionCliente.mutate(true);
                          setCompartiendoMiUbicacion(false);
                      }}
                    >
                      {compartirUbicacionCliente.isPending ? 'Activando…' : 'Compartir mi ubicación'}
                    </Boton>
                  )}
                  {compartirUbicacionCliente.isError ? (
                    <Alerta tipo="error">{compartirUbicacionCliente.error.message}</Alerta>
                  ) : null}
                </div>
              ) : null}
            </div>
          ) : resultado.estado === 'en_ruta' ? (
            <Alerta tipo="info">
              Tu envío está en ruta, pero todavía no tiene un chófer asignado. Vuelve a consultar en unos minutos.
            </Alerta>
          ) : resultado.estado === 'entregada' ? (
            <Alerta tipo="ok">Entregada el {formatearFechaHora(resultado.entregada_at)}.</Alerta>
          ) : (
            <Alerta tipo="info">
              Tu envío todavía no está en ruta. El mapa en vivo se activa cuando el chófer salga con tu guía.
            </Alerta>
          )}

          {resultado.id ? (
            <Link
              to={`/cliente/guias/${resultado.id}`}
              className="inline-flex min-h-[52px] w-full items-center justify-center rounded-[14px] border-[1.5px] border-brand bg-white px-5 font-bold text-brand hover:bg-soft"
            >
              Ver historial de estados
            </Link>
          ) : null}
        </Tarjeta>
      ) : null}

      {!resultado && !rastrear.isPending && !rastrear.isError ? (
        <Vacio
          titulo="Sigue tu pedido"
          texto="Escribe el número de guía y la fecha, o el código de 12 caracteres que te entregaron en recepción."
        />
      ) : null}
    </LayoutMovil>
  );
}
