require('dotenv').config({ quiet: true });

const env = (k, d) => (process.env[k] !== undefined && process.env[k] !== '' ? process.env[k] : d);
const num = (k, d) => Number(env(k, d));
const bool = (k, d) => String(env(k, d)).toLowerCase() === 'true';

// En Render, mientras no haya dominio propio, se usa la dirección que asigna Render (RENDER_EXTERNAL_URL)
const BASE_URL = env('BASE_URL', env('RENDER_EXTERNAL_URL', 'http://localhost:3000')).replace(/\/+$/, '');

module.exports = {
  isProd: env('NODE_ENV', 'development') === 'production',
  port: num('PORT', 3000),
  baseUrl: BASE_URL,
  trustProxy: num('TRUST_PROXY', 1),
  keepAwake: bool('KEEP_AWAKE', 'false'), // plan gratis de Render: evita que el servicio se duerma
  sessionSecret: env('SESSION_SECRET', 'dev-only-cambiar-en-produccion'),

  db: {
    host: env('DB_HOST', '127.0.0.1'),
    port: num('DB_PORT', 3306),
    user: env('DB_USER', 'root'),
    password: env('DB_PASSWORD', ''),
    database: env('DB_NAME', 'nukenation'),
    ssl: bool('DB_SSL', 'false'),
  },

  steam: {
    apiKey: env('STEAM_API_KEY', ''),
  },

  server: {
    name: env('GAME_SERVER_NAME', 'Nuke Nation | Público 100 Ticks'),
    host: env('GAME_SERVER_HOST', '45.235.98.240'),
    port: num('GAME_SERVER_PORT', 27055),
  },

  // Formato del SteamID usado por clientprefs (columna sm_cookie_cache.player). En CS:S es STEAM_0
  clientprefsSteamPrefix: env('CLIENTPREFS_STEAM_PREFIX', 'STEAM_0'),

  vip: {
    group: env('VIP_GROUP', 'Mítico'),
    days: num('VIP_DAYS', 31), // el plugin regala +1 dia en los planes de 30 dias
    priceArs: num('VIP_PRICE_ARS', 2000),
    priceUsd: num('VIP_PRICE_USD', 3),
    pendingOrderMinutes: num('PENDING_ORDER_MINUTES', 30),
    // Venta de VIP por la web. Pausada hasta el VIP nuevo: se reabre con VIP_SALES=on
    salesOpen: env('VIP_SALES', 'off').toLowerCase() === 'on',
  },

  mercadopago: {
    accessToken: env('MP_ACCESS_TOKEN', ''),
    webhookSecret: env('MP_WEBHOOK_SECRET', ''),
  },

  paypal: {
    clientId: env('PAYPAL_CLIENT_ID', ''),
    clientSecret: env('PAYPAL_CLIENT_SECRET', ''),
    webhookId: env('PAYPAL_WEBHOOK_ID', ''),
    mode: env('PAYPAL_MODE', 'sandbox'), // sandbox | live
    // PayPal queda apagado hasta poner PAYPAL_ENABLED=true (por ahora solo Mercado Pago, en pesos)
    enabled: bool('PAYPAL_ENABLED', 'false'),
  },

  discord: {
    invite: env('DISCORD_INVITE', 'TCbYvtrUJM'),
    // dónde abren ticket los que pagan desde el exterior (canal de tickets o la invitación)
    ticketUrl: env('DISCORD_TICKET_URL', ''),
    botToken: env('DISCORD_BOT_TOKEN', ''),
    // uno o varios canales (noticias, anuncios...) separados por coma
    newsChannelIds: env('DISCORD_NEWS_CHANNEL_ID', '').split(',').map((s) => s.trim()).filter(Boolean),
    rulesChannelId: env('DISCORD_RULES_CHANNEL_ID', ''),
    infoChannelId: env('DISCORD_INFO_CHANNEL_ID', ''), // info del servidor -> /servidor
    vipChannelId: env('DISCORD_VIP_CHANNEL_ID', ''),   // novedades del VIP -> /vip
    botEnabled: bool('DISCORD_BOT_ENABLED', 'true'),   // conexión 24/7 al gateway (bot en línea)
  },

  // SteamID64 separados por coma con acceso al panel /admin (ademas de los admins con flag "z" en data/admins.json)
  extraAdminIds: env('ADMIN_STEAMIDS', '').split(',').map((s) => s.trim()).filter(Boolean),

  // Código de verificación de Google Search Console (meta google-site-verification). No es secreto.
  googleSiteVerification: env('GOOGLE_SITE_VERIFICATION', ''),
  tables: {
    lr: env('LR_TABLE', 'lvl_base'),
  },
};
