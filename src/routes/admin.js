// Panel de administracion (solo admins con flag "z" o ADMIN_STEAMIDS)
const express = require('express');
const db = require('../db');
const { asyncH, flash, requireAdmin } = require('../middleware');
const vip = require('../services/vip');
const steam = require('../services/steam');
const discord = require('../services/discord');
const audit = require('../services/audit');

const router = express.Router();
router.use(requireAdmin);

router.get('/', asyncH(async (req, res) => {
  const [stats, recent, vips, logs] = await Promise.all([
    db.one(`SELECT
        SUM(status='approved') approved, SUM(status='pending') pending,
        SUM(CASE WHEN status='approved' AND currency='ARS' THEN amount ELSE 0 END) ars,
        SUM(CASE WHEN status='approved' AND currency='USD' THEN amount ELSE 0 END) usd,
        SUM(status='approved' AND approved_at > UTC_TIMESTAMP() - INTERVAL 30 DAY) last30
      FROM web_orders`),
    db.query(`SELECT o.*, u.persona_name FROM web_orders o LEFT JOIN web_users u ON u.steamid64 = o.steamid64 ORDER BY o.id DESC LIMIT 40`),
    db.query(`SELECT account_id, name, vip_group, expires FROM vip_users ORDER BY (expires = 0) DESC, expires DESC LIMIT 300`),
    db.query('SELECT * FROM web_audit ORDER BY id DESC LIMIT 30'),
  ]);
  res.render('admin', {
    title: 'Admin | Nuke Nation', stats, recent, logs,
    vips: vips.map((v) => ({ ...v, steamid64: steam.fromAccountId(v.account_id), info: vip.describe(v) })),
  });
}));

function parseTarget(input) {
  const s = String(input || '').trim();
  if (steam.isSteamId64(s)) return s;
  const fromS2 = steam.fromSteam2(s);
  if (fromS2) return fromS2;
  const m = /profiles\/(7656119\d{10})/.exec(s);
  return m ? m[1] : null;
}

router.post('/vip', asyncH(async (req, res) => {
  const sid = parseTarget(req.body.target);
  if (!sid) {
    flash(req, 'error', 'SteamID inválido. Usá SteamID64, STEAM_0:X:Y o link de perfil.');
    return res.redirect('/admin');
  }
  const accountId = steam.toAccountId(sid);
  const action = req.body.action;
  const group = vip.normalizeGroup(req.body.group || 'Mítico');
  const summary = await steam.getPlayerSummary(sid);
  const name = summary?.name || 'web-admin';
  let result;
  if (action === 'remove') {
    await vip.removeVip(accountId);
  } else if (action === 'permanent') {
    result = await vip.setVip({ accountId, name, group, expires: 0 });
  } else {
    const days = Math.max(1, Math.min(3650, parseInt(req.body.days, 10) || 31));
    result = await vip.grantVip({ accountId, name, days, group });
    await db.query(
      "INSERT INTO web_vip_history (steamid64, vip_group, days, source, granted_by, expires_after) VALUES (?, ?, ?, 'admin', ?, ?)",
      [sid, group, days, req.session.user.steamid64, result.expires || 0],
    );
  }
  await audit.log(req.session.user.steamid64, `admin_vip_${action || 'add'}`, { target: sid, group, days: req.body.days, result });
  flash(req, 'success', `VIP actualizado para ${name} (${steam.toSteam2(sid)}).`);
  res.redirect('/admin');
}));

router.post('/noticias', asyncH(async (req, res) => {
  const title = String(req.body.title || '').trim().slice(0, 160);
  const body = String(req.body.body || '').trim().slice(0, 8000);
  const image = String(req.body.image_url || '').trim();
  if (!title || !body) {
    flash(req, 'error', 'Título y contenido son obligatorios.');
    return res.redirect('/admin');
  }
  await db.query('INSERT INTO web_news (title, body, image_url, author) VALUES (?, ?, ?, ?)', [
    title, body, /^https:\/\//.test(image) ? image.slice(0, 255) : null, req.session.user.name,
  ]);
  discord.clearNewsCache();
  flash(req, 'success', 'Noticia publicada.');
  res.redirect('/admin');
}));

router.post('/noticias/:id/borrar', asyncH(async (req, res) => {
  await db.query('DELETE FROM web_news WHERE id = ?', [parseInt(req.params.id, 10) || 0]);
  discord.clearNewsCache();
  flash(req, 'success', 'Noticia eliminada.');
  res.redirect('/noticias');
}));

module.exports = router;
