// [FE] Mapa de rutas. Cada ruta está protegida por rol (la seguridad real la aplica RLS en Supabase).
// El superadmin entra a todas las vistas; en las de escritorio trabaja con el recinto elegido en el menú.
// [FE · SISTEMA] v1.1: cada pantalla se carga bajo demanda (React.lazy). El cliente y el chófer
// ya no descargan el código de recepción, logística ni administración (recomendación del
// documento: el JavaScript superaba los 500 kB en un solo archivo). Solo el login va en el inicial.
import { lazy, Suspense, type ReactNode } from 'react';
import { Navigate, Route, Routes } from 'react-router-dom';
import { PantallaCarga, RedirigirPorRol, RutaProtegida } from '@/routes/RutaProtegida';
import { supabaseConfigurado } from '@/lib/supabase';
import type { Rol } from '@/lib/tipos';
import LoginPage from '@/features/auth/LoginPage';
const CrearCuentaPage = lazy(() => import('@/features/auth/CrearCuentaPage'));
const RecuperarPage = lazy(() => import('@/features/auth/RecuperarPage'));
const RestablecerPage = lazy(() => import('@/features/auth/RestablecerPage'));
const SeguridadPage = lazy(() => import('@/features/auth/SeguridadPage'));
const CambiarClavePage = lazy(() => import('@/features/auth/CambiarClavePage'));
const RastreoPage = lazy(() => import('@/features/cliente/RastreoPage'));
const MisEnviosPage = lazy(() => import('@/features/cliente/MisEnviosPage'));
const HistorialPage = lazy(() => import('@/features/cliente/HistorialPage'));
const PerfilPage = lazy(() => import('@/features/cliente/PerfilPage'));
const NuevaGuiaPage = lazy(() => import('@/features/recepcion/NuevaGuiaPage'));
const CobroPage = lazy(() => import('@/features/recepcion/CobroPage'));
const GuiasDelDiaPage = lazy(() => import('@/features/recepcion/GuiasDelDiaPage'));
const ViajesPage = lazy(() => import('@/features/logistica/ViajesPage'));
const ViajeDetallePage = lazy(() => import('@/features/logistica/ViajeDetallePage'));
const RecibidasPage = lazy(() => import('@/features/logistica/RecibidasPage'));
const ChoferesPage = lazy(() => import('@/features/logistica/ChoferesPage'));
const RutaPage = lazy(() => import('@/features/chofer/RutaPage'));
const UsuariosRecintoPage = lazy(() => import('@/features/admin/UsuariosRecintoPage'));
const EnviosRecintoPage = lazy(() => import('@/features/admin/EnviosRecintoPage'));
const RecintosPage = lazy(() => import('@/features/superadmin/RecintosPage'));
const UsuariosSistemaPage = lazy(() => import('@/features/superadmin/UsuariosSistemaPage'));
const AuditoriaPage = lazy(() => import('@/features/superadmin/AuditoriaPage'));
// [FE · SISTEMA] v1.1: indicadores de gestión (RPC indicadores_gestion, migración 013)
const IndicadoresPage = lazy(() => import('@/features/admin/IndicadoresPage'));

function protegida(
  roles: Rol[],
  elemento: ReactNode,
  opciones?: { omitirMfa?: boolean; omitirClaveForzada?: boolean },
) {
  return (
    <RutaProtegida roles={roles} {...opciones}>
      {elemento}
    </RutaProtegida>
  );
}

const ROLES_PERSONAL: Rol[] = ['recepcion', 'logistica', 'chofer', 'admin'];

// [FE · SISTEMA] v1.1: con `npm run dev:ensayo` se muestra siempre este distintivo, para que
// nadie confunda la base de ensayo con la del proyecto en uso.
const ES_ENSAYO = import.meta.env.MODE === 'ensayo';

function DistintivoEnsayo() {
  return (
    <div
      role="status"
      className="pointer-events-none fixed right-2 top-2 z-[9999] rounded-full bg-ink px-3 py-1 text-xs font-extrabold tracking-wide text-white shadow"
    >
      ENSAYO
    </div>
  );
}

function ConfiguracionFaltante() {
  return (
    <div className="flex min-h-dvh items-center justify-center bg-white p-6">
      <div className="max-w-md space-y-3 rounded-[16px] border border-line p-6">
        <h1 className="text-xl font-extrabold text-ink">Falta configurar Supabase</h1>
        <p className="text-sm text-ink-2">
          Crea el archivo <code>.env.local</code> dentro de la carpeta <code>aguila_envios</code> con{' '}
          <code>VITE_SUPABASE_URL</code> y <code>VITE_SUPABASE_PUBLISHABLE_KEY</code> (copia{' '}
          <code>.env.example</code>), y vuelve a ejecutar <code>npm run dev</code>.
        </p>
      </div>
    </div>
  );
}

export default function App() {
  if (!supabaseConfigurado) return <ConfiguracionFaltante />;

  return (
    <>
    {ES_ENSAYO ? <DistintivoEnsayo /> : null}
    <Suspense fallback={<PantallaCarga mensaje="Cargando la pantalla…" />}>
    <Routes>
      <Route path="/" element={<RedirigirPorRol />} />

      {/* Acceso (público) */}
      <Route path="/login" element={<LoginPage />} />
      <Route path="/crear-cuenta" element={<CrearCuentaPage />} />
      <Route path="/recuperar-contrasena" element={<RecuperarPage />} />
      <Route path="/restablecer-contrasena" element={<RestablecerPage />} />

      {/* Seguridad de la cuenta (personal y clientes) */}
      <Route
        path="/seguridad"
        element={protegida(['cliente', ...ROLES_PERSONAL], <SeguridadPage />, { omitirMfa: true })}
      />
      <Route
        path="/cambiar-clave"
        element={protegida(['cliente', ...ROLES_PERSONAL], <CambiarClavePage />, {
          omitirMfa: true,
          omitirClaveForzada: true,
        })}
      />

      {/* Cliente (móvil) */}
      <Route path="/cliente/rastreo" element={protegida(['cliente'], <RastreoPage />)} />
      <Route path="/cliente/guias" element={protegida(['cliente'], <MisEnviosPage />)} />
      <Route path="/cliente/guias/:guiaId" element={protegida(['cliente'], <HistorialPage />)} />
      <Route path="/cliente/perfil" element={protegida(['cliente'], <PerfilPage />)} />

      {/* Recepción (escritorio) */}
      <Route path="/recepcion/nueva-guia" element={protegida(['recepcion'], <NuevaGuiaPage />)} />
      <Route path="/recepcion/cobro" element={protegida(['recepcion'], <CobroPage />)} />
      <Route path="/recepcion/guias-del-dia" element={protegida(['recepcion'], <GuiasDelDiaPage />)} />

      {/* Logística (escritorio) */}
      <Route path="/logistica/viajes" element={protegida(['logistica'], <ViajesPage />)} />
      <Route path="/logistica/viajes/:viajeId" element={protegida(['logistica'], <ViajeDetallePage />)} />
      <Route path="/logistica/recibidas" element={protegida(['logistica'], <RecibidasPage />)} />
      <Route path="/logistica/choferes" element={protegida(['logistica'], <ChoferesPage />)} />

      {/* Chófer (móvil, sin barra inferior) */}
      <Route path="/chofer/ruta" element={protegida(['chofer'], <RutaPage />)} />

      {/* Admin de recinto (escritorio) */}
      <Route path="/admin/usuarios" element={protegida(['admin'], <UsuariosRecintoPage />)} />
      <Route path="/admin/envios" element={protegida(['admin'], <EnviosRecintoPage />)} />

      {/* Superadmin (escritorio) */}
      <Route path="/superadmin/recintos" element={protegida(['superadmin'], <RecintosPage />)} />
      <Route path="/superadmin/usuarios" element={protegida(['superadmin'], <UsuariosSistemaPage />)} />
      <Route path="/superadmin/auditoria" element={protegida(['superadmin'], <AuditoriaPage />)} />

      {/* [FE · SISTEMA] v1.1 · Gestión: admin y logística de su recinto (y superadmin). La RPC vuelve a validar. */}
      <Route path="/gestion/indicadores" element={protegida(['admin', 'logistica'], <IndicadoresPage />)} />

      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
    </Suspense>
    </>
  );
}
