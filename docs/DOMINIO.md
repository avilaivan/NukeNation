# Hosting en Render (plan gratis) y dominio propio

## Cómo queda

```
Visitante ──> tu dominio ──> Render (plan gratis)
                               ├─ la web (Node/Express)
                               ├─ bot de Discord 24/7 (lee anuncios, reglas, info, VIP)
                               ├─> MySQL de GarryHost (ranking, VIP, preferencias)
                               └─> servidor de CS:S por UDP (estado en vivo)
```

- **Todo corre en un solo servicio de Render.** El bot vive dentro de la web: no hace falta otro servicio.
- **Por qué no Cloudflare para alojar:** Cloudflare Workers no tiene UDP (el estado del servidor de CS:S
  se consulta por UDP) y la app usa sesiones, tareas programadas y Express completo.
- **Plan gratis:** Render duerme el servicio tras 15 minutos sin visitas. Con `KEEP_AWAKE=true` la web se
  pide `/health` a sí misma cada 10 minutos y no se duerme, así el bot queda en línea 24/7.
  El plan gratis da 750 horas por mes: alcanza para un servicio prendido todo el mes.
  Si alguna vez se duerme igual, el primer visitante espera unos 50 segundos y Mercado Pago reintenta
  sus avisos de pago (además la web revisa los pagos pendientes cada 5 minutos).

## 1. Crear el servicio (una sola vez)

1. https://dashboard.render.com → **New → Blueprint** → repo `avilaivan/NukeNation` → rama `main`.
2. Render lee `render.yaml` y pide las variables vacías. Las que hacen falta para arrancar:
   `DB_USER`, `DB_PASSWORD`, `DB_NAME`. Las de Steam, Mercado Pago y Discord se pueden cargar después
   en **Environment** (la web funciona sin ellas, con esas partes apagadas).
3. Cada push a `main` redeploya solo.
4. Mientras no haya dominio, la web usa la dirección de Render (`https://nukenation-web.onrender.com`
   o la que asigne): no hace falta poner `BASE_URL`.

## 2. Dominio propio (cuando lo tengas)

NIC.ar no da servidor de DNS: el dominio tiene que delegarse a un DNS. La opción gratis más simple es
usar Cloudflare **solo como DNS** (no se aloja nada ahí):

1. Render → servicio → **Settings → Custom Domains** → agregá `tudominio.com.ar` y `www.tudominio.com.ar`.
   Render muestra los registros a crear.
2. https://dash.cloudflare.com → **Add a site** → plan Free. Copiá los dos *nameservers* que te da.
3. NIC.ar → **Mis dominios → Delegar** → cargá esos dos nameservers.
4. En Cloudflare → DNS creá los registros que pidió Render, con la **nube gris** (solo DNS):
   - `A` · `@` · la IP que indica Render
   - `CNAME` · `www` · `nukenation-web.onrender.com`
5. Cuando Render marque los dominios como **Verified** (minutos a 24 h), en Environment:
   `BASE_URL=https://tudominio.com.ar` → Save.
6. Mercado Pago → Webhooks: `https://tudominio.com.ar/webhooks/mercadopago`.

Con la nube gris `TRUST_PROXY` queda en `1`. (Si algún día se activa el proxy de Cloudflare —nube
naranja—, cambiarlo a `2` y dejar apagado "Bot Fight Mode".)

### Estado actual (nukenation.com.ar)

| Dónde | Qué quedó |
|---|---|
| NIC.ar | dominio registrado; delegar a `annalise.ns.cloudflare.com` y `corey.ns.cloudflare.com` |
| Cloudflare | zona `nukenation.com.ar` (Free), `A @ 216.24.57.1` y `CNAME www nukenation-web.onrender.com`, ambos en nube gris |
| Render | Custom Domains: `nukenation.com.ar` (principal) y `www.nukenation.com.ar` (redirige al principal) |

Cuando `BASE_URL` apunta al dominio propio, cualquier visita a `*.onrender.com` redirige con 301 al
dominio (salvo `/health` y `/webhooks`), así los buscadores indexan una sola dirección.

## 3. Comprobar

- `https://tu-direccion/health` responde `{"ok":true,"bot":{"online":true,...}}` cuando el bot está conectado.
- Logs de Render: `[bot] en línea como ...` y, al publicar en un canal escuchado, `[bot] MESSAGE_CREATE ...`.
