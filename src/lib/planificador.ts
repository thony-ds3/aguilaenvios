// [FE · SISTEMA] Agente planificador «Sugerir orden» (capítulo 8 del documento, versión 1.1).
// Agente basado en objetivos: busca la secuencia de paradas de menor costo y estima la hora
// de llegada a cada una. Se ejecuta en el navegador de logística con los datos que ya puede
// leer (las guías de su viaje); no envía coordenadas a ningún servicio externo.
//
//   · Costo del camino: haversine × 1,3 (factor de rodeo del prototipo).
//   · Hasta 12 paradas: A* con heurística MST (admisible y consistente → orden óptimo).
//   · Más de 12, o si A* supera el límite de nodos: voraz (vecino más cercano) + 2-opt.
//   · ETA(k) = Σ dᵢ ÷ v + (k − 1) × t_servicio, con v = 20 km/h y t_servicio = 5 min.
//
// El recorrido es abierto: empieza en el recinto (si tiene coordenadas) y termina en la
// última entrega. Si el recinto no tiene coordenadas, el agente elige también la primera
// parada. Las guías sin punto en el mapa se dejan al final, en su orden actual.

export interface PuntoGeo {
  lat: number;
  lng: number;
}

export interface ParadaPlan {
  id: string;
  lat: number | null;
  lng: number | null;
}

export type MetodoPlan = 'a_estrella' | 'voraz_2opt' | 'sin_cambios';

export interface Sugerencia {
  // Ids de TODAS las paradas en el orden sugerido (las que no tienen coordenadas, al final)
  orden: string[];
  metodo: MetodoPlan;
  optimo: boolean;
  kmActual: number;
  kmSugerido: number;
  ahorroPct: number;
  nodosExpandidos: number;
  sinCoordenadas: number;
  conInicio: boolean;
  // Minutos acumulados hasta cada parada, en el orden sugerido (null si no tiene coordenadas)
  etaMin: (number | null)[];
}

export const FACTOR_RODEO = 1.3;
export const VELOCIDAD_KMH = 20;
export const SERVICIO_MIN = 5;
export const LIMITE_A_ESTRELLA = 12;
export const MAX_NODOS = 200_000;

const RADIO_TIERRA_KM = 6371.0088;

export function haversineKm(a: PuntoGeo, b: PuntoGeo): number {
  const rad = Math.PI / 180;
  const dLat = (b.lat - a.lat) * rad;
  const dLng = (b.lng - a.lng) * rad;
  const s =
    Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLng / 2) ** 2;
  return 2 * RADIO_TIERRA_KM * Math.asin(Math.min(1, Math.sqrt(s)));
}

export function distanciaVialKm(a: PuntoGeo, b: PuntoGeo): number {
  return haversineKm(a, b) * FACTOR_RODEO;
}

// Longitud de un recorrido abierto (con o sin punto de inicio)
export function longitudRuta(inicio: PuntoGeo | null, puntos: PuntoGeo[]): number {
  let total = 0;
  let previo = inicio;
  for (const p of puntos) {
    if (previo) total += distanciaVialKm(previo, p);
    previo = p;
  }
  return total;
}

// Minutos acumulados hasta cada punto: Σ d ÷ v + (k − 1) × t_servicio
export function estimarLlegadas(
  inicio: PuntoGeo | null,
  puntos: PuntoGeo[],
  velocidadKmh = VELOCIDAD_KMH,
  servicioMin = SERVICIO_MIN,
): number[] {
  const llegadas: number[] = [];
  let km = 0;
  let previo = inicio;
  puntos.forEach((p, k) => {
    if (previo) km += distanciaVialKm(previo, p);
    previo = p;
    llegadas.push(Math.round((km / velocidadKmh) * 60 + k * servicioMin));
  });
  return llegadas;
}

// ---------- Búsqueda ----------

// Matriz de distancias. Índice 0..n-1 = paradas; n = inicio (si existe).
function matriz(puntos: PuntoGeo[], inicio: PuntoGeo | null): number[][] {
  const todos = inicio ? [...puntos, inicio] : puntos;
  return todos.map((a) => todos.map((b) => distanciaVialKm(a, b)));
}

// Costo del árbol de expansión mínima (Prim, O(k²)) sobre los nodos indicados
function costoMst(nodos: number[], d: number[][]): number {
  if (nodos.length <= 1) return 0;
  const enArbol = new Array<boolean>(nodos.length).fill(false);
  const mejor = new Array<number>(nodos.length).fill(Infinity);
  mejor[0] = 0;
  let total = 0;
  for (let paso = 0; paso < nodos.length; paso += 1) {
    let elegido = -1;
    for (let i = 0; i < nodos.length; i += 1) {
      if (!enArbol[i] && (elegido === -1 || mejor[i] < mejor[elegido])) elegido = i;
    }
    enArbol[elegido] = true;
    total += mejor[elegido];
    for (let i = 0; i < nodos.length; i += 1) {
      if (!enArbol[i]) {
        const c = d[nodos[elegido]][nodos[i]];
        if (c < mejor[i]) mejor[i] = c;
      }
    }
  }
  return total;
}

// Cola de prioridad mínima (montículo binario) por f = g + h
class Monticulo<T> {
  private datos: { f: number; v: T }[] = [];
  get tamano(): number {
    return this.datos.length;
  }
  poner(f: number, v: T): void {
    const d = this.datos;
    d.push({ f, v });
    let i = d.length - 1;
    while (i > 0) {
      const padre = (i - 1) >> 1;
      if (d[padre].f <= d[i].f) break;
      [d[padre], d[i]] = [d[i], d[padre]];
      i = padre;
    }
  }
  sacar(): T | undefined {
    const d = this.datos;
    if (d.length === 0) return undefined;
    const tope = d[0];
    const ultimo = d.pop() as { f: number; v: T };
    if (d.length > 0) {
      d[0] = ultimo;
      let i = 0;
      for (;;) {
        const izq = 2 * i + 1;
        const der = izq + 1;
        let menor = i;
        if (izq < d.length && d[izq].f < d[menor].f) menor = izq;
        if (der < d.length && d[der].f < d[menor].f) menor = der;
        if (menor === i) break;
        [d[menor], d[i]] = [d[i], d[menor]];
        i = menor;
      }
    }
    return tope.v;
  }
}

interface Nodo {
  actual: number; // -1 = inicio virtual (sin recinto), n = recinto
  mascara: number;
  g: number;
  camino: number[];
}

// A* sobre estados (parada actual, paradas visitadas). Devuelve null si supera maxNodos.
export function aEstrella(
  puntos: PuntoGeo[],
  inicio: PuntoGeo | null,
  maxNodos = MAX_NODOS,
): { camino: number[]; costo: number; nodos: number } | null {
  const n = puntos.length;
  if (n === 0) return { camino: [], costo: 0, nodos: 0 };
  // La máscara de visitadas es un entero de 32 bits: más de 20 paradas no cabe en memoria
  if (n > 20) return null;
  const d = matriz(puntos, inicio);
  const idxInicio = inicio ? n : -1;
  const completo = (1 << n) - 1;
  const cacheH = new Map<number, number>();

  const h = (actual: number, mascara: number): number => {
    const clave = mascara * 32 + (actual + 1);
    const previo = cacheH.get(clave);
    if (previo !== undefined) return previo;
    const nodos: number[] = [];
    if (actual >= 0) nodos.push(actual);
    for (let i = 0; i < n; i += 1) if (!(mascara & (1 << i))) nodos.push(i);
    const valor = costoMst(nodos, d);
    cacheH.set(clave, valor);
    return valor;
  };
  const costo = (de: number, a: number): number => (de === -1 ? 0 : d[de][a]);

  const abiertos = new Monticulo<Nodo>();
  const mejorG = new Map<number, number>();
  abiertos.poner(h(idxInicio, 0), { actual: idxInicio, mascara: 0, g: 0, camino: [] });
  let expandidos = 0;

  while (abiertos.tamano > 0) {
    const nodo = abiertos.sacar() as Nodo;
    const clave = nodo.mascara * 32 + (nodo.actual + 1);
    const conocido = mejorG.get(clave);
    if (conocido !== undefined && conocido < nodo.g - 1e-12) continue;
    if (nodo.mascara === completo) return { camino: nodo.camino, costo: nodo.g, nodos: expandidos };
    expandidos += 1;
    if (expandidos > maxNodos) return null;

    for (let siguiente = 0; siguiente < n; siguiente += 1) {
      if (nodo.mascara & (1 << siguiente)) continue;
      const mascara = nodo.mascara | (1 << siguiente);
      const g = nodo.g + costo(nodo.actual, siguiente);
      const claveHijo = mascara * 32 + (siguiente + 1);
      const previo = mejorG.get(claveHijo);
      if (previo !== undefined && previo <= g + 1e-12) continue;
      mejorG.set(claveHijo, g);
      abiertos.poner(g + h(siguiente, mascara), { actual: siguiente, mascara, g, camino: [...nodo.camino, siguiente] });
    }
  }
  return null;
}

function costoCamino(camino: number[], d: number[][], idxInicio: number): number {
  let total = 0;
  let previo = idxInicio;
  for (const i of camino) {
    if (previo >= 0) total += d[previo][i];
    previo = i;
  }
  return total;
}

// Vecino más cercano. Sin recinto, prueba cada parada como inicio y se queda con la mejor.
export function voraz(puntos: PuntoGeo[], inicio: PuntoGeo | null): number[] {
  const n = puntos.length;
  if (n === 0) return [];
  const d = matriz(puntos, inicio);
  const desde = (primero: number): number[] => {
    const camino = [primero];
    const visitado = new Array<boolean>(n).fill(false);
    visitado[primero] = true;
    for (let paso = 1; paso < n; paso += 1) {
      const ultimo = camino[camino.length - 1];
      let mejor = -1;
      for (let i = 0; i < n; i += 1) {
        if (!visitado[i] && (mejor === -1 || d[ultimo][i] < d[ultimo][mejor])) mejor = i;
      }
      visitado[mejor] = true;
      camino.push(mejor);
    }
    return camino;
  };
  if (inicio) {
    let primero = 0;
    for (let i = 1; i < n; i += 1) if (d[n][i] < d[n][primero]) primero = i;
    return desde(primero);
  }
  let mejorCamino = desde(0);
  let mejorCosto = costoCamino(mejorCamino, d, -1);
  for (let i = 1; i < n; i += 1) {
    const camino = desde(i);
    const c = costoCamino(camino, d, -1);
    if (c < mejorCosto - 1e-12) {
      mejorCamino = camino;
      mejorCosto = c;
    }
  }
  return mejorCamino;
}

// Búsqueda local 2-opt: invierte tramos mientras la ruta se acorte
export function dosOpt(camino: number[], puntos: PuntoGeo[], inicio: PuntoGeo | null): number[] {
  const d = matriz(puntos, inicio);
  const idxInicio = inicio ? puntos.length : -1;
  let mejor = [...camino];
  let mejorCosto = costoCamino(mejor, d, idxInicio);
  let mejora = true;
  while (mejora) {
    mejora = false;
    for (let i = 0; i < mejor.length - 1; i += 1) {
      for (let j = i + 1; j < mejor.length; j += 1) {
        const candidato = [...mejor.slice(0, i), ...mejor.slice(i, j + 1).reverse(), ...mejor.slice(j + 1)];
        const c = costoCamino(candidato, d, idxInicio);
        if (c < mejorCosto - 1e-9) {
          mejor = candidato;
          mejorCosto = c;
          mejora = true;
        }
      }
    }
  }
  return mejor;
}

// ---------- Punto de entrada para la pantalla de logística ----------

export function sugerirOrden(paradas: ParadaPlan[], inicio: PuntoGeo | null): Sugerencia {
  const conCoordenadas = paradas.filter(
    (p): p is ParadaPlan & PuntoGeo => typeof p.lat === 'number' && typeof p.lng === 'number',
  );
  const sinCoordenadas = paradas.filter((p) => p.lat === null || p.lng === null);
  const puntos: PuntoGeo[] = conCoordenadas.map((p) => ({ lat: p.lat, lng: p.lng }));
  const kmActual = longitudRuta(inicio, puntos);

  let camino: number[];
  let metodo: MetodoPlan;
  let optimo = false;
  let nodos = 0;

  if (puntos.length < 2) {
    camino = puntos.map((_, i) => i);
    metodo = 'sin_cambios';
    optimo = true;
  } else {
    const resultado = puntos.length <= LIMITE_A_ESTRELLA ? aEstrella(puntos, inicio) : null;
    if (resultado) {
      camino = resultado.camino;
      nodos = resultado.nodos;
      metodo = 'a_estrella';
      optimo = true;
    } else {
      camino = dosOpt(voraz(puntos, inicio), puntos, inicio);
      metodo = 'voraz_2opt';
    }
  }

  const ordenados = camino.map((i) => puntos[i]);
  let kmSugerido = longitudRuta(inicio, ordenados);
  // Nunca se propone algo peor que el orden actual
  if (kmSugerido > kmActual + 1e-9) {
    camino = puntos.map((_, i) => i);
    kmSugerido = kmActual;
    metodo = 'sin_cambios';
  }
  const llegadas = estimarLlegadas(
    inicio,
    camino.map((i) => puntos[i]),
  );

  return {
    orden: [...camino.map((i) => conCoordenadas[i].id), ...sinCoordenadas.map((p) => p.id)],
    metodo,
    optimo,
    kmActual,
    kmSugerido,
    ahorroPct: kmActual > 0 ? Math.max(0, ((kmActual - kmSugerido) / kmActual) * 100) : 0,
    nodosExpandidos: nodos,
    sinCoordenadas: sinCoordenadas.length,
    conInicio: Boolean(inicio),
    etaMin: [...llegadas, ...sinCoordenadas.map(() => null)],
  };
}
