const crypto = require('crypto');
const users = require('./services/users');

// Token CSRF por sesion para todos los formularios POST (los webhooks quedan fuera)
function csrf(req, res, next) {
  // El token solo se crea con sesión iniciada (todos los formularios son de usuarios logueados).
  // Así las visitas anónimas, buscadores y el ping de KEEP_AWAKE no crean filas en web_sessions.
  if (!req.session.csrf && req.session.user) req.session.csrf = crypto.randomBytes(24).toString('hex');
  res.locals.csrf = req.session.csrf || '';
  // Formularios con archivo (multipart): el body todavía no está leído; la ruta lo valida con checkCsrf
  if (req.method === 'POST' && req.is('multipart/form-data')) return next();
  if (req.method === 'POST') {
    const sent = req.body?._csrf || req.get('x-csrf-token');
    const a = Buffer.from(String(sent || ''));
    const b = Buffer.from(String(req.session.csrf || ''));
    if (!b.length || a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
      return res.status(403).render('error', { title: 'Sesión expirada', message: 'El formulario expiró. Volvé a intentarlo.' });
    }
  }
  next();
}

function checkCsrf(req, sent) {
  const a = Buffer.from(String(sent || ''));
  const b = Buffer.from(String(req.session.csrf || ''));
  return b.length > 0 && a.length === b.length && crypto.timingSafeEqual(a, b);
}

function requireFounder(req, res, next) {
  if (!req.session.user || !users.isFounder(req.session.user.steamid64)) {
    return res.status(403).render('error', { title: 'Sin permiso', message: 'Solo el fundador puede hacer esto.' });
  }
  next();
}

function locals(req, res, next) {
  res.locals.user = req.session.user || null;
  res.locals.isAdmin = !!(req.session.user && users.isWebAdmin(req.session.user.steamid64));
  res.locals.isFounder = !!(req.session.user && users.isFounder(req.session.user.steamid64));
  res.locals.isStaff = !!(req.session.user && users.isStaff(req.session.user.steamid64));
  res.locals.path = req.path;
  res.locals.flash = req.session.flash || null;
  delete req.session.flash;
  next();
}

function flash(req, type, message) {
  req.session.flash = { type, message };
}

function requireLogin(req, res, next) {
  if (!req.session.user) {
    // Tras el login se vuelve a la página: un POST (p. ej. comprar VIP) vuelve a la sección, no al formulario
    req.session.returnTo = req.method === 'GET' ? req.originalUrl : (req.originalUrl.startsWith('/vip') ? '/vip' : '/');
    return res.redirect('/auth/steam');
  }
  next();
}

function requireAdmin(req, res, next) {
  if (!req.session.user || !users.isWebAdmin(req.session.user.steamid64)) {
    return res.status(404).render('error', { title: 'No encontrado', message: 'La página no existe.' });
  }
  next();
}

const asyncH = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

module.exports = { csrf, checkCsrf, locals, flash, requireLogin, requireAdmin, requireFounder, asyncH };
