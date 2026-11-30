// [FE] Mapa OpenStreetMap (gratis, sin tarjeta) con el marcador del chófer. Se re-centra al moverse.
// [FE · SISTEMA] v1.1: usa el proveedor de mosaicos configurable (VITE_TILES_URL), igual que el
// resto de los mapas, y muestra el punto de entrega de la guía del propio cliente si existe.
import { useEffect } from 'react';
import { MapContainer, Marker, TileLayer, useMap } from 'react-leaflet';
import { divIcon, latLngBounds } from 'leaflet';
import { TIPOS_MAPA, type TipoMapa } from '@/components/Mapas';

const icono = divIcon({
  className: '',
  html: '<div style="width:22px;height:22px;border-radius:50%;background:#C84E00;border:4px solid #fff;box-shadow:0 0 0 4px rgba(242,106,27,.45)"></div>',
  iconSize: [22, 22],
  iconAnchor: [11, 11],
});

const iconoDestino = divIcon({
  className: '',
  html: '<div style="width:22px;height:22px;border-radius:50% 50% 50% 0;transform:rotate(-45deg);background:#1F1A17;border:3px solid #fff;box-shadow:0 1px 4px rgba(0,0,0,.45)"></div>',
  iconSize: [22, 22],
  iconAnchor: [11, 22],
});

// Sin destino: el mapa sigue al chófer. Con destino (v1.1): al abrir se encuadran ambos puntos
// y después solo se mueve si el chófer sale de la vista, para no perder el punto de entrega.
function Seguir({ lat, lng, destino }: { lat: number; lng: number; destino?: { lat: number; lng: number } | null }) {
  const map = useMap();
  const dLat = destino?.lat;
  const dLng = destino?.lng;
  useEffect(() => {
    if (typeof dLat === 'number' && typeof dLng === 'number') {
      map.fitBounds(latLngBounds([[lat, lng], [dLat, dLng]]), { padding: [32, 32], maxZoom: 16 });
    }
    // Solo al cambiar el destino: el seguimiento del chófer lo hace el efecto de abajo
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [dLat, dLng, map]);
  useEffect(() => {
    if (typeof dLat === 'number' && typeof dLng === 'number') {
      if (!map.getBounds().contains([lat, lng])) map.panTo([lat, lng], { animate: true });
      return;
    }
    map.panTo([lat, lng], { animate: true });
  }, [lat, lng, dLat, dLng, map]);
  return null;
}

export function MapaRastreo({
  lat,
  lng,
  etiqueta,
  destino,
  tipoMapa = 'osm',
}: {
  lat: number;
  lng: number;
  etiqueta: string;
  destino?: { lat: number; lng: number } | null;
  tipoMapa?: TipoMapa;
}) {
  const proveedor = TIPOS_MAPA[tipoMapa];
  const textoDestino = destino ? ' El marcador oscuro es el punto de entrega.' : '';
  return (
    <div
      role="img"
      aria-label={`Mapa en vivo. ${etiqueta}. Posición actual: latitud ${lat.toFixed(5)}, longitud ${lng.toFixed(5)}.${textoDestino}`}
      className="isolate h-64 w-full overflow-hidden rounded-[16px] border border-line"
    >
      <MapContainer center={[lat, lng]} zoom={15} scrollWheelZoom={false} className="h-full w-full">
        <TileLayer url={proveedor.url} attribution={proveedor.attribution} />
        {destino ? <Marker position={[destino.lat, destino.lng]} icon={iconoDestino} /> : null}
        <Marker position={[lat, lng]} icon={icono} />
        <Seguir lat={lat} lng={lng} destino={destino} />
      </MapContainer>
    </div>
  );
}
