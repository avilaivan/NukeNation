# Dominio propio: Cloudflare adelante, Render atrás

## Por qué así

```
Visitante ──> Cloudflare (dominio, HTTPS, caché, protección DDoS)
                 │
                 ▼
              Render (la app Node: web + lectura de Discord + pagos)
                 │
                 ├──> MySQL de GarryHost (ranking, VIP, preferencias)
                 └──> Servidor de CS:S por UDP (estado en vivo)
```

- La app **no puede correr dentro de Cloudflare** (Workers): el estado del servidor en vivo se consulta
  por **UDP** y Workers no tiene UDP. Además la app usa sesiones en MySQL, tareas cada 5 minutos
  (conciliar pagos) y Express completo. Llevarla a Workers sería reescribir gran parte.
- Con Cloudflare adelante se aprovecha lo bueno: dominio, certificado, caché de imágenes/CSS/JS y
  protección contra ataques. El visitante nunca ve `onrender.com`.
- El **bot de Discord** ya vive dentro de la web en Render: lee los canales por la API de Discord
  cada 5 minutos. No necesita servidor propio. (Si más adelante se quieren comandos como `/ranking`
  dentro de Discord, eso sí se puede hacer en Cloudflare Workers, llamando a la web en Render.)

## 1. Render

1. Servicio `nukenation-web` → **Settings → Custom Domains → Add Custom Domain**.
2. Agregá `nukenation.com.ar` y `www.nukenation.com.ar`. Render muestra qué registros DNS crear.

## 2. Cloudflare

1. https://dash.cloudflare.com → **Add a site** → `nukenation.com.ar` → plan **Free**.
2. Cloudflare te da dos *nameservers*. En **NIC.ar → Mis dominios → Delegar** cargá esos dos.
3. En Cloudflare → **DNS**, creá los registros que pidió Render, **con la nube gris (proxy apagado)**:
   - `A` · `@` · la IP que indica Render
   - `CNAME` · `www` · `nukenation-web.onrender.com`
4. Esperá a que Render muestre los dos dominios como **Verified** y con certificado emitido
   (minutos a 24 h por la delegación).

## 3. Activar el proxy de Cloudflare (nube naranja)

Recién cuando Render ya emitió el certificado:

1. Cloudflare → **SSL/TLS → Overview** → modo **Full (strict)**.
2. DNS → poné la **nube naranja** en los dos registros.
3. Render → Environment: `TRUST_PROXY=2` → Save (con el proxy hay dos saltos y la web necesita
   saberlo para ver la IP real del visitante).
4. Cloudflare → **Security**: dejá **Bot Fight Mode apagado**. Si está prendido bloquea los avisos
   de pago de Mercado Pago (`/webhooks/...`) y el login de Steam.
5. Opcional: **Caching → Configuration** en "Standard". La web ya manda caché larga para
   `/css`, `/js`, `/img` y `/fonts`; el HTML no se cachea.

## 4. Cuando el dominio ya responde

- Render → Environment: `BASE_URL=https://nukenation.com.ar` (sin barra final) → Save.
- Mercado Pago → Webhooks: `https://nukenation.com.ar/webhooks/mercadopago`.
- Steam: la key no depende del dominio; el login toma la dirección de `BASE_URL`.
- Probá: entrar con Steam, `/vip`, y que `https://nukenation.com.ar/health` responda `{"ok":true}`.

## 5. MySQL de GarryHost

Render se conecta directo a MySQL (Cloudflare no participa en esa conexión).
Si GarryHost pide lista blanca de IPs, cargá las **Outbound IPs** de Render
(*Settings → Networking* del servicio). Ver también `docs/SEGURIDAD.md`.
