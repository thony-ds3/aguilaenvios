// [FE] Tipos alineados 1:1 con aguila_envios_supabase_v2.sql (y con el esquema de referencia).

export type Rol = 'superadmin' | 'admin' | 'recepcion' | 'logistica' | 'chofer' | 'cliente';
export type EstadoGuia = 'enviada_a_logistica' | 'asignada' | 'en_ruta' | 'entregada' | 'incidencia';
export type EstadoViaje = 'programado' | 'en_ruta' | 'finalizado' | 'cancelado';
export type MetodoPago = 'efectivo' | 'qr' | 'transferencia';

export interface Recinto {
  id: string;
  nombre: string;
  departamento: string;
  direccion: string | null;
  // [FE · SISTEMA] Migración 013: ubicación del recinto (opcional), punto de partida del agente
  lat?: number | null;
  lng?: number | null;
  activo: boolean;
  created_at: string;
}

export interface Perfil {
  id: string;
  nombres: string;
  apellidos: string | null;
  telefono: string | null;
  rol: Rol;
  recinto_id: string | null;
  activo: boolean;
  created_at: string;
}

export interface Viaje {
  id: string;
  recinto_id: string;
  fecha_viaje: string;
  chofer_id: string | null;
  estado: EstadoViaje;
  creado_por: string | null;
  salida_at: string | null;
  created_at: string;
}

export interface Guia {
  id: string;
  numero: string;
  recinto_id: string;
  cliente_id: string | null;
  remitente: string;
  destinatario: string;
  telefono_destinatario: string | null;
  direccion_entrega: string;
  lat: number | null;
  lng: number | null;
  cantidad_paquetes: number;
  peso_kg: number;
  costo: number;
  pagada: boolean;
  estado: EstadoGuia;
  fecha_recepcion: string;
  viaje_id: string | null;
  orden_parada: number | null;
  entregada_at: string | null;
  // Migración 006: código aleatorio para rastrear sin exponer el número correlativo
  codigo_rastreo?: string | null;
  created_at: string;
}

export interface HistorialItem {
  id: number;
  guia_id: string;
  estado: EstadoGuia;
  usuario_id: string | null;
  fecha: string;
}

export interface Ubicacion {
  chofer_id: string;
  lat: number;
  lng: number;
  actualizado: string;
}

// Migración 014: última ubicación conocida del cliente (una fila por cliente).
export interface UbicacionCliente {
  cliente_id: string;
  lat: number;
  lng: number;
  actualizado: string;
  guia_id: string | null;
}

// Migración 012: aviso del cliente para que el chófer comparta su ubicación.
export type EstadoSolicitudUbicacion = 'pendiente' | 'vista' | 'atendida' | 'expirada' | 'cancelada';

export interface SolicitudUbicacion {
  id: string;
  guia_id: string;
  cliente_id: string;
  chofer_id: string | null;
  viaje_id: string | null;
  estado: EstadoSolicitudUbicacion;
  mensaje: string | null;
  creada_en: string;
  vista_en: string | null;
  atendida_en: string | null;
  expira_en: string;
}

export interface SolicitudUbicacionRespuesta {
  id: string;
  estado: EstadoSolicitudUbicacion;
  creada_en: string;
  expira_en: string;
  reutilizada: boolean;
  puede_reintentar_en: string | null;
}

export interface ResumenCliente {
  cliente_id: string;
  total: number;
  en_ruta: number;
  entregadas: number;
}

// Fila de la vista paradas_chofer
export interface Parada {
  viaje_id: string;
  orden_parada: number | null;
  guia_id: string;
  numero: string;
  destinatario: string;
  direccion_entrega: string;
  lat: number | null;
  lng: number | null;
  estado: EstadoGuia;
}

// Respuesta de la función rastrear_guia (ver supabase/migrations/002_rastreo_cliente.sql)
export interface RastreoRespuesta {
  // La RPC devuelve id/destinatario/dirección solo si la guía pertenece al cliente.
  // Para guías sin dueño, `rastrear_guia` entrega únicamente numero, estado y fechas.
  id: string | null;
  numero: string;
  codigo_rastreo?: string | null;
  estado: EstadoGuia;
  // Migración 012: true si la guía pertenece a la cuenta que consulta.
  vinculada?: boolean;
  // true si la RPC puede devolver destinatario, dirección y chófer. El código
  // de rastreo es secreto, así que una guía sin vincular consultada por código
  // sí muestra el detalle; por número + fecha, no.
  puede_ver_detalle?: boolean;
  destinatario: string | null;
  direccion_entrega: string | null;
  fecha_recepcion: string;
  entregada_at: string | null;
  chofer_id: string | null;
  chofer_nombre: string | null;
}

// [FE · SISTEMA] Migración 013: respuesta de la RPC eta_mi_guia (hora estimada de llegada).
// Solo totales: la base nunca devuelve coordenadas ni datos de las paradas de otros clientes.
export type MotivoSinEta = 'no_en_ruta' | 'sin_coordenadas' | 'sin_gps';

export interface EtaGuia {
  disponible: boolean;
  motivo?: MotivoSinEta;
  estado?: EstadoGuia;
  paradas_antes?: number;
  paradas_sin_coordenadas?: number;
  distancia_km?: number;
  minutos?: number;
  eta?: string;
  velocidad_kmh?: number;
  velocidad_calibrada?: boolean;
  servicio_min?: number;
  gps_actualizado?: string;
  destino_lat?: number;
  destino_lng?: number;
}

// [FE · SISTEMA] Migración 013: respuesta de la RPC indicadores_gestion (tabla 13 del documento)
export interface IndicadoresGestion {
  recinto_id: string | null;
  desde: string;
  hasta: string;
  recibidas: {
    total: number;
    entregadas: number;
    en_ruta: number;
    pendientes: number;
    incidencia: number;
    pct_incidencia: number | null;
    cobrado: number;
    por_cobrar: number;
  };
  salidas: {
    viajes: number;
    guias_en_ruta: number;
    entregadas: number;
    pct_entregas: number | null;
    tiempo_promedio_min: number | null;
    tiempo_mediana_min: number | null;
  };
  choferes: {
    chofer_id: string;
    nombre: string;
    viajes: number;
    entregas: number;
    tiempo_promedio_min: number | null;
    velocidad_kmh: number | null;
  }[];
  gps: {
    en_ruta: number;
    con_senal: number;
    sin_senal: number;
    detalle: { chofer_id: string; nombre: string; segundos: number | null }[];
  };
  por_dia: { fecha: string; recibidas: number; entregadas: number }[];
  generado_en: string;
}
