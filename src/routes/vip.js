// Compra de VIP, retornos de pago y webhooks
const express = require('express');
const config = require('../config');
const db = require('../db');
const { asyncH, flash, requireLogin } = require('../middleware');
const orders = require('../services/orders');
const vip = require('../services/vip');
const mp = require('../services/mercadopago');
const paypal = require('../services/paypal');
const discord = require('../services/discord');
const audit = require('../services/audit');
const content = require('../data/content');

const router = express.Router();

router.get('/vip', asyncH(async (req, res) => {
  let current = null;
  let pending = null;
  if (req.session.user) {
    current = await vip.getVip(req.session.user.account_id);
    pending = await orders.getPendingOrder(req.session.user.steamid64);
  }
  res.render('vip', {
    title: 'VIP Mítico | Nuke Nation',
    benefits: content.VIP_BENEFITS, faq: content.FAQ, price: config.vip,
    current, pending, mpEnabled: mp.enabled(), ppEnabled: paypal.enabled(),
    vipPosts: await discord.getChannelPosts(config.discord.vipChannelId),
  });
}));

router.post('/vip/comprar', requireLogin, asyncH(async (req, res) => {
  if (!config.vip.salesOpen) {
    flash(req, 'error', 'La venta de VIP está pausada por ahora. Estamos preparando un VIP nuevo.');
    return res.redirect('/vip');
  }
  const provider = req.body.provider === 'paypal' && paypal.enabled() ? 'paypal' : 'mercadopago';
  if (req.body.accept !== 'on') {
    flash(req, 'error', 'Tenés que aceptar las reglas del servidor para comprar.');
    return res.redirect('/vip');
  }
  try {
    const order = await orders.createOrder(req.session.user, provider);
    await audit.log(req.session.user.steamid64, 'order_created', { publicId: order.public_id, provider });
    return res.redirect(303, order.checkout_url);
  } catch (e) {
    if (e instanceof orders.OrderError) {
      flash(req, 'error', e.message);
      return res.redirect('/vip');
    }
    throw e;
  }
}));

router.post('/vip/cancelar', requireLogin, asyncH(async (req, res) => {
  const ok = await orders.cancelOrder(req.session.user.steamid64, String(req.body.order || ''));
  flash(req, ok ? 'success' : 'error', ok ? 'Compra cancelada. Ya podés iniciar una nueva.' : 'No se pudo cancelar la compra.');
  res.redirect('/vip');
}));

// ---------- Retornos del usuario ----------
router.get('/pago/mercadopago/retorno', asyncH(async (req, res) => {
  const paymentId = req.query.payment_id || req.query.collection_id;
  const ref = String(req.query.external_reference || '');
  if (paymentId && paymentId !== 'null') {
    try { await orders.processMercadoPagoPayment(String(paymentId)); } catch (e) { console.warn('[mp retorno]', e.message); }
  }
  if (!ref) return res.redirect('/vip');
  res.redirect(`/pago/resultado/${encodeURIComponent(ref)}`);
}));

router.get('/pago/paypal/retorno', asyncH(async (req, res) => {
  const token = String(req.query.token || '');
  const order = token ? await db.one("SELECT public_id FROM web_orders WHERE provider = 'paypal' AND provider_ref = ?", [token]) : null;
  if (!order) return res.redirect('/vip');
  try { await orders.processPayPalOrder(token); } catch (e) { console.warn('[paypal retorno]', e.message); }
  res.redirect(`/pago/resultado/${order.public_id}`);
}));

router.get('/pago/paypal/cancelado', asyncH(async (req, res) => {
  const token = String(req.query.token || '');
  if (token) {
    await db.query("UPDATE web_orders SET status = 'cancelled', provider_status = 'payer_cancelled' WHERE provider = 'paypal' AND provider_ref = ? AND status = 'pending'", [token]);
  }
  flash(req, 'error', 'Cancelaste el pago en PayPal. No se realizó ningún cobro.');
  res.redirect('/vip');
}));

router.get('/pago/resultado/:publicId', requireLogin, asyncH(async (req, res) => {
  const order = await db.one('SELECT * FROM web_orders WHERE public_id = ? AND steamid64 = ?', [req.params.publicId, req.session.user.steamid64]);
  if (!order) return res.status(404).render('error', { title: 'Orden no encontrada', message: 'No encontramos esa compra en tu cuenta.' });
  const current = await vip.getVip(req.session.user.account_id);
  res.render('payment-result', { title: 'Estado del pago | Nuke Nation', order, current });
}));

router.get('/api/orden/:publicId', requireLogin, asyncH(async (req, res) => {
  const order = await db.one('SELECT status FROM web_orders WHERE public_id = ? AND steamid64 = ?', [req.params.publicId, req.session.user.steamid64]);
  res.json({ status: order?.status || 'unknown' });
}));

module.exports = router;
