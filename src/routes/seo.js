// SEO: robots.txt, sitemap.xml y datos por página (descripción, canonical, noindex)
const express = require('express');
const config = require('../config');
const db = require('../db');
const steam = require('../services/steam');
const { asyncH } = require('../middleware');

const router = express.Router();

// Descripción única por sección (Google la usa como texto del resultado)
// Descripciones mientras la venta de VIP está pausada (config.vip.salesOpen)
const CLOSED_DESC = {
  '/': 'Nuke Nation: servidor argentino de Counter-Strike: Source a 100 ticks. Ranking con rangos de CS:GO, top de armas, staff activo y comunidad en Discord.',
  '/vip': 'VIP de Nuke Nation CS:Source: la venta está pausada mientras preparamos un VIP nuevo. Mirá los beneficios actuales y seguí los anuncios en Discord.',
};

const PAGES = {
  '/': { desc: 'Nuke Nation: servidor argentino de Counter-Strike: Source a 100 ticks. Ranking con rangos de CS:GO, VIP automático con Mercado Pago, staff activo y comunidad en Discord.', priority: '1.0', freq: 'daily' },
  '/servidor': { desc: 'Estado en vivo del servidor de CS:Source de Nuke Nation: mapa actual, jugadores conectados, IP para conectarte e información del servidor.', priority: '0.9', freq: 'hourly' },
  '/ranking': { desc: 'Ranking de jugadores de Nuke Nation CS:Source: puntos, rangos de Silver a Global Elite, kills, K/D, porcentaje de headshots y horas jugadas.', priority: '0.9', freq: 'hourly' },
  '/vip': { desc: 'VIP Mítico de Nuke Nation CS:Source: reserva de slot, colores de chat, skins de granadas, efectos y más. Se activa solo al pagar con Mercado Pago.', priority: '0.8', freq: 'weekly' },
  '/reglas': { desc: 'Reglas de los servidores de Counter-Strike: Source y CS:GO de Nuke Nation: sanciones, uso del micrófono, reportes y conducta en el servidor.', priority: '0.6', freq: 'weekly' },
  '/topweapon': { desc: 'Top armas de Nuke Nation CS:Source: kills por arma, líderes de cada arma y ranking de ACEs del servidor.', priority: '0.7', freq: 'daily' },
  '/noticias': { desc: 'Noticias y anuncios de Nuke Nation: torneos, eventos, actualizaciones del servidor de CS:Source y novedades de la comunidad.', priority: '0.7', freq: 'daily' },
  '/staff': { desc: 'Staff de Nuke Nation: fundadores, administradores y moderadores del servidor argentino de Counter-Strike: Source.', priority: '0.5', freq: 'weekly' },
};

// Secciones privadas o sin valor para buscadores
const PRIVATE = /^\/(admin|mi-vip|auth|pago|api|webhooks|buscar|perfil$)/;

// Middleware: deja en res.locals lo que usa el <head>
function seoLocals(req, res, next) {
  const page = PAGES[req.path];
  res.locals.metaDescription = (!config.vip.salesOpen && CLOSED_DESC[req.path]) || page?.desc || null;
  res.locals.noindex = PRIVATE.test(req.path);
  // canonical sin parámetros (filtros, orden, búsqueda) salvo la página del ranking
  const pageNum = req.path === '/ranking' && parseInt(req.query.page, 10) > 1 ? `?page=${parseInt(req.query.page, 10)}` : '';
  res.locals.canonical = `${config.baseUrl}${req.path === '/' ? '/' : req.path.replace(/\/+$/, '')}${pageNum}`;
  // variantes filtradas del ranking: se siguen los links pero no se indexan duplicadas
  if (req.path === '/ranking' && Object.keys(req.query).some((k) => k !== 'page')) res.locals.noindex = true;
  next();
}

router.get('/robots.txt', (req, res) => {
  res.type('text/plain').send([
    'User-agent: *',
    'Allow: /',
    'Disallow: /admin',
    'Disallow: /mi-vip',
    'Disallow: /auth/',
    'Disallow: /pago/',
    'Disallow: /api/',
    'Disallow: /webhooks/',
    'Disallow: /buscar',
    'Disallow: /ranking?*q=',
    'Disallow: /ranking?*order=',
    '',
    `Sitemap: ${config.baseUrl}/sitemap.xml`,
    '',
  ].join('\n'));
});

let sitemapCache = { at: 0, xml: '' };

router.get('/sitemap.xml', asyncH(async (req, res) => {
  if (!sitemapCache.xml || Date.now() - sitemapCache.at > 60 * 60 * 1000) {
    const today = new Date().toISOString().slice(0, 10);
    const urls = Object.entries(PAGES).map(([path, p]) => ({ loc: `${config.baseUrl}${path}`, lastmod: today, freq: p.freq, priority: p.priority }));
    // Perfiles públicos de los jugadores del ranking (los 1000 con más puntos)
    try {
      const table = config.tables.lr.replace(/[^\w]/g, '');
      const rows = await db.query(`SELECT steam, lastconnect FROM \`${table}\` ORDER BY value DESC LIMIT 1000`);
      for (const r of rows) {
        const id = steam.fromSteam2(r.steam);
        if (!id) continue;
        const last = Number(r.lastconnect) > 0 ? new Date(Number(r.lastconnect) * 1000).toISOString().slice(0, 10) : today;
        urls.push({ loc: `${config.baseUrl}/perfil/${id}`, lastmod: last, freq: 'weekly', priority: '0.4' });
      }
    } catch (e) { console.warn('[sitemap] perfiles:', e.message); }
    // Página de cada arma con kills registradas (Top armas)
    try {
      const weapons = await db.query('SELECT weapon FROM nn_topweapon_kills WHERE kills > 0 GROUP BY weapon');
      for (const w of weapons) {
        if (/^[a-z0-9_]{1,32}$/.test(w.weapon)) urls.push({ loc: `${config.baseUrl}/topweapon/${w.weapon}`, lastmod: today, freq: 'daily', priority: '0.5' });
      }
    } catch (e) { console.warn('[sitemap] armas:', e.message); }
    const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;');
    sitemapCache = {
      at: Date.now(),
      xml: `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls.map((u) => `  <url><loc>${esc(u.loc)}</loc><lastmod>${u.lastmod}</lastmod><changefreq>${u.freq}</changefreq><priority>${u.priority}</priority></url>`).join('\n')}\n</urlset>\n`,
    };
  }
  res.type('application/xml').set('Cache-Control', 'public, max-age=3600').send(sitemapCache.xml);
}));

module.exports = { router, seoLocals, PAGES };
