# Conectar el dominio propio a Render

Ejemplo con `nukenation.com.ar` (registrado en NIC Argentina). Reemplazalo por el tuyo.

## 1. En Render

1. Servicio `nukenation-web` → **Settings → Custom Domains → Add Custom Domain**.
2. Agregá `nukenation.com.ar` y también `www.nukenation.com.ar`.
3. Render muestra qué registros DNS crear (anotalos: la IP y el destino `*.onrender.com`).

## 2. En el DNS

NIC.ar no da DNS propio: el dominio tiene que apuntar a servidores DNS. Lo más simple es Cloudflare (gratis):

1. Cuenta en https://dash.cloudflare.com → **Add a site** → `nukenation.com.ar` → plan Free.
2. Cloudflare te da dos servidores (ej. `xxx.ns.cloudflare.com`). En **NIC.ar → Mis dominios → Delegar**
   cargá esos dos servidores.
3. En Cloudflare → DNS, creá los registros que pidió Render:
   - `A` · nombre `@` · la IP que indica Render · **proxy apagado (nube gris)**
   - `CNAME` · nombre `www` · `nukenation-web.onrender.com` · **proxy apagado (nube gris)**
4. La delegación puede tardar de minutos a 24 h. Render emite el certificado HTTPS solo cuando ve el DNS.

## 3. Después de que el dominio responda

- Render → Environment: `BASE_URL=https://nukenation.com.ar` (sin barra al final) → Save (redeploya).
- Steam: si sacaste la key con la dirección de Render, podés dejarla; el dominio de la key no limita el login.
- Mercado Pago → Webhooks: URL `https://nukenation.com.ar/webhooks/mercadopago`.
- PayPal (cuando se active): URL del webhook con el dominio nuevo.
- Probá: entrar con Steam, `/vip`, y que `https://nukenation.com.ar/health` responda `{"ok":true}`.
