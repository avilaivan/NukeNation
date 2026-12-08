// Panel de administracion (solo admins con flag "z" o ADMIN_STEAMIDS)
const express = require('express');
const db = require('../db');
const { Readable } = require('stream');
const { asyncH, flash, requireAdmin, requireFounder, checkCsrf } = require('../middleware');
const vip = require('../services/vip');
const steam = require('../services/steam');
const discord = require('../services/discord');
const audit = require('../services/audit');

const router = express.Router();
router.use(requireAdmin);

router.get('/', asyncH(async (req, res) => {
  const [stats, tstats, recent, transfers, vips, logs] = await Promise.all([
    db.one(`SELECT
        SUM(status='approved') approved, SUM(status='pending') pending,
        SUM(CASE WHEN status='approved' AND currency='ARS' THEN amount ELSE 0 END) ars,
        SUM(CASE WHEN status='approved' AND currency='USD' THEN amount ELSE 0 END) usd,
        SUM(status='approved' AND approved_at > UTC_TIMESTAMP() - INTERVAL 30 DAY) last30
      FROM web_orders`),
    db.one(`SELECT COUNT(*) n,
        SUM(CASE WHEN currency='ARS' THEN amount ELSE 0 END) ars,
        SUM(CASE WHEN currency='USD' THEN amount ELSE 0 END) usd,
        SUM(paid_on > CURDATE() - INTERVAL 30 DAY) last30
      FROM web_transfers`).catch(() => ({})),
    db.query(`SELECT o.*, u.persona_name FROM web_orders o LEFT JOIN web_users u ON u.steamid64 = o.steamid64 ORDER BY o.id DESC LIMIT 40`),
    db.query(`SELECT t.id, t.steamid64, t.buyer, t.amount, t.currency, t.vip_group, t.days, t.paid_on, t.note, t.receipt_mime,
        t.receipt_name, t.vip_granted, t.created_by, t.created_at, u.persona_name
      FROM web_transfers t LEFT JOIN web_users u ON u.steamid64 = t.steamid64 ORDER BY t.paid_on DESC, t.id DESC LIMIT 100`).catch(() => []),
    db.query(`SELECT account_id, name, vip_group, expires FROM vip_users ORDER BY (expires = 0) DESC, expires DESC LIMIT 300`),
    db.query('SELECT * FROM web_audit ORDER BY id DESC LIMIT 30'),
  ]);
  const n = (v) => Number(v || 0);
  // Los totales suman Mercado Pago / PayPal (aprobadas) + transferencias cargadas a mano
  const totals = {
    approved: n(stats.approved) + n(tstats.n),
    last30: n(stats.last30) + n(tstats.last30),
    ars: n(stats.ars) + n(tstats.ars),
    usd: n(stats.usd) + n(tstats.usd),
    transfers: n(tstats.n), transfersArs: n(tstats.ars), transfersUsd: n(tstats.usd),
  };
  res.render('admin', {
    title: 'Admin | Nuke Nation', stats: totals, recent, transfers, logs, today: todayAR(),
    vips: vips.map((v) => ({ ...v, steamid64: steam.fromAccountId(v.account_id), info: vip.describe(v) })),
  });
}));

router.post('/vip', requireFounder, asyncH(async (req, res) => {
  const sid = await steam.resolveAnyId(req.body.target);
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

// ---------------------------------------------------------------- transferencias

const todayAR = () => new Date().toLocaleDateString('sv-SE', { timeZone: 'America/Argentina/Buenos_Aires' });
const MAX_RECEIPT = 5 * 1024 * 1024;
// Tipos aceptados, reconocidos por sus primeros bytes (no por lo que diga el navegador)
function sniff(buf) {
  if (buf.length > 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return 'image/jpeg';
  if (buf.length > 8 && buf.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (buf.length > 12 && buf.toString('latin1', 0, 4) === 'RIFF' && buf.toString('latin1', 8, 12) === 'WEBP') return 'image/webp';
  if (buf.length > 5 && buf.toString('latin1', 0, 5) === '%PDF-') return 'application/pdf';
  return null;
}

// Lee un formulario multipart con el parser que ya trae Node (sin dependencias), con tope de tamaño
async function readMultipart(req) {
  const len = Number(req.get('content-length') || 0);
  if (!len || len > MAX_RECEIPT + 64 * 1024) {
    req.resume();
    const e = new Error('too_big'); e.code = 'too_big'; throw e;
  }
  const request = new Request('http://local/upload', {
    method: 'POST', headers: { 'content-type': req.get('content-type') }, body: Readable.toWeb(req), duplex: 'half',
  });
  return request.formData();
}

router.post('/transferencias', asyncH(async (req, res) => {
  let form;
  try {
    form = await readMultipart(req);
  } catch (e) {
    flash(req, 'error', e.code === 'too_big' ? 'El comprobante supera los 5 MB.' : 'No se pudo leer el formulario.');
    return res.redirect('/admin#transferencias');
  }
  if (!checkCsrf(req, form.get('_csrf'))) {
    return res.status(403).render('error', { title: 'Sesión expirada', message: 'El formulario expiró. Volvé a intentarlo.' });
  }
  const back = (type, msg) => { flash(req, type, msg); res.redirect('/admin#transferencias'); };

  // Acepta "15000", "15000.50" o "15.000,50"
  const rawAmount = String(form.get('amount') || '').trim();
  const amount = Number(rawAmount.includes(',') ? rawAmount.replace(/\./g, '').replace(',', '.') : rawAmount);
  if (!(amount > 0 && amount < 100000000)) return back('error', 'Poné un monto válido.');
  const currency = form.get('currency') === 'USD' ? 'USD' : 'ARS';
  const paidOn = /^\d{4}-\d{2}-\d{2}$/.test(form.get('paid_on') || '') ? form.get('paid_on') : todayAR();
  const buyer = String(form.get('buyer') || '').trim().slice(0, 80);
  const note = String(form.get('note') || '').trim().slice(0, 500);
  const target = String(form.get('target') || '').trim();
  const sid = target ? await steam.resolveAnyId(target) : null;
  if (target && !sid) return back('error', 'SteamID inválido. Usá SteamID64, STEAM_0:X:Y o link de perfil, o dejalo vacío.');
  if (!sid && !buyer) return back('error', 'Indicá el jugador o el nombre de quien pagó.');
  const group = form.get('group') ? vip.normalizeGroup(form.get('group')) : null;
  const days = group ? Math.max(1, Math.min(3650, parseInt(form.get('days'), 10) || 31)) : null;

  let receipt = null; let mime = null; let fileName = null;
  const file = form.get('receipt');
  if (file && typeof file === 'object' && file.size > 0) {
    if (file.size > MAX_RECEIPT) return back('error', 'El comprobante supera los 5 MB.');
    receipt = Buffer.from(await file.arrayBuffer());
    mime = sniff(receipt);
    if (!mime) return back('error', 'El comprobante tiene que ser una imagen (JPG, PNG, WEBP) o un PDF.');
    fileName = String(file.name || 'comprobante').replace(/[^\w.\- ]+/g, '_').slice(0, 120);
  }

  // Dar el VIP en el mismo paso: solo el fundador
  const founder = res.locals.isFounder;
  const grant = founder && sid && group && form.get('grant') === '1';
  let result = null;
  if (grant) {
    const summary = await steam.getPlayerSummary(sid);
    result = await vip.grantVip({ accountId: steam.toAccountId(sid), name: summary?.name || buyer || 'transferencia', days, group });
    await db.query(
      "INSERT INTO web_vip_history (steamid64, vip_group, days, source, granted_by, expires_after) VALUES (?, ?, ?, 'admin', ?, ?)",
      [sid, group, days, req.session.user.steamid64, result.expires || 0],
    );
  }

  const r = await db.query(
    `INSERT INTO web_transfers (steamid64, buyer, amount, currency, vip_group, days, paid_on, note, receipt, receipt_mime, receipt_name, vip_granted, created_by)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    [sid, buyer, amount.toFixed(2), currency, group, days, paidOn, note, receipt, mime, fileName, grant ? 1 : 0, req.session.user.steamid64],
  );
  await audit.log(req.session.user.steamid64, 'admin_transfer_add', {
    id: r.insertId, target: sid, buyer, amount, currency, group, days, receipt: !!receipt, vip: grant ? result : null,
  });
  back('success', `Transferencia registrada${grant ? ' y VIP acreditado' : ''}.`);
}));

router.get('/transferencias/:id/comprobante', asyncH(async (req, res) => {
  const row = await db.one('SELECT receipt, receipt_mime, receipt_name FROM web_transfers WHERE id = ?', [parseInt(req.params.id, 10) || 0]);
  if (!row || !row.receipt) return res.status(404).render('error', { title: 'No encontrado', message: 'Esta transferencia no tiene comprobante.' });
  res.set({
    'Content-Type': row.receipt_mime,
    'Content-Disposition': `inline; filename="${row.receipt_name || 'comprobante'}"`,
    'Cache-Control': 'private, no-store',
    'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': "default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; sandbox",
  });
  res.send(row.receipt);
}));

router.post('/transferencias/:id/borrar', requireFounder, asyncH(async (req, res) => {
  const id = parseInt(req.params.id, 10) || 0;
  const row = await db.one('SELECT id, steamid64, buyer, amount, currency, paid_on FROM web_transfers WHERE id = ?', [id]);
  if (row) {
    await db.query('DELETE FROM web_transfers WHERE id = ?', [id]);
    await audit.log(req.session.user.steamid64, 'admin_transfer_delete', row);
  }
  flash(req, 'success', 'Transferencia eliminada. El VIP, si se había dado, no se toca.');
  res.redirect('/admin#transferencias');
}));

module.exports = router;
