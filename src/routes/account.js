// "Mi VIP": estado, historial y edicion de modulos (tabla nn_vip_prefs, compartida con el juego)
const express = require('express');
const { asyncH, flash, requireLogin } = require('../middleware');
const vip = require('../services/vip');
const orders = require('../services/orders');
const clientprefs = require('../services/clientprefs');
const audit = require('../services/audit');
const { MODULES, CCC } = require('../data/modules');

const router = express.Router();
router.use(requireLogin);

function allCookieNames() {
  const names = [CCC.prefix, CCC.chatColor, CCC.nameColor, CCC.prefixColor, CCC.enabled];
  for (const m of MODULES) {
    names.push(m.enabledCookie);
    if (m.valueCookie) names.push(m.valueCookie);
  }
  return names;
}

const intToHex = (v) => {
  const n = parseInt(v, 10);
  return Number.isFinite(n) && n >= 0 ? `#${n.toString(16).padStart(6, '0').slice(-6).toUpperCase()}` : null;
};

// El juego compara nombres sin distinguir mayúsculas y colores por R G B: se busca la opción equivalente
function matchOption(m, raw) {
  const v = String(raw || '').trim();
  if (!v) return '';
  const opts = m.options || [];
  const rgb = (x) => x.split(/\s+/).slice(0, 3).join(' ');
  const hit = opts.find((o) => o.value === v)
    || opts.find((o) => o.value.toLowerCase() === v.toLowerCase())
    || (m.mode === 'rgba' ? opts.find((o) => rgb(o.value) === rgb(v)) : null);
  return hit ? hit.value : v;
}

router.get('/', asyncH(async (req, res) => {
  const u = req.session.user;
  const [current, cookies, myOrders, pending, months] = await Promise.all([
    vip.getVip(u.account_id),
    clientprefs.getCookies(u.steamid64, allCookieNames()),
    orders.listForUser(u.steamid64),
    orders.getPendingOrder(u.steamid64),
    vip.monthsOf(u.steamid64),
  ]);
  const modules = MODULES.map((m) => ({
    ...m,
    enabled: cookies[m.enabledCookie] === '1',
    value: m.valueCookie ? matchOption(m, cookies[m.valueCookie]) : '',
  }));
  const ccc = {
    enabled: cookies[CCC.enabled] === '1',
    prefix: String(cookies[CCC.prefix] || '').trimEnd(),
    chat: intToHex(cookies[CCC.chatColor]),
    name: intToHex(cookies[CCC.nameColor]),
    prefixColor: intToHex(cookies[CCC.prefixColor]),
    presets: CCC.presets,
  };
  res.render('account', {
    title: 'Mi VIP | Nuke Nation', current, modules, ccc, orders: myOrders, pending, level: vip.levelFor(months),
  });
}));

async function requireActiveVip(req, res) {
  const current = await vip.getVip(req.session.user.account_id);
  if (!current.active) {
    flash(req, 'error', 'Necesitás VIP activo para modificar los módulos.');
    res.redirect('/mi-vip');
    return false;
  }
  return true;
}

router.post('/modulo/:key', asyncH(async (req, res) => {
  const m = MODULES.find((x) => x.key === req.params.key);
  if (!m) return res.redirect('/mi-vip');
  if (!(await requireActiveVip(req, res))) return;

  const values = { [m.enabledCookie]: req.body.enabled === 'on' ? '1' : '0' };
  if (m.valueCookie && req.body.value) {
    const opt = m.options.find((o) => o.value === req.body.value);
    if (!opt) {
      flash(req, 'error', 'Opción inválida.');
      return res.redirect(`/mi-vip#mod-${m.key}`);
    }
    values[m.valueCookie] = opt.value;
  }
  await clientprefs.setCookies(req.session.user.steamid64, values, m.key === 'smoke' ? clientprefs.ACCESS.public : clientprefs.ACCESS.protected);
  await audit.log(req.session.user.steamid64, 'module_update', { module: m.key, values });
  flash(req, 'success', `${m.title} guardado. En el servidor se aplica en unos segundos (si estás jugando, se ve desde la próxima ronda).`);
  res.redirect(`/mi-vip#mod-${m.key}`);
}));

router.post('/ccc', asyncH(async (req, res) => {
  if (!(await requireActiveVip(req, res))) return;
  const hexToInt = (h) => (/^#?[0-9a-f]{6}$/i.test(String(h || '')) ? String(parseInt(String(h).replace('#', ''), 16)) : '-1');
  // Sin caracteres de control (codigos de color del chat de Source) y maximo 20 caracteres
  const prefix = String(req.body.prefix || '').replace(/[\x00-\x1f\x7f]/g, '').trim().slice(0, 20);
  const values = {
    [CCC.enabled]: req.body.enabled === 'on' ? '1' : '0',
    [CCC.prefix]: prefix ? `${prefix} ` : '',
    [CCC.chatColor]: req.body.use_chat === 'on' ? hexToInt(req.body.chat) : '-1',
    [CCC.nameColor]: req.body.use_name === 'on' ? hexToInt(req.body.name) : '-1',
    [CCC.prefixColor]: req.body.use_prefix === 'on' ? hexToInt(req.body.prefix_color) : '-1',
  };
  await clientprefs.setCookies(req.session.user.steamid64, values, clientprefs.ACCESS.private);
  await audit.log(req.session.user.steamid64, 'ccc_update', values);
  flash(req, 'success', 'Colores de chat guardados. En el servidor se aplican en unos segundos.');
  res.redirect('/mi-vip#mod-ccc');
}));

module.exports = router;
