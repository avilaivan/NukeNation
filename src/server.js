const path = require('path');
const express = require('express');
const session = require('express-session');
const MySQLStore = require('express-mysql-session')(session);
const helmet = require('helmet');
const compression = require('compression');
const rateLimit = require('express-rate-limit');

const config = require('./config');
const { pool } = require('./db');
const { migrate } = require('./migrate');
const { csrf, locals } = require('./middleware');
const orders = require('./services/orders');
const helpers = require('./helpers');

const app = express();
app.set('trust proxy', 1); // Render esta detras de un proxy (necesario para cookies "secure")
app.set('view engine', 'ejs');
app.set('views', path.join(__dirname, '..', 'views'));
app.disable('x-powered-by');
Object.assign(app.locals, helpers, { config });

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
app.use(express.static(path.join(__dirname, '..', 'public'), { maxAge: config.isProd ? '7d' : 0 }));

// Webhooks: JSON crudo, sin sesion ni CSRF
const webhookLimiter = rateLimit({ windowMs: 60 * 1000, limit: 120 });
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

app.use(csrf);
app.use(locals);

const authLimiter = rateLimit({ windowMs: 10 * 60 * 1000, limit: 40 });
const buyLimiter = rateLimit({ windowMs: 10 * 60 * 1000, limit: 15 });
app.use('/auth', authLimiter, require('./routes/auth'));
app.use('/vip/comprar', buyLimiter);
app.use('/', require('./routes/vip'));
app.use('/mi-vip', require('./routes/account'));
app.use('/admin', require('./routes/admin'));
app.use('/', require('./routes/public'));

app.use((req, res) => {
  res.status(404).render('error', { title: 'No encontrado', message: 'La página que buscás no existe.' });
});

// eslint-disable-next-line no-unused-vars
app.use((err, req, res, next) => {
  console.error('[error]', req.method, req.originalUrl, err);
  res.status(500).render('error', { title: 'Error', message: 'Algo salió mal. Intentá de nuevo en unos minutos.' });
});

async function start() {
  try {
    const n = await migrate();
    console.log(`[db] esquema OK (${n} sentencias)`);
  } catch (e) {
    console.error('[db] no se pudo aplicar el esquema:', e.message);
  }
  app.listen(config.port, () => console.log(`Nuke Nation web en ${config.baseUrl} (puerto ${config.port})`));

  // Conciliacion de pagos pendientes (por si algun webhook no llega)
  setInterval(() => orders.reconcile().catch((e) => console.warn('[reconcile]', e.message)), 5 * 60 * 1000);
}

if (require.main === module) start();

module.exports = app;
