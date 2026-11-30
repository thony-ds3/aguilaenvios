// [FE] Configuración de Vite: React, Tailwind 4 y PWA instalable en Android (vite-plugin-pwa)
// [FE · SISTEMA] v1.1: `npm run dev:ensayo` (modo «ensayo») exige .env.ensayo.local. Sin ese
// archivo, Vite usaría .env.local (el proyecto en uso) y las pruebas tocarían datos reales.
import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';
import { VitePWA } from 'vite-plugin-pwa';

export default defineConfig(({ mode }) => {
  if (mode === 'ensayo' && !existsSync(fileURLToPath(new URL('./.env.ensayo.local', import.meta.url)))) {
    throw new Error(
      'Modo ensayo: falta .env.ensayo.local con la URL y la clave del proyecto de ENSAYO ' +
        '(copia .env.ensayo.example). No se arranca para no conectarse al proyecto en uso.',
    );
  }
  return {
  plugins: [
    react(),
    tailwindcss(),
    VitePWA({
      registerType: 'autoUpdate',
      includeAssets: ['icon.svg'],
      manifest: {
        name: 'Águila Envíos',
        short_name: 'Águila Envíos',
        description: 'Guías de envío con rastreo en tiempo real',
        lang: 'es',
        theme_color: '#C84E00',
        background_color: '#FFFFFF',
        display: 'standalone',
        orientation: 'portrait',
        start_url: '/',
        icons: [{ src: '/icon.svg', sizes: 'any', type: 'image/svg+xml', purpose: 'any' }],
      },
      workbox: { navigateFallback: '/index.html' },
      devOptions: { enabled: false },
    }),
  ],
  resolve: {
    alias: { '@': fileURLToPath(new URL('./src', import.meta.url)) },
  },
  server: { host: true, port: 5173 },
  };
});
