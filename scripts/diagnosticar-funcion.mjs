#!/usr/bin/env node
// [BE · SERVIDOR (Edge Function)] Diagnóstico de la función crear-usuario (v1.1)
//
// Explica por qué la app muestra «No hubo respuesta / No se pudo conectar con la función
// crear-usuario». Hace dos llamadas inofensivas (no crea nada):
//   1) la consulta previa del navegador (OPTIONS), y
//   2) un POST sin sesión, que la función debe rechazar con «Inicia sesión para crear usuarios».
// Según lo que conteste Supabase, indica la causa y el comando para corregirla.
//
// Uso (en la carpeta del sistema):
//   npm run diagnosticar:funcion                         → proyecto de .env.local
//   npm run diagnosticar:funcion -- --ensayo             → proyecto de .env.ensayo.local
//   npm run diagnosticar:funcion -- --origen https://mi-sitio.onrender.com
//   npm run diagnosticar:funcion -- --url https://xxxx.supabase.co
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const raiz = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const valor = (nombre) => {
  const i = args.indexOf(nombre);
  return i >= 0 && args[i + 1] && !args[i + 1].startsWith('--') ? args[i + 1] : null;
};

function leerEnv(archivo) {
  const ruta = path.join(raiz, archivo);
  if (!fs.existsSync(ruta)) return null;
  const vars = {};
  for (const linea of fs.readFileSync(ruta, 'utf8').split(/\r?\n/)) {
    const m = linea.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
    if (m) vars[m[1]] = m[2].replace(/^["']|["']$/g, '');
  }
  return { archivo, vars };
}

const ensayo = args.includes('--ensayo');
const env = ensayo ? leerEnv('.env.ensayo.local') : (leerEnv('.env.local') ?? leerEnv('.env'));
const urlBase = (valor('--url') ?? env?.vars.VITE_SUPABASE_URL ?? '').replace(/\/+$/, '');
const origen = valor('--origen') ?? env?.vars.VITE_APP_URL ?? 'https://aguila-envios-v1.onrender.com';

const ok = (t) => console.log(`  ✔ ${t}`);
const mal = (t) => console.log(`  ✘ ${t}`);
const info = (t) => console.log(`    ${t}`);

if (!/^https?:\/\//.test(urlBase)) {
  console.log('No encontré la URL del proyecto.');
  info(ensayo ? 'Crea .env.ensayo.local (copia .env.ensayo.example).' : 'Revisa VITE_SUPABASE_URL en .env.local o usa --url https://xxxx.supabase.co');
  process.exit(2);
}

let ref = '';
try {
  ref = new URL(urlBase).hostname.split('.')[0];
} catch {
  ref = '';
}
const endpoint = `${urlBase}/functions/v1/crear-usuario`;
const origenesSugeridos = [...new Set([origen, 'https://aguila-envios-v1.onrender.com', 'http://localhost:5173'])].join(',');
const desplegar = `.\\scripts\\desplegar-funcion.ps1 -Proyecto ${ref} -Origenes "${origenesSugeridos}"`;

console.log('Diagnóstico de la función crear-usuario');
info(`Proyecto: ${ref}${env && !valor('--url') ? `  (leído de ${env.archivo})` : ''}`);
info(`Origen de la app: ${origen}`);
info(`Dirección: ${endpoint}`);
console.log('');

async function llamar(opciones) {
  const respuesta = await fetch(endpoint, { ...opciones, signal: AbortSignal.timeout(20000) });
  const texto = await respuesta.text();
  let cuerpo = null;
  try {
    cuerpo = JSON.parse(texto);
  } catch {
    cuerpo = null;
  }
  return { estado: respuesta.status, acao: respuesta.headers.get('access-control-allow-origin'), texto, cuerpo };
}

function solucion(titulo, pasos) {
  console.log('');
  console.log(`CAUSA: ${titulo}`);
  console.log('QUÉ HACER:');
  pasos.forEach((p, i) => console.log(`  ${i + 1}. ${p}`));
}

let previa;
let post;
try {
  previa = await llamar({
    method: 'OPTIONS',
    headers: {
      Origin: origen,
      'Access-Control-Request-Method': 'POST',
      'Access-Control-Request-Headers': 'authorization, x-client-info, apikey, content-type',
    },
  });
  post = await llamar({
    method: 'POST',
    headers: { Origin: origen, 'Content-Type': 'application/json' },
    body: '{}',
  });
} catch (e) {
  mal(`No se pudo llegar a ${new URL(urlBase).host}: ${e?.cause?.code ?? e?.message ?? e}`);
  solucion('sin conexión con el proyecto de Supabase', [
    'Revisa tu conexión a internet.',
    `Confirma que la URL del proyecto es correcta (${urlBase}) y que el proyecto no está pausado en supabase.com.`,
  ]);
  process.exit(1);
}

const mensaje = (r) => (r.cuerpo && typeof r.cuerpo.error === 'string' ? r.cuerpo.error : null);
const codigo = (r) => (r.cuerpo ? String(r.cuerpo.code ?? r.cuerpo.error_code ?? '') : '');
const textoGateway = (r) => (r.cuerpo && typeof r.cuerpo.message === 'string' ? r.cuerpo.message : r.texto.slice(0, 120));

info(`Consulta previa (OPTIONS): ${previa.estado}${previa.acao ? `, permite ${previa.acao}` : ''}`);
info(`Llamada sin sesión (POST): ${post.estado}${mensaje(post) ? ` — «${mensaje(post)}»` : textoGateway(post) ? ` — ${textoGateway(post)}` : ''}`);
console.log('');

const versionAnterior = previa.estado === 403 || (previa.acao && previa.acao !== origen);

if (post.estado === 404 || previa.estado === 404 || /NOT_FOUND/i.test(codigo(post))) {
  mal('La función crear-usuario NO está desplegada en este proyecto.');
  solucion(`falta desplegar crear-usuario en el proyecto ${ref}`, [
    'Abre PowerShell en la carpeta del sistema.',
    'supabase login   (solo la primera vez)',
    desplegar,
    'Vuelve a ejecutar: npm run diagnosticar:funcion' + (ensayo ? ' -- --ensayo' : ''),
    'Si usas un proyecto de ENSAYO, la función se despliega aparte en ese proyecto (con su -Proyecto).',
  ]);
  process.exit(1);
}

if (post.estado === 401 && mensaje(post) === 'Inicia sesión para crear usuarios.') {
  ok('La función está desplegada, arranca y tiene su clave secreta.');
  ok('«Verify JWT» está desactivado, como corresponde.');
  if (versionAnterior) {
    mal('La función desplegada es la versión anterior: con orígenes no autorizados el navegador no puede leer el motivo del rechazo.');
    solucion('versión anterior de la función', [desplegar]);
    process.exit(1);
  }
  ok(`El origen ${origen} está autorizado.`);
  console.log('');
  console.log('La función responde bien. Si la app sigue fallando:');
  info('• Abre la app exactamente desde la dirección de arriba (no por la IP de tu red ni por otra URL de Render).');
  info(`• Comprueba que la app usa este mismo proyecto (${ref}): VITE_SUPABASE_URL en Render o en tu .env.`);
  info('• Prueba de nuevo con el diagnóstico usando --origen <la dirección exacta de la barra del navegador>.');
  process.exit(0);
}

if (post.estado === 401) {
  mal('Supabase rechaza la llamada antes de que llegue a la función: «Verify JWT» está ACTIVADO.');
  solucion('la función quedó desplegada con verificación de JWT de la pasarela', [
    `Vuelve a desplegarla con el script, que la publica con --no-verify-jwt: ${desplegar}`,
    'O en supabase.com: Edge Functions > crear-usuario > Details: desactiva «Verify JWT» y guarda.',
    'La función ya valida la sesión por dentro; la verificación de la pasarela no acepta las claves nuevas sb_publishable_.',
  ]);
  process.exit(1);
}

if (post.estado === 403 && (mensaje(post) ?? '').startsWith('Origen no autorizado')) {
  mal(`El origen ${origen} no está en la lista blanca de la función.`);
  solucion('la app se abre desde una dirección no autorizada', [
    `Agrégala y vuelve a desplegar: ${desplegar}`,
    'Si abriste la app desde el celular por la IP de tu red (http://192.168…), usa la dirección de Render: el GPS del chófer también exige HTTPS.',
    ...(versionAnterior ? ['Al redesplegar se instala además la versión nueva, que muestra este motivo en la app.'] : []),
  ]);
  process.exit(1);
}

if ((mensaje(post) ?? '').includes('clave secreta') || (mensaje(post) ?? '').includes('clave pública')) {
  mal(mensaje(post));
  solucion('la función no tiene la clave secreta correcta', [
    'En supabase.com: Project Settings > API Keys > copia una clave «sb_secret_…» (nunca la publishable).',
    `supabase secrets set AE_SECRET_KEY=sb_secret_... --project-ref ${ref}`,
  ]);
  process.exit(1);
}

if (post.estado >= 500 || /BOOT|WORKER/i.test(codigo(post) + textoGateway(post))) {
  mal(`La función no arranca o falla (${post.estado}).`);
  solucion('error interno de la función', [
    'En supabase.com: Edge Functions > crear-usuario > Logs: revisa el último error.',
    `Vuelve a desplegarla: ${desplegar}`,
  ]);
  process.exit(1);
}

mal(`Respuesta inesperada (${post.estado}).`);
solucion('no identificada', [
  'En supabase.com: Edge Functions > crear-usuario > Logs.',
  `Vuelve a desplegarla: ${desplegar}`,
]);
process.exit(1);
