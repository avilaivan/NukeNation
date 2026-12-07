// Verifica que todas las credenciales del .env funcionen:  npm run check
const config = require('../src/config');
const db = require('../src/db');
const { queryInfo } = require('../src/services/a2s');

const ok = (m) => console.log(`  OK   ${m}`);
const bad = (m) => console.log(`  FALLA ${m}`);
const skip = (m) => console.log(`  --   ${m}`);

async function run() {
  console.log('\nNuke Nation - chequeo de conexiones\n');

  try {
    await db.query('SELECT 1');
    const tables = (await db.query('SHOW TABLES')).map((r) => Object.values(r)[0]);
    ok(`MySQL ${config.db.host}/${config.db.database} (${tables.length} tablas)`);
    for (const t of ['vip_users', config.tables.lr, 'sm_cookies', 'sm_cookie_cache', 'nn_topweapon_kills']) {
      (tables.includes(t) ? ok : bad)(`  tabla ${t}`);
    }
    const lr = await db.one(`SELECT COUNT(*) n, MAX(lastconnect) lc FROM \`${config.tables.lr}\``).catch(() => null);
    if (lr) {
      const days = lr.lc ? Math.floor((Date.now() / 1000 - lr.lc) / 86400) : null;
      (days !== null && days < 2 ? ok : bad)(`  ranking: ${lr.n} jugadores, ultima actividad hace ${days ?? '?'} dias${days > 1 ? ' -> ¿levels_ranks sigue en SQLite?' : ''}`);
    }
  } catch (e) { bad(`MySQL: ${e.message}`); }

  try {
    const i = await queryInfo(config.server.host, config.server.port);
    ok(`Servidor ${config.server.host}:${config.server.port} -> ${i.map} ${i.players}/${i.maxPlayers}`);
  } catch (e) { bad(`Servidor A2S: ${e.message}`); }

  if (config.steam.apiKey) {
    const r = await fetch(`https://api.steampowered.com/ISteamUser/GetPlayerSummaries/v2/?key=${config.steam.apiKey}&steamids=76561197960287930`);
    (r.ok ? ok : bad)(`Steam Web API key (${r.status})`);
  } else skip('STEAM_API_KEY sin configurar (los perfiles no muestran avatar/nombre)');

  if (config.mercadopago.accessToken) {
    const r = await fetch('https://api.mercadopago.com/users/me', { headers: { Authorization: `Bearer ${config.mercadopago.accessToken}` } });
    const j = await r.json().catch(() => ({}));
    (r.ok ? ok : bad)(`Mercado Pago (${r.status}) ${j.nickname || ''} ${config.mercadopago.accessToken.startsWith('TEST-') ? '[MODO PRUEBA]' : ''}`);
    (config.mercadopago.webhookSecret ? ok : skip)('MP_WEBHOOK_SECRET (firma de webhooks)');
  } else skip('MP_ACCESS_TOKEN sin configurar (pagos en pesos desactivados)');

  if (config.paypal.clientId) {
    try {
      const api = config.paypal.mode === 'live' ? 'https://api-m.paypal.com' : 'https://api-m.sandbox.paypal.com';
      const auth = Buffer.from(`${config.paypal.clientId}:${config.paypal.clientSecret}`).toString('base64');
      const r = await fetch(`${api}/v1/oauth2/token`, { method: 'POST', headers: { Authorization: `Basic ${auth}`, 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'grant_type=client_credentials' });
      (r.ok ? ok : bad)(`PayPal ${config.paypal.mode} (${r.status})`);
    } catch (e) { bad(`PayPal: ${e.message}`); }
    (config.paypal.webhookId ? ok : skip)('PAYPAL_WEBHOOK_ID');
  } else skip('PAYPAL_CLIENT_ID sin configurar (pagos en dolares desactivados)');

  if (config.discord.botToken && config.discord.newsChannelId) {
    const r = await fetch(`https://discord.com/api/v10/channels/${config.discord.newsChannelId}/messages?limit=1`, { headers: { Authorization: `Bot ${config.discord.botToken}` } });
    (r.ok ? ok : bad)(`Discord bot -> canal de anuncios (${r.status})`);
  } else skip('Discord bot sin configurar (noticias solo desde /admin)');

  (config.baseUrl.startsWith('https://') ? ok : skip)(`BASE_URL = ${config.baseUrl}`);
  (config.sessionSecret.length >= 32 && !config.sessionSecret.startsWith('dev-') ? ok : bad)('SESSION_SECRET largo y aleatorio');
  console.log('');
}

run().finally(() => db.pool.end());
