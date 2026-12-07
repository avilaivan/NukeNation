# Nuke Nation — Web

Web oficial del servidor de CS:Source **Nuke Nation** (`45.235.98.240:27055`).

- Estado del servidor en vivo (mapa, jugadores, copiar IP / conectar).
- Login con Steam y perfiles con niveles y medallas que suben con los meses de VIP.
- VIP Mítico automático: **Mercado Pago (ARS $2000)** y **PayPal (USD 3)**. El VIP se escribe directo en la tabla `vip_users` (sin RCON). Una compra = 1 mes; los meses se acumulan.
- Panel "Mi VIP": módulos on/off, colores, estelas, paintball y tags de chat (CCC) vía cookies de clientprefs.
- Ranking (LevelRanks), staff con links a Steam, reglas, noticias (Discord + panel admin).
- TopWeapon visible solo para staff (beta).
- Panel `/admin`: pedidos, VIPs (dar / quitar / permanente), noticias, auditoría.

## Stack

Node 22+, Express 5, EJS, MySQL (la misma base del servidor de juego en GarryHost). Sin build: `npm start`.

## Correr en local

```bash
npm install
cp .env.example .env     # completar credenciales
npm run check            # verifica MySQL, servidor, Steam, MP, PayPal, Discord
npm run dev
```

Las tablas propias de la web (`web_*`) y las del juego que falten se crean solas al arrancar (`sql/schema.sql`, idempotente).

## Deploy en Render

1. Render → **New → Blueprint** → elegir este repo. Toma `render.yaml`.
2. Completar las variables marcadas `sync: false` (DB, Steam, Mercado Pago, PayPal, Discord, `BASE_URL`).
3. Cada `git push` a `main` redeploya solo.
4. Usar plan **Starter** o superior: el free se duerme y se pierden webhooks de pago.

### Webhooks a configurar

| Proveedor | URL | Eventos |
|---|---|---|
| Mercado Pago | `https://TU-DOMINIO/webhooks/mercadopago` | Pagos |
| PayPal | `https://TU-DOMINIO/webhooks/paypal` | `PAYMENT.CAPTURE.COMPLETED`, `CHECKOUT.ORDER.APPROVED` |

Aunque falle un webhook, un job cada 5 minutos reconcilia los pedidos pendientes consultando la API del proveedor.

### Dominio (NIC Argentina)

1. Registrar el `.com.ar` en nic.ar.
2. En Render: servicio → Settings → Custom Domains → agregar el dominio.
3. En NIC.ar → Delegar DNS. Lo más simple es usar Cloudflare (gratis) como DNS y crear el `CNAME` que indica Render.
4. Actualizar `BASE_URL` y las URLs de webhooks de MP/PayPal con el dominio final.

## Servidor de juego

Ver [docs/SERVIDOR.md](docs/SERVIDOR.md): `databases.cfg` nuevo, plugins parcheados, migración de SQLite a MySQL y carga de configs de módulos.

## Scripts

| Comando | Qué hace |
|---|---|
| `npm run check` | Prueba todas las credenciales y conexiones |
| `npm run migrate` | Aplica `sql/schema.sql` manualmente |
| `npm run migrate:sqlite` | Pasa ranking y cookies de SQLite (servidor) a MySQL |
| `npm run import:modules` | Lee los `.ini` de módulos VIP y actualiza las opciones de la web |
| `node scripts/seed-vip-history.js` | (una vez) reconoce en el perfil a los VIP previos a la web |

## Seguridad

- `.env` nunca se sube (está en `.gitignore`).
- Los pagos se validan contra la API del proveedor (monto, moneda, estado) y la entrega es idempotente: un pago no puede dar VIP dos veces.
- Firma HMAC en webhooks de Mercado Pago y verificación de firma en PayPal.
- Detalle completo (usuario de MySQL con permisos mínimos, manejo de credenciales, deploy): [docs/SEGURIDAD.md](docs/SEGURIDAD.md).
