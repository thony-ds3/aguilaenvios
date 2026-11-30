// [BE · SERVIDOR (Edge Function)] v1.1 · Reglas de CORS de crear-usuario (revisión estática).
// La prueba de comportamiento se hizo ejecutando la función con Deno (ver CAMBIOS_v1.1.md).
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const fuente = readFileSync('supabase/functions/crear-usuario/index.ts', 'utf8');
const cuerpoServe = fuente.slice(fuente.indexOf('Deno.serve('));

describe('crear-usuario · CORS', () => {
  it('contesta la consulta previa antes de rechazar el origen, para que el navegador lea el motivo', () => {
    const opciones = cuerpoServe.indexOf("req.method === 'OPTIONS'");
    const rechazo = cuerpoServe.indexOf('Origen no autorizado');
    expect(opciones).toBeGreaterThan(0);
    expect(rechazo).toBeGreaterThan(opciones);
  });

  it('refleja el origen en las cabeceras CORS', () => {
    expect(fuente).toMatch(/const permitido = origen \?\? origenesPermitidos\(\)\[0\]/);
  });

  it('rechaza el origen no autorizado antes de leer la sesión o el cuerpo', () => {
    const rechazo = cuerpoServe.indexOf('Origen no autorizado');
    expect(rechazo).toBeLessThan(cuerpoServe.indexOf("req.headers.get('Authorization')"));
    expect(rechazo).toBeLessThan(cuerpoServe.indexOf('await req.json()'));
  });

  it('sigue validando la sesión dentro de la función (verify_jwt desactivado en la pasarela)', () => {
    expect(fuente).toContain('admin.auth.getUser(token)');
    expect(readFileSync('supabase/config.toml', 'utf8')).toMatch(/verify_jwt = false/);
  });
});
