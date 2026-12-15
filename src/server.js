const path = require('path');
const express = require('express');
const session = require('express-session');
const MySQLStore = require('express-mysql-session')(session);
const helmet = require('helmet');
const compression = require('compression');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const onHeaders = require('on-headers');

const config = require('./config');
const { pool } = require('./db');
const { migrate } = require('./migrate');
const { csrf, locals } = require('./middleware');
const orders = require('./services/orders');
const helpers = require('./helpers');

const app = express();
// Proxies delante de la app: Render = 1; Cloudflare (nube naranja) + Render = 2.
// Hace falta para las cookies "secure" y para que el límite de pedidos vea la IP real del visitante.
app.set('trust proxy', config.trustProxy);
app.set('view engine', 'ejs');
app.set('views', path.join(__dirname, '..', 'views'));
app.disable('x-powered-by');
// Contorno vectorial del logo NN (pantalla de carga) e imágenes de rango opcionales
const [logoSize, logoPath] = require('fs').readFileSync(path.join(__dirname, 'data', 'nn-logo-path.txt'), 'utf8').split(/\r?\n/);
const [logoW, logoH] = logoSize.trim().split(' ').map(Number);
// Si se colocan imágenes propias en public/img/ranks/<1..18>.(png|webp|svg) se usan en lugar de las insignias SVG
const rankImages = {};
const ranksDir = path.join(__dirname, '..', 'public', 'img', 'ranks');
if (require('fs').existsSync(ranksDir)) {
  for (const f of require('fs').readdirSync(ranksDir)) {
    const m = /^(\d{1,2})\.(png|webp|svg)$/i.exec(f);
    if (m) rankImages[Number(m[1])] = `/img/ranks/${f}`;
  }
}
Object.assign(app.locals, helpers, { config, nnLogo: { w: logoW, h: logoH, d: logoPath.trim() }, rankImages });

app.use(helmet({
  contentSecurityPolicy: {
    directives: {
      defaultSrc: ["'self'"],
      scriptSrc: ["'self'"],
      styleSrc: ["'self'", 'https://fonts.googleapis.com', "'unsafe-inline'"],
      fontSrc: ["'self'", 'https://fonts.gstatic.com'],
      imgSrc: ["'self'", 'data:', 'https://avatars.steamstatic.com', 'https://avatars.akamai.steamstatic.com',
        'https://avatars.cloudflare.steamstatic.com', 'https://steamcdn-a.akamaihd.net', 'https://cdn.discordapp.com',
        'https://media.discordapp.net', 'https:'],
      connectSrc: ["'self'"],
      // Los POST de compra redirigen a Mercado Pago / PayPal: Chrome aplica form-action a esos redirects
      formAction: ["'self'", 'https://*.mercadopago.com', 'https://*.mercadopago.com.ar', 'https://*.mercadolibre.com',
        'https://www.paypal.com', 'https://www.sandbox.paypal.com', 'https://steamcommunity.com'],
      frameAncestors: ["'none'"],
      upgradeInsecureRequests: config.isProd ? [] : null,
    },
  },
  crossOriginEmbedderPolicy: false,
}));
app.use(compression());

// ---- Cloudflare delante de Render ----
// IP real del visitante: Cloudflare la manda en CF-Connecting-IP (la pisa siempre, no se puede falsificar
// pasando por Cloudflare). Sin esto, todos los visitantes compartirían la IP de Cloudflare en los límites.
const clientIp = (req) => String(req.get('cf-connecting-ip') || req.ip || '');
const limiter = (opts) => rateLimit({ keyGenerator: (req) => ipKeyGenerator(clientIp(req)), ...opts });

// Caché en Cloudflare para gastar el mínimo de tráfico de Render (plan gratis: 5 GB/mes).
// - Visitas sin sesión (anónimas, buscadores): la página se guarda en Cloudflare unos minutos.
// - Con sesión, formularios, pagos, admin o cualquier respuesta que ponga una cookie: nunca se guarda.
// - Archivos estáticos y /api/status ponen su propio Cache-Control.
const NO_EDGE = /^\/(admin|mi-vip|auth|pago|webhooks|health|buscar|perfil$|api\/orden|vip\/)/;
app.use((req, res, next) => {
  onHeaders(res, function cachePolicy() {
    const cookie = this.getHeader('Set-Cookie');
    const user = req.session && req.session.user;
    const isRead = req.method === 'GET' || req.method === 'HEAD';
    const fullPath = String(req.originalUrl || '').split('?')[0]; // req.path cambia dentro de los routers
    if (cookie || user || !isRead || NO_EDGE.test(fullPath)) {
      this.setHeader('Cache-Control', 'private, no-store');
      return;
    }
    if (this.getHeader('Cache-Control')) return; // estáticos y /api/status ya lo definieron
    if (this.statusCode === 200) this.setHeader('Cache-Control', 'public, max-age=0, s-maxage=180, stale-while-revalidate=600');
    else if (this.statusCode === 404) this.setHeader('Cache-Control', 'public, max-age=0, s-maxage=60');
    else this.setHeader('Cache-Control', 'private, no-store');
  });
  next();
});
// SEO: cuando BASE_URL es el dominio propio, la dirección de Render (*.onrender.com) redirige
// con 301 al dominio, así Google indexa una sola versión. Webhooks y /health siguen en ambas.
const canonicalHost = (() => { try { return new URL(config.baseUrl).host; } catch { return ''; } })();
if (canonicalHost && !canonicalHost.endsWith('.onrender.com') && !canonicalHost.startsWith('localhost')) {
  app.use((req, res, next) => {
    const host = String(req.headers.host || '');
    if (host.endsWith('.onrender.com') && (req.method === 'GET' || req.method === 'HEAD')
      && req.path !== '/health' && !req.path.startsWith('/webhooks')) {
      return res.redirect(301, `${config.baseUrl}${req.originalUrl}`);
    }
    next();
  });
}
// Límite general por IP: frena abusos/scrapers sin molestar a un visitante normal
app.use(limiter({ windowMs: 60 * 1000, limit: 300, standardHeaders: 'draft-7', legacyHeaders: false, skip: (req) => req.path === '/health' || req.path.startsWith('/webhooks') }));
// Navegador 7 días, Cloudflare 30 días (CSS/JS cambian de nombre con ?v=; imágenes: purgar caché si se reemplazan)
app.use(express.static(path.join(__dirname, '..', 'public'), {
  setHeaders: (res) => res.setHeader('Cache-Control', config.isProd ? 'public, max-age=604800, s-maxage=2592000' : 'no-cache'),
}));

// Webhooks: JSON crudo, sin sesion ni CSRF
const webhookLimiter = limiter({ windowMs: 60 * 1000, limit: 120 });
app.use('/webhooks', webhookLimiter, express.json({ limit: '200kb' }), require('./routes/webhooks'));

app.use(express.urlencoded({ extended: false, limit: '50kb' }));

const sessionStore = new MySQLStore({
  createDatabaseTable: true,
  schema: { tableName: 'web_sessions' },
  clearExpired: true,
  checkExpirationInterval: 15 * 60 * 1000,
  expiration: 14 * 24 * 60 * 60 * 1000,
}, pool);

app.use(session({
  name: 'nn.sid',
  secret: config.sessionSecret,
  store: sessionStore,
  resave: false,
  saveUninitialized: false,
  rolling: true,
  cookie: {
    httpOnly: true,
    sameSite: 'lax',
    secure: config.isProd,
    maxAge: 14 * 24 * 60 * 60 * 1000,
  },
}));

// locals antes que csrf: si el token vence, la página de error necesita el menú (path, user, flash)
app.use(locals);
app.use(require('./routes/seo').seoLocals);
app.use(csrf);

const authLimiter = limiter({ windowMs: 10 * 60 * 1000, limit: 40 });
const buyLimiter = limiter({ windowMs: 10 * 60 * 1000, limit: 15 });
app.use('/auth', authLimiter, require('./routes/auth'));
app.use('/vip/comprar', buyLimiter);
app.use('/', require('./routes/vip'));
app.use('/mi-vip', require('./routes/account'));
app.use('/admin', require('./routes/admin'));
app.use('/', require('./routes/seo').router);
app.use('/', require('./routes/public'));

app.use((req, res) => {
  res.status(404).render('error', { title: 'No encontrado', message: 'La página que buscás no existe.' });
});

// eslint-disable-next-line no-unused-vars
app.use((err, req, res, next) => {
  // Si el error ocurrió antes de cargar los datos de las vistas, se completan para poder dibujar la página
  res.locals.path ??= req.path;
  res.locals.user ??= null;
  res.locals.flash ??= null;
  res.locals.isAdmin ??= false;
  res.locals.isStaff ??= false;
  res.locals.csrf ??= '';
  // Errores del cliente (URL mal codificada, cuerpo inválido, etc.): sin ruido en los logs ni 500
  const status = err.status || err.statusCode;
  if (status >= 400 && status < 500 || err instanceof URIError) {
    return res.status(status || 400).render('error', { title: 'Pedido inválido', message: 'La dirección o el formulario no son válidos.' });
  }
  console.error('[error]', req.method, req.originalUrl, err);
  res.status(500).render('error', { title: 'Error', message: 'Algo salió mal. Intentá de nuevo en unos minutos.' });
});

async function start() {
  // En producción no se arranca con secretos por defecto o vacíos
  if (config.isProd) {
    const faltan = [];
    if (!process.env.SESSION_SECRET || process.env.SESSION_SECRET.length < 32) faltan.push('SESSION_SECRET (mínimo 32 caracteres)');
    if (!process.env.DB_PASSWORD) faltan.push('DB_PASSWORD');
    if (!/^https:\/\//.test(config.baseUrl)) faltan.push('BASE_URL con https://');
    if (faltan.length) {
      console.error(`[config] faltan variables de entorno en producción: ${faltan.join(', ')}`);
      process.exit(1);
    }
  }
  try {
    const n = await migrate();
    console.log(`[db] esquema OK (${n} sentencias)`);
  } catch (e) {
    console.error('[db] no se pudo aplicar el esquema:', e.message);
  }
  app.listen(config.port, () => console.log(`Nuke Nation web en ${config.baseUrl} (puerto ${config.port})`));

  // Estado del servidor de juego: consulta en segundo plano cada 10 s
  require('./services/serverStatus').start();

  // Nombres y fotos de Steam de todos los jugadores: al arrancar y una vez por día
  const profiles = require('./services/profiles');
  setTimeout(() => profiles.syncAll().catch(() => {}), 30 * 1000);
  setInterval(() => profiles.syncAll().catch(() => {}), 24 * 60 * 60 * 1000);

  // Bot de Discord 24/7 (solo lectura de anuncios, reglas, info y VIP)
  require('./services/discord-bot').start();

  // Plan gratis de Render: el servicio se duerme tras 15 min sin visitas y con él el bot.
  // Un pedido propio cada 10 min a la dirección pública lo mantiene despierto.
  if (config.keepAwake && config.baseUrl.startsWith('https://')) {
    setInterval(() => {
      fetch(`${config.baseUrl}/health`, { signal: AbortSignal.timeout(15000) }).catch(() => {});
    }, 10 * 60 * 1000);
  }

  // Conciliacion de pagos pendientes (por si algun webhook no llega)
  setInterval(() => orders.reconcile().catch((e) => console.warn('[reconcile]', e.message)), 5 * 60 * 1000);
}

if (require.main === module) start();

module.exports = app;
