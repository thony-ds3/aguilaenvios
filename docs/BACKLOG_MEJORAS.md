# Águila Envíos · Lista de necesidades y mejoras futuras

**Estado:** planificación (fase de desarrollo, antes de producción). Este documento no implementa cambios.
**Base analizada:** versión 1.1 + migración 015 (seguimiento en vivo, viajes, guías, PWA).
**Fecha:** 22/12/2026.

## Cómo leer la lista

**Prioridad**

- **P0** — bloqueante para producción (riesgo operativo, legal o de seguridad).
- **P1** — siguiente iteración; alto impacto en la operación o en la experiencia.
- **P2** — mejora deseable, se puede posponer.
- **P3** — idea a largo plazo.

**Esfuerzo estimado** (un desarrollador, incluye pruebas)

- **S** ≤ 1 día · **M** 1–3 días · **L** 3–7 días · **XL** > 1 semana.

### Resumen de las tres necesidades solicitadas

| ID | Necesidad | Prioridad | Esfuerzo |
|----|-----------|-----------|----------|
| NV-01 | Notificaciones push por viaje (Recepción → clientes) | P0 | L |
| NV-02 | Confirmar entrega solo en el punto y con foto del cliente | P0 | L |
| NV-03 | Seguimiento en vivo 2.0 con ruta que conecte y optimice el recorrido | P1 | L |

---

## 1. Necesidades solicitadas

### NV-01 · Notificaciones push por viaje: Recepción → clientes

**Objetivo:** que Recepción pueda avisar a los clientes de un viaje (salida, chófer cerca, demora, mensaje libre) desde la app, agrupado por el viaje tal como lo planifica Logística, y que el cliente reciba el aviso aunque no tenga la app abierta.

**Historia de usuario**
Como recepcionista quiero elegir un viaje del día, ver los clientes que tienen guías en él y enviarles un aviso (plantilla o texto libre) para que sepan cuándo salió su pedido o que el chófer está cerca, sin llamarlos uno por uno.

**Alcance funcional**

1. Pantalla de Recepción **“Avisos por viaje”**: lista de viajes del recinto agrupados por fecha (programados / en ruta) con el conteo de clientes alcanzables.
2. Al abrir un viaje: guías del viaje con destinatario, cliente vinculado y estado. Botón “Enviar aviso” habilitado solo si el cliente tiene cuenta.
3. Selección: **todos** los clientes del viaje o **solo algunos**.
4. Mensaje: plantillas rápidas (“Tu pedido salió del recinto”, “El chófer está cerca de tu dirección”, “Tu pedido se retrasó”) + texto libre. Límites: título ≤ 80 caracteres, cuerpo ≤ 500.
5. Envío: guarda la notificación en la base, la muestra en la campana del cliente **en tiempo real** (in-app) y dispara push a los dispositivos suscritos.
6. Cliente: campana con contador de no leídas en `LayoutMovil`, pantalla `/cliente/notificaciones`, estado leído / no leído. Al tocar la push se abre la guía o el rastreo correspondiente.
7. Recepción ve el resultado: **entregadas / fallidas / sin suscripción** y puede reintentar.
8. Historial de avisos por viaje.

**Reglas de negocio**

- Solo `recepcion`, `admin` (de su recinto) y `superadmin`.
- El viaje debe pertenecer al recinto del usuario y estar `programado` o `en_ruta`. Los viajes `finalizado` / `cancelado` no reciben avisos.
- Solo reciben clientes con `cliente_id` no nulo en una guía del viaje. Las guías sin cuenta se muestran deshabilitadas (“cliente sin cuenta”).
- Límite anti-spam: máximo 5 envíos por viaje por hora (configurable).
- Si un endpoint push responde 404/410, se borra la suscripción.
- Todo envío queda en `auditoria` (quién, viaje, mensaje, cuántos destinatarios).

**Criterios de aceptación**

- [ ] Recepción ve los viajes de su recinto y los clientes de cada uno.
- [ ] Puede enviar a todos o a una selección y ve el conteo antes de confirmar.
- [ ] El cliente ve la notificación en la app aunque rechace las push.
- [ ] Con la PWA instalada y permiso aceptado, la push llega con la app cerrada (Android/Chrome y iOS ≥ 16.4 instalada).
- [ ] Tocar la push abre la pantalla de la guía correspondiente.
- [ ] Un cliente no puede leer notificaciones ajenas ni un recinto enviar avisos de otro.
- [ ] Reintentar un envío fallido funciona; un endpoint muerto se limpia solo.
- [ ] Todo envío queda auditado.

**Diseño técnico propuesto**

- Migración `016_notificaciones_push.sql`:
  - `notificaciones`: id, viaje_id, recinto_id, creado_por, tipo, titulo, cuerpo, url, creado_en.
  - `notificaciones_destinatarios`: id, notificacion_id, guia_id, cliente_id, leida_en, push_estado (`pendiente | enviada | fallida | sin_suscripcion`), push_error, enviada_en. Único `(notificacion_id, cliente_id)`.
  - `push_suscripciones`: id, usuario_id, endpoint (único), p256dh, auth, user_agent, creado_en, ultima_vez.
  - RPC `enviar_notificacion_viaje(p_viaje, p_titulo, p_cuerpo, p_guias uuid[] default null, p_url text default null)` — `SECURITY DEFINER`, valida rol, recinto, estado del viaje, límite y crea los destinatarios.
  - RPC `marcar_notificacion_leida(p_id)`.
  - RLS: cada usuario administra sus suscripciones; el cliente ve solo sus destinatarios; recepción/admin ven los de su recinto.
  - Publicar `notificaciones_destinatarios` en Realtime.
- Edge Function `enviar-push` (Deno, `npm:web-push`), con el mismo patrón que `crear-usuario`: `verify_jwt = false` y validación manual del JWT + rol/recinto; lee destinatarios pendientes, envía con VAPID y actualiza estados en lote.
- Secretos: `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT=mailto:...`. En el frontend solo va la clave pública: `VITE_VAPID_PUBLIC_KEY`.
- Service worker propio (cambiar `vite-plugin-pwa` a estrategia `injectManifest`): eventos `push`, `notificationclick`, `pushsubscriptionchange`.
- Frontend: `usePush()` (registro + suscripción), `useNotificaciones()` (Realtime), `CampanaNotificaciones`, pantalla de Recepción y `/cliente/notificaciones`.
- PWA: agregar iconos PNG 192/512/maskable (hoy solo existe `public/icon.svg`), necesario para que la instalación sea válida en Android/iOS y para push en iOS.

**Dependencias y riesgos**

- En iOS la push web solo funciona si el usuario **instala la PWA** (16.4+). Para clientes que no instalan hace falta un canal alternativo (WhatsApp/SMS, ver FU-29).
- El permiso de notificaciones debe pedirse tras una acción del usuario, no al abrir la app.
- Sin cola de trabajos: el envío es síncrono por lotes; aceptable para ≤ 50 clientes por viaje, pero conviene reintento si falla la red.

**Esfuerzo / prioridad:** L (3–5 días) · **P0/P1**.

---

### NV-02 · Confirmar entrega solo en el punto de entrega y con foto del cliente

**Objetivo:** evitar entregas “en falso” o confirmadas desde otro lugar: el chófer designado solo puede marcar una guía como entregada si (a) su GPS está dentro de un radio del punto de entrega y (b) adjuntó una foto del cliente con su paquete en la mano.

**Historia de usuario**
Como chófer quiero que la app me deje confirmar la entrega solo cuando ya estoy en el domicilio y tomé la foto de quien recibe con su paquete, para que no se registren entregas que no ocurrieron. Como administrador quiero que esa regla se cumpla aunque alguien llame a la función directamente.

**Alcance funcional**

1. En `RutaPage`, cada parada muestra un indicador de distancia en vivo: “Estás a 45 m ✓” o “Estás a 320 m — acércate”.
2. El botón **“Confirmar entrega”** se habilita solo si:
   - el chófer comparte una ubicación **fresca** (≤ 90 s),
   - está dentro del radio permitido (por defecto **100 m**, configurable por recinto), y
   - la guía tiene punto en el mapa. Si la guía **no tiene coordenadas**, se permite continuar solo con foto y se registra `sin_coordenadas`.
3. Al confirmar se abre un flujo de dos pasos:
   1. **Foto**: cámara trasera (`input accept="image/*" capture="environment"`), vista previa, repetir. Compresión a JPEG ≤ 1280 px y ≤ 500 KB.
   2. **Confirmar**: sube la foto a Storage, y luego llama a la RPC de confirmación.
4. La base de datos **también** valida el radio y la foto (no se confía en el navegador). Llamar a `confirmar_entrega` desde fuera del radio o sin evidencia debe fallar.
5. La evidencia queda asociada a la guía y visible para: el chófer que la tomó, Logística/Admin del recinto y el cliente dueño de la guía (en su historial).
6. Excepción supervisada: `admin` / `logistica` del recinto pueden validar una entrega manualmente con motivo (GPS caído, zona sin señal), y queda auditado quién y por qué.

**Reglas de negocio**

- Radio por defecto 100 m; se guarda `distancia_m` y `precision_m` en la evidencia/confirmación.
- La ubicación del chófer debe haber sido actualizada en los últimos 90 s; si está vieja o ausente: “Activa tu ubicación para confirmar la entrega”.
- Si la guía no tiene `lat/lng`: solo se exige la foto; se marca `validada_sin_coordenadas = true`.
- No se puede confirmar dos veces la misma guía (idempotencia / bloqueo de fila).
- Una evidencia no puede reutilizarse para otra guía.
- Solo `chofer` asignado al viaje puede confirmar; la excepción manual es solo para supervisores del recinto.

**Criterios de aceptación**

- [ ] A 200 m del destino, el botón está deshabilitado y/o la RPC rechaza con “Debes estar a menos de 100 m del punto de entrega (estás a 200 m)”.
- [ ] Sin foto, la RPC rechaza con “Necesitas una foto del cliente con su paquete”.
- [ ] Dentro del radio y con foto, la guía pasa a `entregada`, se guarda la evidencia y se cierra el viaje si era la última.
- [ ] Invocar la RPC directamente sin GPS o desde otra ubicación falla igual (validación en servidor).
- [ ] La foto queda en un bucket privado y se ve con URL firmada temporal (no pública).
- [ ] Una guía sin coordenadas se puede entregar con foto y queda marcada como `sin_coordenadas`.
- [ ] El historial del cliente y Logística muestran la foto de la entrega.
- [ ] Un reintento de red no duplica la entrega ni la evidencia.

**Diseño técnico propuesto**

- Migración `017_evidencias_entrega.sql`:
  - `entrega_evidencias`: id, guia_id, chofer_id, viaje_id, ruta (path en Storage), tipo (`cliente_con_paquete`), lat, lng, precision_m, distancia_m, tomada_en, usada_en, creada_en.
  - `alter table guias add column evidencia_id uuid references entrega_evidencias(id);`
  - `alter table ubicaciones add column precision_m real;` (opcional, recomendado).
  - `alter table recintos add column radio_entrega_m integer not null default 100;`
  - Función SQL `distancia_m(lat1, lng1, lat2, lng2)` (haversine) para la validación.
  - Nueva versión de `confirmar_entrega(p_guia uuid, p_evidencia uuid)` que valide todo lo anterior y sea `SECURITY DEFINER`.
  - RPC `confirmar_entrega_supervisor(p_guia uuid, p_motivo text)` (rol admin/logistica/superadmin del recinto), deja rastro en `auditoria`.
  - Bucket privado `entrega-evidencias`; políticas de Storage: subida solo por el chófer del viaje y estado `en_ruta`; lectura por chófer dueño, Logística/Admin/Superadmin del recinto y el cliente dueño de la guía.
- Frontend:
  - `src/lib/geo.ts` con `distanciaMetros()` para el indicador en vivo.
  - `useConfirmarEntrega()` pasa a aceptar `{ guiaId, evidenciaId }`.
  - `useSubirEvidencia()`: comprimir con canvas, subir a Storage, crear fila en `entrega_evidencias`.
  - Modal/paso de foto en `RutaPage`; mensajes de error claros.
  - `HistorialPage` (cliente) y `ViajeDetallePage` (logística) muestran la miniatura con URL firmada.
- Tamaño máximo 5 MB; tipos permitidos `image/jpeg`, `image/png`, `image/webp`.

**Dependencias y riesgos**

- Requiere que el chófer mantenga el GPS activo; en interiores la precisión puede ser mala. Mitigación: radio configurable + excepción supervisada auditada.
- **Privacidad:** la foto de una persona requiere consentimiento. Agregar aviso en la app y política de privacidad (FU-32), retención definida (p. ej. 90 días) y acceso restringido.
- La app actual no usa Storage: hay que crear el bucket y sus políticas.

**Esfuerzo / prioridad:** L (4–6 días) · **P0**.

---

### NV-03 · Seguimiento en vivo 2.0: ruta que conecta y optimiza el recorrido

**Objetivo:** que el seguimiento del cliente sea visualmente atractivo y útil: una línea de ruta real que siga las calles desde el chófer hasta su punto de entrega, con ETA y distancia confiables, marcador animado y estados claros (“En camino”, “Cerca”, “Llegando”).

**Situación actual (base del cambio)**

- `MapaRastreo.tsx` muestra el marcador del chófer y el punto de entrega, pero **sin línea de ruta**.
- `eta_mi_guia` (migración 013) estima distancia como haversine × 1,3 y usa la velocidad reciente del chófer; no hay ruta real.
- `planificador.ts` ya sugiere un orden óptimo de paradas (A* / voraz + 2-opt) en la pantalla de Logística, pero con distancias en línea recta.
- Privacidad ya cuidada: `eta_mi_guia` nunca devuelve coordenadas de las paradas de otros clientes.

**Alcance funcional**

1. **Vista del cliente (`/cliente/rastreo`)**
   - Polilínea por calles desde la posición del chófer hasta el punto de entrega del cliente, con estilo de marca.
   - Marcador del chófer animado entre actualizaciones y orientado según su rumbo; marcador de destino con pulso.
   - Tarjeta de estado: ETA (“Llega ~10:35, en 12 min”), distancia (“a 1,2 km”), barra de progreso y texto de estado.
   - Autoencuadre chófer + destino; opción “Centrar en el chófer”.
   - “Última actualización: hace N s” y aviso si el GPS está viejo.
2. **Vista del chófer (`/chofer/ruta`) y Logística (`/logistica/viajes/:id`)**
   - Ruta completa con todas las paradas en el orden planificado.
   - Reoptimización opcional de las paradas restantes desde la posición actual (solo si Logística lo habilita; por defecto se respeta el orden planificado).
3. **Optimización**
   - Reemplazar la distancia en línea recta del planificador por una matriz de distancias reales (proveedor de ruteo) y mantener A*/2-opt como respaldo si el proveedor falla.
   - Respetar orden, ventanas horarias y capacidad del vehículo (estas dos como evolución, ver FU-04 y FU-09).

**Reglas de negocio y privacidad**

- El cliente **solo** ve la ruta hacia **su** punto de entrega. Nunca se envían ni dibujan coordenadas, direcciones ni marcadores de las paradas de otros clientes. (Para Logística y el chófer sí se muestra la ruta completa.)
- La ruta se recalcula como máximo cada 60 s o cuando el chófer se desvía > 150 m; si no, se reutiliza la caché.
- Si el proveedor de ruteo falla, se muestra el mapa actual (marcador + destino) sin romper la pantalla.
- La API key del proveedor **nunca** va en el navegador: se consume a través de una Edge Function.

**Criterios de aceptación**

- [ ] El cliente ve una línea que sigue las calles desde el chófer hasta su destino, no una recta.
- [ ] La línea y la ETA se actualizan cuando el chófer avanza (con el límite de recálculo definido).
- [ ] El marcador se mueve de forma fluida y orientado; el mapa encuadra ambos puntos.
- [ ] Las respuestas al cliente no contienen coordenadas de otras paradas.
- [ ] Si el proveedor de ruteo falla, la vista anterior sigue funcionando.
- [ ] Coste controlado: número de llamadas por viaje/minuto acotado y cacheado.
- [ ] Se ve bien en móvil (360 px) y escritorio; respeta `prefers-reduced-motion`.
- [ ] Chófer y Logística ven la ruta completa en el orden planificado.

**Diseño técnico propuesto**

- **Proveedor de ruteo** (detrás de una Edge Function para poder cambiarlo):
  - Opción MVP: **OpenRouteService** (plan gratuito ~2.000 peticiones/día, API key, perfil `driving`, devuelve geometría + duración + distancia).
  - Alternativa sin coste por petición: **OSRM / Valhalla autoalojado** (requiere servidor).
  - Alternativa gestionada: GraphHopper / Mapbox (cuotas gratuitas o de pago).
- Edge Function `ruta-seguimiento`:
  - Valida el JWT y que quien pide sea el dueño de la guía, el chófer del viaje, Logística o Admin del recinto.
  - Para el cliente: calcula solo `chófer → destino de su guía`.
  - Para chófer/Logística: calcula `chófer → paradas restantes en orden`.
  - Devuelve GeoJSON simplificado, distancia (m), duración (s), ETA.
- Tabla `rutas_cache` (o caché en la Edge Function): clave = hash(origen redondeado ~100 m + destino(s) + perfil), geometría jsonb, km, minutos, creado_en, expira_en. RLS sin acceso de cliente (solo service role).
- Frontend:
  - `MapaRastreo` recibe `ruta` (lista de puntos) y dibuja `<Polyline>` con casing blanco + línea naranja; tramo recorrido en gris.
  - Interpolación del marcador con `requestAnimationFrame` entre posiciones; rumbo a partir de dos posiciones o `coords.heading`.
  - `useRutaSeguimiento(guiaId)` con refresco controlado y caché de React Query.
  - `useRastreo` sigue usando Realtime para la posición.
- `planificador.ts`: añadir matriz de distancias reales opcional; mantener haversine como fallback offline.
- Nota de mapas: los mosaicos públicos de OpenStreetMap no están pensados para tráfico alto; para producción usar un proveedor con cuota o autoalojado (hoy ya es configurable con `VITE_TILES_URL`).

**Dependencias y riesgos**

- Requiere cuenta/API key del proveedor de ruteo y presupuesto de llamadas.
- Sin GPS fresco no hay ruta en vivo: complementa con FU-01 (GPS en segundo plano).
- La reoptimización en vivo cambia el orden que ve el chófer y la ETA de los clientes: debe ser opt-in y comunicarse.

**Esfuerzo / prioridad:** L (4–6 días) · **P1**.

---

## 2. Funcionalidades futuras

### 2.1 Operación de entregas (chófer y Logística)

| ID | Funcionalidad y beneficio | Prioridad | Esfuerzo |
|----|---------------------------|-----------|----------|
| FU-01 | **GPS en segundo plano / app nativa del chófer** (Capacitor + foreground service): hoy el rastreo se pausa si se apaga la pantalla o se cambia de app. Es el mayor riesgo para prometer “seguimiento en vivo”. | P0/P1 | XL |
| FU-02 | **Modo offline** en la app del chófer: cola local de posiciones, entregas y fotos para sincronizar cuando vuelva la señal. | P1 | L |
| FU-03 | **Escaneo QR / código de barras** de guías y paquetes en recepción, carga al viaje y entrega, para evitar errores de tipeo. | P1 | M |
| FU-04 | **Reoptimización dinámica** del orden restante con tráfico, ventanas horarias y prioridades; aviso al chófer y actualización de ETA al cliente. | P2 | L |
| FU-05 | **Navegación externa**: botón “Ir con Google Maps / Waze” por parada. | P1 | S |
| FU-06 | **Flujo de incidencias**: motivos (cliente ausente, dirección errónea, rechazo, daño), foto, reprogramación, reasignación a otro viaje y devolución al recinto. Ya existe el estado `incidencia`, falta el flujo. | P1 | M |
| FU-07 | **Confirmación alternativa** con PIN/OTP o firma en pantalla cuando no se pueda tomar la foto (opcional, configurable). | P2 | S |
| FU-08 | **Llamada / WhatsApp enmascarado** entre chófer y cliente sin exponer números personales. | P2 | M |
| FU-09 | **Capacidad del vehículo**: peso/volumen máximo al armar un viaje y aviso si se excede. | P1 | S |
| FU-10 | **Reintentos y visitas fallidas**: registrar intento, motivo y segunda visita sin crear una guía nueva. | P2 | M |

### 2.2 Recepción, cobros y caja

| ID | Funcionalidad y beneficio | Prioridad | Esfuerzo |
|----|---------------------------|-----------|----------|
| FU-11 | **Cotizador de tarifas** por zona, peso y volumen (hoy el costo se escribe a mano): reduce errores y acelera la recepción. | P1 | M |
| FU-12 | **Cobro con QR / transferencia**: subir comprobante, verificación y estado del pago. | P1 | M |
| FU-13 | **Cierre de caja** por turno, arqueo por chófer y diferencias; enlaza con la tabla `pagos`. | P1 | M |
| FU-14 | **Etiquetas térmicas** con QR y código de rastreo, impresión individual o por lote. | P1 | S |
| FU-15 | **Clientes frecuentes y libreta de direcciones**: autocompletar remitente/destinatario y recepción rápida. | P2 | M |
| FU-16 | **Recolección a domicilio (pickup)**: solicitud desde la app o por Recepción, asignada a un chófer. | P2 | L |

### 2.3 Cliente

| ID | Funcionalidad y beneficio | Prioridad | Esfuerzo |
|----|---------------------------|-----------|----------|
| FU-17 | **Enlace público de seguimiento** con caducidad y botón “Compartir por WhatsApp” para quien no tiene cuenta. | P2 | S |
| FU-18 | **Calificación del servicio** (estrellas + comentario) y NPS al entregar. | P2 | S |
| FU-19 | **Repetir envío** y borradores con los mismos datos. | P2 | M |
| FU-20 | **Mensajería / chat** cliente ↔ Recepción (y opcional chófer) con respuestas rápidas. | P2 | L |
| FU-21 | **Recibo / factura en PDF** descargable desde “Mis envíos”. | P2 | M |

### 2.4 Logística, supervisión y administración

| ID | Funcionalidad y beneficio | Prioridad | Esfuerzo |
|----|---------------------------|-----------|----------|
| FU-22 | **Mapa en vivo de toda la flota** con estado de cada chófer, semáforo de GPS y viaje asignado. | P1 | M |
| FU-23 | **Alertas operativas automáticas**: guía sin retirar > X horas, viaje retrasado, chófer sin señal, entrega estancada. | P1 | M |
| FU-24 | **Indicadores ampliados**: cumplimiento de SLA, entregas por zona/hora, ranking de chóferes, exportar CSV/PDF. | P2 | M |
| FU-25 | **Reportes de cierre** diario/mensual y exportación para contabilidad. | P2 | M |
| FU-26 | **Turnos y disponibilidad** de chóferes (quién trabaja hoy, descansos, reasignación). | P2 | M |
| FU-27 | **Multi-sucursal**: jerarquía de recintos, permisos por sucursal y consolidación de indicadores. | P3 | L |

### 2.5 Plataforma, seguridad y calidad

| ID | Funcionalidad y beneficio | Prioridad | Esfuerzo |
|----|---------------------------|-----------|----------|
| FU-28 | **Push para todos los roles**: chófer (viaje asignado, nueva solicitud de ubicación), Logística (nueva guía, incidencia), Admin. Reutiliza NV-01. | P1 | S |
| FU-29 | **WhatsApp / SMS como canal de notificaciones**: imprescindible para clientes que no instalan la PWA; requiere proveedor y costo por mensaje. | P1 | L |
| FU-30 | **Monitoreo de errores y métricas** (Sentry u similar) en frontend y Edge Functions. | P1 | S |
| FU-31 | **Pruebas E2E** (Playwright) de los flujos críticos + integración continua. | P1 | M |
| FU-32 | **Privacidad y consentimientos**: política de privacidad, términos, consentimiento de ubicación y foto, retención de datos. | P0 | S |
| FU-33 | **Respaldos y recuperación**: backup programado de la base y del Storage, prueba de restauración. | P0 | S |
| FU-34 | **Endurecimiento continuo**: revisión automática de RLS, rate limiting global, rotación de claves, alertas de accesos. | P1 | M |
| FU-35 | **Modo mantenimiento / avisos globales** desde superadmin. | P2 | S |
| FU-36 | **Iconos PNG 192/512/maskable y splash** para instalación PWA correcta (hoy solo hay SVG). | P0 | S |
| FU-37 | **Integraciones**: API pública / webhooks / e-commerce para crear guías automáticamente. | P3 | L |
| FU-38 | **Fidelización**: cupones, cuenta corriente de clientes frecuentes. | P3 | M |

---

## 3. Hoja de ruta sugerida

### Fase 0 · Antes de producción (1–2 semanas)

1. **NV-02** · Entrega con geocerca y foto (regla de negocio crítica).
2. **NV-01** · Notificaciones in-app + push (empezar por in-app y push en Android).
3. **NV-03** · Fase 1: ruta real en el mapa del cliente.
4. **FU-32** privacidad/consentimientos, **FU-33** respaldos, **FU-36** iconos PWA, **FU-30** monitoreo de errores, **FU-05** navegación externa.
5. Evaluar **FU-01** (GPS en segundo plano): sin esto, el rastreo en vivo se corta al bloquear el teléfono.

### Fase 1 · Operación estable (3–4 semanas)

- **FU-01 / FU-02** app del chófer (segundo plano + offline).
- **FU-03** escaneo QR, **FU-06** incidencias, **FU-09** capacidad.
- **FU-11 / FU-12 / FU-13 / FU-14** recepción y cobros (cotizador, comprobantes, caja, etiquetas).
- **FU-22 / FU-23** supervisión de flota y alertas.
- **FU-28** push para todos los roles, **FU-29** WhatsApp/SMS, **FU-31** E2E + CI, **FU-34** endurecimiento.

### Fase 2 · Experiencia y gestión

- **NV-03 fase 2** ruta completa y reoptimización opt-in; **FU-04** ruteo con tráfico/ventanas.
- **FU-07 / FU-08 / FU-10** confirmación alternativa, contacto enmascarado, reintentos.
- **FU-15 / FU-17 / FU-18 / FU-19 / FU-21** cliente: libreta, enlace público, calificación, repetir envío, PDF.
- **FU-24 / FU-25 / FU-26** indicadores, reportes y turnos.
- **FU-35** modo mantenimiento.

### Fase 3 · Crecimiento

- **FU-16** recolección a domicilio, **FU-20** mensajería, **FU-27** multi-sucursal, **FU-37** integraciones e-commerce/API, **FU-38** fidelización.

---

## 4. Decisiones técnicas pendientes

1. **Proveedor de ruteo** (NV-03 / FU-04): OpenRouteService vs. OSRM autoalojado vs. GraphHopper/Mapbox. Define costo, precisión y dependencia externa.
2. **Canal de notificación** (NV-01 / FU-29): push web solo alcanza a quien instala la PWA; definir si WhatsApp/SMS será el canal principal para clientes.
3. **PWA vs. app nativa del chófer** (FU-01): el navegador no garantiza GPS en segundo plano ni push completamente confiable; Capacitor con foreground service puede ser necesario para producción.
4. **Fotos de entrega** (NV-02): consentimiento, quién puede verlas, cuánto tiempo se guardan y cómo se eliminan.
5. **Proveedor de mosaicos** (NV-03): los mosaicos públicos de OSM no son para tráfico masivo; presupuestar proveedor o servidor propio.
6. **Almacenamiento**: definir bucket(s), límites de tamaño, políticas de ciclo de vida y respaldo.

---

*Documento vivo: actualizar el estado de cada ítem a medida que se implemente.*
