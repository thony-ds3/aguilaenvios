// [FE · SISTEMA] Pruebas del agente «Sugerir orden»: optimalidad de A* contra fuerza bruta,
// calidad de voraz + 2-opt, ETA y manejo de guías sin coordenadas.
import { describe, expect, it } from 'vitest';
import {
  LIMITE_A_ESTRELLA,
  aEstrella,
  dosOpt,
  estimarLlegadas,
  haversineKm,
  longitudRuta,
  sugerirOrden,
  voraz,
  type PuntoGeo,
} from '@/lib/planificador';

// Generador pseudoaleatorio con semilla (mulberry32) para que las pruebas sean repetibles
function azar(semilla: number) {
  let t = semilla >>> 0;
  return () => {
    t = (t + 0x6d2b79f5) >>> 0;
    let r = Math.imul(t ^ (t >>> 15), 1 | t);
    r ^= r + Math.imul(r ^ (r >>> 7), 61 | r);
    return ((r ^ (r >>> 14)) >>> 0) / 4294967296;
  };
}

// Paradas al azar en el centro de La Paz (misma zona que el prototipo del documento)
function paradasAlAzar(n: number, rnd: () => number): PuntoGeo[] {
  return Array.from({ length: n }, () => ({ lat: -16.53 + rnd() * 0.05, lng: -68.16 + rnd() * 0.05 }));
}

const RECINTO: PuntoGeo = { lat: -16.4955, lng: -68.1336 };

function permutaciones(n: number): number[][] {
  if (n === 0) return [[]];
  const resultado: number[][] = [];
  for (const resto of permutaciones(n - 1)) {
    for (let i = 0; i <= resto.length; i += 1) resultado.push([...resto.slice(0, i), n - 1, ...resto.slice(i)]);
  }
  return resultado;
}

function optimoFuerzaBruta(puntos: PuntoGeo[], inicio: PuntoGeo | null): number {
  let mejor = Infinity;
  for (const p of permutaciones(puntos.length)) {
    mejor = Math.min(mejor, longitudRuta(inicio, p.map((i) => puntos[i])));
  }
  return mejor;
}

describe('haversine', () => {
  it('es cero en el mismo punto y simétrica', () => {
    expect(haversineKm(RECINTO, RECINTO)).toBe(0);
    const b = { lat: -16.51, lng: -68.12 };
    expect(haversineKm(RECINTO, b)).toBeCloseTo(haversineKm(b, RECINTO), 10);
  });

  it('un grado de latitud mide unos 111,2 km', () => {
    expect(haversineKm({ lat: 0, lng: 0 }, { lat: 1, lng: 0 })).toBeCloseTo(111.2, 1);
  });
});

describe('A* con heurística MST', () => {
  it('halla el óptimo en 40 viajes de 6 y 7 paradas (con y sin recinto)', () => {
    const rnd = azar(2026);
    for (let caso = 0; caso < 40; caso += 1) {
      const n = caso % 2 === 0 ? 6 : 7;
      const puntos = paradasAlAzar(n, rnd);
      const inicio = caso % 4 < 2 ? RECINTO : null;
      const r = aEstrella(puntos, inicio);
      expect(r).not.toBeNull();
      expect(r!.costo).toBeCloseTo(optimoFuerzaBruta(puntos, inicio), 9);
      expect(new Set(r!.camino).size).toBe(n);
    }
  });

  it(`resuelve ${LIMITE_A_ESTRELLA} paradas dentro del límite de nodos`, () => {
    const rnd = azar(12);
    const r = aEstrella(paradasAlAzar(LIMITE_A_ESTRELLA, rnd), RECINTO);
    expect(r).not.toBeNull();
    expect(r!.camino).toHaveLength(LIMITE_A_ESTRELLA);
  });

  it('devuelve null si supera el límite de nodos (para usar voraz + 2-opt)', () => {
    const rnd = azar(7);
    expect(aEstrella(paradasAlAzar(10, rnd), RECINTO, 3)).toBeNull();
  });
});

describe('voraz + 2-opt', () => {
  it('2-opt nunca empeora la voraz y nunca baja del óptimo', () => {
    const rnd = azar(99);
    for (let caso = 0; caso < 20; caso += 1) {
      const puntos = paradasAlAzar(7, rnd);
      const v = voraz(puntos, RECINTO);
      const o = dosOpt(v, puntos, RECINTO);
      const kmV = longitudRuta(RECINTO, v.map((i) => puntos[i]));
      const kmO = longitudRuta(RECINTO, o.map((i) => puntos[i]));
      expect(kmO).toBeLessThanOrEqual(kmV + 1e-9);
      expect(kmO).toBeGreaterThanOrEqual(optimoFuerzaBruta(puntos, RECINTO) - 1e-9);
    }
  });
});

describe('sugerirOrden', () => {
  it('usa A* hasta 12 paradas y voraz + 2-opt por encima', () => {
    const rnd = azar(5);
    const aParadas = (n: number) =>
      paradasAlAzar(n, rnd).map((p, i) => ({ id: `g${i}`, lat: p.lat, lng: p.lng }));
    expect(sugerirOrden(aParadas(8), RECINTO).metodo).toMatch(/a_estrella|sin_cambios/);
    expect(sugerirOrden(aParadas(15), RECINTO).metodo).toMatch(/voraz_2opt|sin_cambios/);
  });

  it('nunca propone un orden más largo que el actual y conserva todas las guías', () => {
    const rnd = azar(31);
    for (let caso = 0; caso < 15; caso += 1) {
      const paradas = paradasAlAzar(9, rnd).map((p, i) => ({ id: `g${i}`, lat: p.lat, lng: p.lng }));
      const s = sugerirOrden(paradas, caso % 2 ? RECINTO : null);
      expect(s.kmSugerido).toBeLessThanOrEqual(s.kmActual + 1e-9);
      expect([...s.orden].sort()).toEqual(paradas.map((p) => p.id).sort());
    }
  });

  it('deja al final las guías sin punto en el mapa, en su orden actual', () => {
    const s = sugerirOrden(
      [
        { id: 'sin1', lat: null, lng: null },
        { id: 'a', lat: -16.5, lng: -68.13 },
        { id: 'sin2', lat: null, lng: null },
        { id: 'b', lat: -16.51, lng: -68.12 },
      ],
      RECINTO,
    );
    expect(s.orden.slice(-2)).toEqual(['sin1', 'sin2']);
    expect(s.sinCoordenadas).toBe(2);
    expect(s.etaMin.slice(-2)).toEqual([null, null]);
  });

  it('ordena una ruta en zigzag y reduce la distancia', () => {
    // Paradas sobre una línea, registradas en zigzag: el orden óptimo es recorrerlas en fila
    const linea = [0, 4, 1, 3, 2].map((k) => ({ id: `p${k}`, lat: -16.5 - k * 0.005, lng: -68.13 }));
    const s = sugerirOrden(linea, { lat: -16.5, lng: -68.13 });
    expect(s.orden).toEqual(['p0', 'p1', 'p2', 'p3', 'p4']);
    expect(s.optimo).toBe(true);
    expect(s.ahorroPct).toBeGreaterThan(50);
  });
});

describe('estimarLlegadas', () => {
  it('suma tramo ÷ 20 km/h más 5 min por cada parada previa', () => {
    // 2 paradas a ~1,3 km viales cada una (1 km en línea recta × 1,3)
    const unKm = 1 / 111.195;
    const puntos = [
      { lat: -16.5 - unKm, lng: -68.13 },
      { lat: -16.5 - 2 * unKm, lng: -68.13 },
    ];
    const eta = estimarLlegadas({ lat: -16.5, lng: -68.13 }, puntos);
    expect(eta[0]).toBe(Math.round((1.3 / 20) * 60)); // 4 min
    expect(eta[1]).toBe(Math.round((2.6 / 20) * 60 + 5)); // 13 min
  });
});
