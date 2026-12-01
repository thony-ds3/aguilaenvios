import { describe, expect, it } from 'vitest';
import { traducirError } from '@/lib/errores';

describe('traducirError', () => {
  it('explica un NOT NULL sin default (el 400 al crear la segunda guía)', () => {
    const mensaje = traducirError({
      code: '23502',
      message: 'null value in column "numero" of relation "guias" violates not-null constraint',
    });
    expect(mensaje).toContain('migración 012');
    expect(mensaje).toContain('número');
  });

  it('explica el upsert de ubicaciones sin índice único', () => {
    expect(traducirError({ code: '42P10', message: 'there is no unique constraint' })).toContain(
      'migración 012',
    );
  });

  it('explica una columna que PostgREST no encuentra', () => {
    expect(
      traducirError({
        code: 'PGRST204',
        message: "Could not find the 'codigo_rastreo' column of 'guias' in the schema cache",
      }),
    ).toContain('migraciones pendientes');
  });

  it('reconoce el texto en inglés aunque no venga el código', () => {
    expect(traducirError(new Error('invalid input syntax for type uuid: ""'))).toContain(
      'formato inválido',
    );
  });

  it('distingue el enum rol_usuario de un UUID vacío (ambos son 22P02)', () => {
    expect(
      traducirError({
        code: '22P02',
        message: 'invalid input value for enum rol_usuario: ""',
      }),
    ).toContain('migración 015');

    expect(
      traducirError({
        code: '22P02',
        message: 'invalid input syntax for type uuid: ""',
      }),
    ).toContain('UUID');
  });

  it('deja pasar las excepciones escritas en español', () => {
    expect(traducirError(new Error('Tu envío todavía no está en ruta'))).toBe(
      'Tu envío todavía no está en ruta',
    );
  });

  it('usa el mensaje genérico para errores desconocidos', () => {
    expect(traducirError(new Error('something completely unknown'))).toBe(
      'Ocurrió un problema inesperado. Inténtalo de nuevo.',
    );
  });
});
