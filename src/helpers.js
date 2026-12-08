// Helpers disponibles en todas las vistas EJS
const TZ = 'America/Argentina/Buenos_Aires';

function fmtDate(d, withTime = false) {
  if (!d) return '-';
  const date = typeof d === 'number' ? new Date(d * 1000) : new Date(d);
  return date.toLocaleString('es-AR', {
    timeZone: TZ, day: '2-digit', month: 'short', year: 'numeric',
    ...(withTime ? { hour: '2-digit', minute: '2-digit' } : {}),
  });
}

function timeAgo(d) {
  const date = typeof d === 'number' ? new Date(d * 1000) : new Date(d);
  const s = Math.floor((Date.now() - date.getTime()) / 1000);
  if (s < 60) return 'hace instantes';
  if (s < 3600) return `hace ${Math.floor(s / 60)} min`;
  if (s < 86400) return `hace ${Math.floor(s / 3600)} h`;
  if (s < 86400 * 30) return `hace ${Math.floor(s / 86400)} d`;
  return fmtDate(date);
}

function fmtNumber(n) {
  return Number(n || 0).toLocaleString('es-AR');
}

function fmtMoney(amount, currency) {
  return currency === 'USD'
    ? `US$ ${Number(amount).toFixed(2)}`
    : `$ ${Number(amount).toLocaleString('es-AR', { maximumFractionDigits: 0 })}`;
}

function fmtDuration(sec) {
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  return h ? `${h}h ${m}m` : `${m}m`;
}

const STATUS_LABEL = {
  pending: 'Pendiente', approved: 'Aprobado', rejected: 'Rechazado', cancelled: 'Cancelado', expired: 'Expirado',
};

function flagEmoji(cc) {
  if (!cc || cc.length !== 2) return '';
  return String.fromCodePoint(...[...cc.toUpperCase()].map((c) => 0x1f1e6 + c.charCodeAt(0) - 65));
}

// Bandera del país de Steam (loccountrycode). Windows no dibuja los emojis de banderas
// (muestra "FR"), así que se usa la imagen SVG de flagcdn.com con el emoji como alt.
let regionNames = null;
try { regionNames = new Intl.DisplayNames(['es'], { type: 'region' }); } catch (_) { /* sin ICU */ }
const escAttr = (v) => String(v).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
function countryName(cc) {
  if (!cc || !/^[A-Za-z]{2}$/.test(cc)) return '';
  try { return regionNames?.of(cc.toUpperCase()) || cc.toUpperCase(); } catch (_) { return cc.toUpperCase(); }
}
function flag(cc, cls = '') {
  if (!cc || !/^[A-Za-z]{2}$/.test(cc)) return '';
  const name = escAttr(countryName(cc));
  return `<img class="flag${cls ? ` ${cls}` : ''}" src="https://flagcdn.com/${cc.toLowerCase()}.svg" alt="${flagEmoji(cc)}" title="${name}" width="20" height="15" loading="lazy" decoding="async">`;
}

// Píldora de puntos estilo "Premier": el color sube por franjas que arrancan en el primer
// rango de cada grupo (ver src/data/ranks.js). La franja dorada corresponde a Élite Global.
const { PREMIER_STEPS } = require('./data/ranks');
function premierClass(points) {
  const p = Number(points) || 0;
  return PREMIER_STEPS.find(([min]) => p >= min)[1];
}

module.exports = { premierClass, fmtDate, timeAgo, fmtNumber, fmtMoney, fmtDuration, STATUS_LABEL, flagEmoji, flag, countryName };
