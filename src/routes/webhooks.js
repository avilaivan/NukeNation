// Webhooks de Mercado Pago y PayPal (montados en /webhooks, sin sesion ni CSRF)
const express = require('express');
const { asyncH } = require('../middleware');
const orders = require('../services/orders');
const mp = require('../services/mercadopago');
const paypal = require('../services/paypal');
const audit = require('../services/audit');

const router = express.Router();

// ---------- Webhooks ----------
router.post('/mercadopago', asyncH(async (req, res) => {
  const type = req.query.type || req.query.topic || req.body?.type;
  const dataId = req.query['data.id'] || req.body?.data?.id || req.query.id;
  if (!dataId || !['payment'].includes(type)) return res.sendStatus(200);
  if (!mp.verifyWebhookSignature(req, dataId)) {
    await audit.log(null, 'mp_webhook_bad_signature', { dataId });
    return res.sendStatus(401);
  }
  try {
    // El webhook solo dispara la verificacion: los datos reales se leen de la API de MP
    const r = await orders.processMercadoPagoPayment(String(dataId));
    res.status(200).json({ ok: true, result: r.ok ? 'approved' : r.reason });
  } catch (e) {
    console.error('[mp webhook]', e.message);
    res.sendStatus(500); // MP reintenta
  }
}));

router.post('/paypal', asyncH(async (req, res) => {
  let verified = false;
  try { verified = await paypal.verifyWebhook(req); } catch (e) { console.warn('[paypal webhook verify]', e.message); }
  if (!verified) return res.sendStatus(401);
  const ev = req.body || {};
  try {
    if (ev.event_type === 'CHECKOUT.ORDER.APPROVED') {
      await orders.processPayPalOrder(ev.resource?.id);
    } else if (ev.event_type === 'PAYMENT.CAPTURE.COMPLETED') {
      const ppOrderId = ev.resource?.supplementary_data?.related_ids?.order_id;
      if (ppOrderId) await orders.processPayPalOrder(ppOrderId, { capture: false });
    }
    res.sendStatus(200);
  } catch (e) {
    console.error('[paypal webhook]', e.message);
    res.sendStatus(500);
  }
}));

module.exports = router;
