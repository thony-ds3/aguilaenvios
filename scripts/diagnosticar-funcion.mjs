// [BE] Diagnóstico de Edge Function crear-usuario
// Uso: npm run diagnosticar:funcion
import fs from 'node:fs';

const PROJECT_REF = 'ifbexbcoujmdfgvryzfm';
const FUNCTION_NAME = 'crear-usuario';
const URL = `https://${PROJECT_REF}.functions.supabase.co/${FUNCTION_NAME}`;

console.log(`\n🔍 Diagnosticando Edge Function: ${FUNCTION_NAME}`);
console.log(`   Proyecto: ${PROJECT_REF}`);
console.log(`   URL: ${URL}\n`);

// 1) Verificar que el archivo local existe
const localPath = `supabase/functions/${FUNCTION_NAME}/index.ts`;
try {
  fs.accessSync(localPath);
  console.log('✅ Archivo local existe:', localPath);
} catch {
  console.log('❌ Archivo local NO existe:', localPath);
  console.log('   Crea el archivo: supabase/functions/crear-usuario/index.ts');
}

// 2) Probar conexión a la función (OPTIONS - preflight CORS)
try {
  const res = await fetch(URL, {
    method: 'OPTIONS',
    headers: {
      Origin: 'http://localhost:5173',
      'Access-Control-Request-Method': 'POST',
      'Access-Control-Request-Headers': 'authorization, content-type',
    },
  });

  const corsOrigin = res.headers.get('access-control-allow-origin');
  const corsMethods = res.headers.get('access-control-allow-methods');
  const corsHeaders = res.headers.get('access-control-allow-headers');

  console.log(`\n📡 Respuesta OPTIONS: ${res.status}`);
  console.log(`   Access-Control-Allow-Origin: ${corsOrigin ?? 'NO CONFIGURADO'}`);
  console.log(`   Access-Control-Allow-Methods: ${corsMethods ?? 'NO CONFIGURADO'}`);
  console.log(`   Access-Control-Allow-Headers: ${corsHeaders ?? 'NO CONFIGURADO'}`);

  if (res.status === 200 || res.status === 204) {
    console.log('✅ La función responde a peticiones OPTIONS (está desplegada)');
  } else if (res.status === 401 || res.status === 403) {
    console.log('⚠️  La función responde pero requiere autenticación/CORS');
  } else {
    console.log(`⚠️  Estado inesperado: ${res.status}`);
  }
} catch (err) {
  console.log(`\n❌ No se pudo conectar a la función: ${err.message}`);
  console.log('   Posibles causas:');
  console.log('   - La función no está desplegada en este proyecto');
  console.log('   - El project-ref es incorrecto');
  console.log('   - No hay conexión a internet');
}

// 3) Probar POST sin token (debe dar 401 o 403, no error de red)
try {
  const res = await fetch(URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Origin: 'http://localhost:5173',
    },
    body: JSON.stringify({
      nombres: 'Test',
      apellidos: 'Test',
      telefono: '71234567',
      correo: 'test@test.com',
      clave: 'Test1234',
      rol: 'cliente',
    }),
  });

  const texto = await res.text();
  console.log(`\n📡 Respuesta POST (sin token): ${res.status}`);
  console.log(`   Cuerpo: ${texto.substring(0, 200)}`);

  if (res.status === 401) {
    console.log('✅ La función recibe peticiones y requiere autenticación (esperado)');
  } else if (res.status === 403) {
    console.log('✅ La función recibe peticiones y rechaza origen/token (esperado)');
  } else if (res.status === 500) {
    console.log('⚠️  Error interno de la función (revisa logs en Supabase)');
  }
} catch (err) {
  console.log(`\n❌ Error al hacer POST: ${err.message}`);
}

// 4) Instrucciones finales
console.log(`
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📋 INSTRUCCIONES SI LA FUNCIÓN NO RESPONDE:

1) Verifica que esté desplegada en el proyecto correcto:
   https://supabase.com/dashboard/project/${PROJECT_REF}/functions/${FUNCTION_NAME}

2) Si no aparece, despliega con la CLI:
   npx supabase functions deploy ${FUNCTION_NAME} --project-ref ${PROJECT_REF} --no-verify-jwt

3) Configura los secretos (obligatorio):
   npx supabase secrets set AE_SECRET_KEY="sb_secret_TU_CLAVE" --project-ref ${PROJECT_REF}
   npx supabase secrets set AE_ALLOWED_ORIGINS="https://TU-DOMINIO.com,http://localhost:5173" --project-ref ${PROJECT_REF}

4) Si usas Verify JWT, desactívalo:
   npx supabase functions deploy ${FUNCTION_NAME} --project-ref ${PROJECT_REF} --no-verify-jwt

5) Revisa los logs en:
   https://supabase.com/dashboard/project/${PROJECT_REF}/functions/${FUNCTION_NAME}/logs
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
`);
