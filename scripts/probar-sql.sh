#!/usr/bin/env bash
# [BE · BASE DE DATOS] Pruebas locales de la base con PostgreSQL 16 (NO toca Supabase).
#
# A) Proyecto en uso: simula el esquema actual, aplica supabase/APLICAR_TODO.sql DOS veces
#    (debe ser idempotente) y ejecuta las pruebas de la migración 013.
# B) Proyecto nuevo (ensayo): simula un Supabase recién creado, instala
#    supabase/instalacion_nueva/01_INSTALACION_COMPLETA.sql, comprueba que la protección
#    impide una 2.ª instalación y ejecuta las pruebas de 013 y del esquema base.
# Cada comprobación imprime "OK ..." o aborta con "FALLO ...".
#
# Uso: PGHOST=/tmp PGPORT=5432 PGUSER=postgres ./scripts/probar-sql.sh
set -euo pipefail
cd "$(dirname "$0")/.."
P="psql -v ON_ERROR_STOP=1 -q -X"
limpiar() { sed 's/^psql:[^ ]* NOTICE:  //'; }

node scripts/generar-sql-todo.mjs >/dev/null

echo "== A) Proyecto en uso (APLICAR_TODO.sql)"
$P -d postgres -c "drop database if exists ae_prueba" -c "create database ae_prueba" 2>/dev/null
$P -d ae_prueba -f supabase/pruebas/00_simulacion_supabase.sql 2>/dev/null
$P -d ae_prueba -f supabase/APLICAR_TODO.sql >/dev/null 2>&1 && echo "APLICAR_TODO: 1.ª ejecución OK"
$P -d ae_prueba -f supabase/APLICAR_TODO.sql >/dev/null 2>&1 && echo "APLICAR_TODO: 2.ª ejecución OK (idempotente)"
$P -d ae_prueba -f supabase/pruebas/10_pruebas_013.sql 2>&1 | grep -E "OK|FALLO|ERROR|TODAS" | limpiar

echo "== B) Proyecto nuevo (instalacion_nueva/01_INSTALACION_COMPLETA.sql)"
$P -d postgres -c "drop database if exists ae_nueva" -c "create database ae_nueva" 2>/dev/null
$P -d ae_nueva -f supabase/pruebas/00_supabase_minimo.sql 2>/dev/null
$P -d ae_nueva -f supabase/instalacion_nueva/01_INSTALACION_COMPLETA.sql >/dev/null 2>&1 && echo "Instalación en base vacía OK"
if $P -d ae_nueva -f supabase/instalacion_nueva/01_INSTALACION_COMPLETA.sql >/dev/null 2>&1; then
  echo "FALLO: la instalación se aplicó dos veces"; exit 1
else
  echo "OK la protección impide instalar sobre una base con tablas"
fi
$P -d ae_nueva -f supabase/pruebas/10_pruebas_013.sql 2>&1 | grep -E "OK|FALLO|ERROR|TODAS" | limpiar
$P -d ae_nueva -f supabase/pruebas/30_pruebas_base.sql 2>&1 | grep -E "OK|FALLO|ERROR|TERMINARON" | limpiar
