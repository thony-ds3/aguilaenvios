import { describe, expect, it } from 'vitest';
import { campoNombre, filtrarNombre } from '@/lib/validacion';

describe('nombres', () => {
  it('acepta nombres reales con vocales repetidas', () => {
    for (const nombre of ['Isaac', 'Aaron', 'Roosevelt', 'Cooper']) {
      expect(filtrarNombre('', nombre)).toBe(nombre);
      expect(campoNombre('El nombre').safeParse(nombre).success).toBe(true);
    }
  });

  it('sigue bloqueando números y signos al escribir', () => {
    expect(filtrarNombre('', 'Ana 123')).toBe('Ana ');
    expect(filtrarNombre('', 'Ana@Luz')).toBe('AnaLuz');
  });

  it('sigue bloqueando nombres con números al enviar', () => {
    const resultado = campoNombre('El nombre').safeParse('Ana123');
    expect(resultado.success).toBe(false);
    if (!resultado.success) {
      expect(resultado.error.issues[0].message).toContain('solo puede tener letras');
    }
  });

  it('limita el nombre a 60 caracteres', () => {
    const largo = 'A'.repeat(61);
    expect(filtrarNombre('', largo)).toBe('');
  });
});
