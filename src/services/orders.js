// Ordenes de compra de VIP: creacion (1 a la vez), acreditacion idempotente y conciliacion
const crypto = require('crypto');
const db = require('../db');
const config = require('../config');
const vip = require('./vip');
const mp = require('./mercadopago');
const paypal = require('./paypal');
const audit = require('./audit');
const steam = require('./steam');

class OrderError extends Error {}

const PRICES = {
  mercadopago: { currency: 'ARS', amount: () => config.vip.priceArs },
  paypal: { currency: 'USD', amount: () => config.vip.priceUsd },
};

function newPublicId() {
  return `NN${Date.now().toString(36).toUpperCase()}${crypto.randomBytes(6).toString('hex').toUpperCase()}`.slice(0, 24);
}

async function getPendingOrder(steamid64) {
  return db.one(
    `SELECT * FROM web_orders WHERE steamid64 = ? AND status = 'pending'
       AND created_at > (UTC_TIMESTAMP() - INTERVAL ? MINUTE)
     ORDER BY id DESC LIMIT 1`,
    [steamid64, config.vip.pendingOrderMinutes],
  );
}

const creating = new Set(); // usuarios con una orden creándose (evita doble clic)

async function createOrder(user, provider) {
  if (creating.has(user.steamid64)) throw new OrderError('Tu compra ya se está iniciando, esperá unos segundos.');
  creating.add(user.steamid64);
  try {
    return await createOrderUnlocked(user, provider);
  } finally {
    creating.delete(user.steamid64);
  }
}

async function createOrderUnlocked(user, provider) {
  if (!config.vip.salesOpen) throw new OrderError('La venta de VIP está pausada por ahora. Estamos preparando un VIP nuevo: atento a los anuncios en Discord.');
  const price = PRICES[provider];
  if (!price) throw new OrderError('Medio de pago inválido.');
  if (provider === 'mercadopago' && !mp.enabled()) throw new OrderError('Mercado Pago no está configurado todavía.');
  if (provider === 'paypal' && !paypal.enabled()) throw new OrderError('PayPal no está configurado todavía.');

  const current = await vip.getVip(user.account_id);
  if (current.active && current.permanent) throw new OrderError('Ya tenés VIP permanente, no necesitás comprar.');

  // Regla: un solo VIP (1 mes) por compra y una compra en curso a la vez
  const pending = await getPendingOrder(user.steamid64);
  if (pending) {
    const err = new OrderError('Ya tenés una compra en curso. Terminala o cancelala antes de iniciar otra.');
    err.pending = pending;
    throw err;
  }

  const order = {
    public_id: newPublicId(),
    steamid64: user.steamid64,
    account_id: user.account_id,
    provider,
    currency: price.currency,
    amount: price.amount(),
    vip_group: config.vip.group,
    days: config.vip.days,
  };
  const res = await db.query(
    `INSERT INTO web_orders (public_id, steamid64, account_id, steam2, provider, currency, amount, vip_group, days)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    [order.public_id, order.steamid64, order.account_id, steam.toSteam2(order.steamid64, 'STEAM_0'), order.provider, order.currency, order.amount, order.vip_group, order.days],
  );
  order.id = res.insertId;

  try {
    const checkout = provider === 'mercadopago'
      ? await mp.createPreference(order, user)
      : await paypal.createOrder(order, user);
    if (!checkout.url) throw new Error('El proveedor no devolvió URL de pago');
    await db.query('UPDATE web_orders SET provider_ref = ?, checkout_url = ? WHERE id = ?', [checkout.id, checkout.url, order.id]);
    return { ...order, provider_ref: checkout.id, checkout_url: checkout.url };
  } catch (e) {
    await db.query("UPDATE web_orders SET status = 'cancelled', provider_status = ? WHERE id = ?", ['create_error', order.id]);
    console.error('[orders] error creando checkout:', e.message);
    throw new OrderError('No pudimos iniciar el pago. Probá de nuevo en unos minutos.');
  }
}

async function cancelOrder(steamid64, publicId) {
  const r = await db.query(
    "UPDATE web_orders SET status = 'cancelled', provider_status = 'user_cancelled' WHERE public_id = ? AND steamid64 = ? AND status = 'pending'",
    [publicId, steamid64],
  );
  return r.affectedRows === 1;
}

/**
 * Acredita una orden pagada. Idempotente: solo la primera llamada que cambia el estado a
 * 'approved' acredita el VIP; webhooks repetidos o el retorno del usuario no duplican.
 */
async function fulfill({ publicId, provider, paymentId, amount, currency, providerStatus, payerEmail }) {
  const order = await db.one('SELECT * FROM web_orders WHERE public_id = ? AND provider = ?', [publicId, provider]);
  if (!order) {
    await audit.log(null, 'payment_unknown_order', { publicId, provider, paymentId });
    return { ok: false, reason: 'orden_inexistente' };
  }
  if (order.status === 'approved') return { ok: true, already: true, order };

  // Validar monto y moneda contra lo que cobramos
  if (currency !== order.currency || Number(amount) + 0.009 < Number(order.amount)) {
    await db.query("UPDATE web_orders SET status = 'rejected', provider_status = 'amount_mismatch', provider_payment_id = ? WHERE id = ? AND status <> 'approved'",
      [paymentId, order.id]);
    await audit.log(order.steamid64, 'payment_amount_mismatch', { publicId, amount, currency, expected: order.amount });
    return { ok: false, reason: 'monto_invalido' };
  }

  let upd;
  try {
    upd = await db.query(
      `UPDATE web_orders SET status = 'approved', provider_payment_id = ?, provider_status = ?, payer_email = ?, approved_at = UTC_TIMESTAMP()
       WHERE id = ? AND status <> 'approved'`,
      [paymentId, providerStatus, payerEmail || null, order.id],
    );
  } catch (e) {
    if (e.code === 'ER_DUP_ENTRY') return { ok: true, already: true, order }; // mismo pago ya usado
    throw e;
  }
  if (upd.affectedRows !== 1) return { ok: true, already: true, order };

  const user = await db.one('SELECT persona_name FROM web_users WHERE steamid64 = ?', [order.steamid64]);
  const result = await vip.grantVip({ accountId: order.account_id, name: user?.persona_name, days: order.days, group: order.vip_group });

  await db.query('UPDATE web_orders SET vip_expires_after = ? WHERE id = ?', [result.expires || 0, order.id]);
  await db.query(
    `INSERT IGNORE INTO web_vip_history (steamid64, order_id, vip_group, days, source, expires_after) VALUES (?, ?, ?, ?, 'purchase', ?)`,
    [order.steamid64, order.id, order.vip_group, order.days, result.expires || 0],
  );
  await audit.log(order.steamid64, 'vip_purchase', { publicId, provider, paymentId, amount, currency, expires: result.expires });
  return { ok: true, order, vip: result };
}

async function markFailed(publicId, provider, providerStatus) {
  await db.query(
    "UPDATE web_orders SET status = 'rejected', provider_status = ? WHERE public_id = ? AND provider = ? AND status = 'pending'",
    [providerStatus, publicId, provider],
  );
}

// ---- Procesamiento por proveedor ----
async function processMercadoPagoPayment(paymentId) {
  const p = await mp.getPayment(paymentId);
  const publicId = p.external_reference;
  if (!publicId) return { ok: false, reason: 'sin_referencia' };
  if (p.status === 'approved') {
    return fulfill({
      publicId, provider: 'mercadopago', paymentId: String(p.id), amount: p.transaction_amount,
      currency: p.currency_id, providerStatus: `${p.status}/${p.status_detail}`, payerEmail: p.payer?.email,
    });
  }
  if (['rejected', 'cancelled', 'refunded', 'charged_back'].includes(p.status)) {
    await markFailed(publicId, 'mercadopago', `${p.status}/${p.status_detail}`);
    if (['refunded', 'charged_back'].includes(p.status)) {
      // Pago devuelto después de acreditar el VIP: se avisa en el registro del admin (no se quita solo)
      const o = await db.one("SELECT steamid64, status FROM web_orders WHERE public_id = ? AND provider = 'mercadopago'", [publicId]);
      if (o?.status === 'approved') {
        await audit.log(o.steamid64, 'payment_reversed', { publicId, paymentId: String(p.id), status: p.status });
        console.warn(`[pagos] pago ${p.id} (${publicId}) ${p.status}: revisar el VIP en /admin`);
      }
    }
  }
  return { ok: false, reason: p.status, publicId };
}

async function processPayPalOrder(ppOrderId, { capture = true } = {}) {
  let ppOrder = await paypal.getOrder(ppOrderId);
  if (ppOrder.status === 'APPROVED' && capture) ppOrder = await paypal.captureOrder(ppOrderId);
  const info = paypal.captureInfo(ppOrder);
  if (ppOrder.status === 'COMPLETED' && info.captureStatus === 'COMPLETED') {
    return fulfill({
      publicId: info.customId, provider: 'paypal', paymentId: info.captureId, amount: info.amount,
      currency: info.currency, providerStatus: 'COMPLETED', payerEmail: info.payerEmail,
    });
  }
  if (['VOIDED'].includes(ppOrder.status) || ['DECLINED', 'FAILED'].includes(info.captureStatus)) {
    await markFailed(info.customId, 'paypal', info.captureStatus || ppOrder.status);
  }
  return { ok: false, reason: info.captureStatus || ppOrder.status, publicId: info.customId };
}

// Conciliacion periodica: revisa ordenes pendientes por si un webhook no llego, y expira viejas
async function reconcile() {
  const pend = await db.query(
    `SELECT * FROM web_orders WHERE status = 'pending' AND provider_ref IS NOT NULL
       AND created_at > (UTC_TIMESTAMP() - INTERVAL 2 DAY) ORDER BY id LIMIT 50`,
  );
  for (const o of pend) {
    try {
      if (o.provider === 'mercadopago' && mp.enabled()) {
        const pays = await mp.searchPaymentsByReference(o.public_id);
        const approved = pays.find((p) => p.status === 'approved');
        if (approved) await processMercadoPagoPayment(approved.id);
      } else if (o.provider === 'paypal' && paypal.enabled()) {
        await processPayPalOrder(o.provider_ref);
      }
    } catch (e) {
      console.warn(`[reconcile] ${o.public_id}:`, e.message);
    }
  }
  await db.query(
    `UPDATE web_orders SET status = 'expired' WHERE status = 'pending'
       AND created_at < (UTC_TIMESTAMP() - INTERVAL ? MINUTE)`,
    [config.vip.pendingOrderMinutes + 60],
  );
}

async function listForUser(steamid64, limit = 20) {
  return db.query(
    `SELECT public_id, provider, currency, amount, status, days, vip_group, created_at, approved_at
     FROM web_orders WHERE steamid64 = ? ORDER BY id DESC LIMIT ?`,
    [steamid64, limit],
  );
}

module.exports = {
  OrderError, PRICES, createOrder, cancelOrder, getPendingOrder, fulfill,
  processMercadoPagoPayment, processPayPalOrder, reconcile, listForUser,
};
