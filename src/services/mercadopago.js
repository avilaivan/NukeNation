// Mercado Pago - Checkout Pro (pagos en ARS)
// Docs: https://www.mercadopago.com.ar/developers/es/reference
const crypto = require('crypto');
const config = require('../config');

const API = 'https://api.mercadopago.com';

function enabled() {
  return !!config.mercadopago.accessToken;
}

async function mpFetch(path, opts = {}) {
  const res = await fetch(`${API}${path}`, {
    ...opts,
    headers: {
      Authorization: `Bearer ${config.mercadopago.accessToken}`,
      'Content-Type': 'application/json',
      ...(opts.headers || {}),
    },
    signal: AbortSignal.timeout(15000),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    const err = new Error(`MercadoPago ${res.status}: ${json.message || JSON.stringify(json)}`);
    err.status = res.status;
    throw err;
  }
  return json;
}

// Crea la preferencia de pago. Se excluyen medios en efectivo (ticket/atm) para que la
// acreditacion sea inmediata y se respete "un VIP a la vez".
async function createPreference(order, user) {
  const expiresAt = new Date(Date.now() + config.vip.pendingOrderMinutes * 60 * 1000);
  const body = {
    items: [{
      id: `vip-${order.vip_group}`,
      title: `VIP ${order.vip_group} Nuke Nation - ${order.days} días`,
      description: `VIP ${order.vip_group} para SteamID ${user.steamid64}`,
      quantity: 1,
      currency_id: 'ARS',
      unit_price: Number(order.amount),
      category_id: 'virtual_goods',
    }],
    external_reference: order.public_id,
    metadata: { steamid64: user.steamid64, order: order.public_id },
    statement_descriptor: 'NUKENATION VIP',
    notification_url: `${config.baseUrl}/webhooks/mercadopago?source_news=webhooks`,
    back_urls: {
      success: `${config.baseUrl}/pago/mercadopago/retorno`,
      pending: `${config.baseUrl}/pago/mercadopago/retorno`,
      failure: `${config.baseUrl}/pago/mercadopago/retorno`,
    },
    auto_return: 'approved',
    binary_mode: true, // solo aprobado o rechazado (sin "pendiente")
    payment_methods: {
      excluded_payment_types: [{ id: 'ticket' }, { id: 'atm' }],
      installments: 1,
    },
    expires: true,
    expiration_date_to: expiresAt.toISOString(),
  };
  const pref = await mpFetch('/checkout/preferences', {
    method: 'POST',
    headers: { 'X-Idempotency-Key': order.public_id },
    body: JSON.stringify(body),
  });
  return { id: pref.id, url: pref.init_point };
}

async function getPayment(paymentId) {
  return mpFetch(`/v1/payments/${encodeURIComponent(paymentId)}`);
}

async function searchPaymentsByReference(ref) {
  const q = new URLSearchParams({ external_reference: ref, sort: 'date_created', criteria: 'desc' });
  const json = await mpFetch(`/v1/payments/search?${q}`);
  return json.results || [];
}

// Valida la firma x-signature de los webhooks (si MP_WEBHOOK_SECRET esta configurado).
// https://www.mercadopago.com.ar/developers/es/docs/your-integrations/notifications/webhooks
function verifyWebhookSignature(req, dataId) {
  const secret = config.mercadopago.webhookSecret;
  if (!secret) return true; // sin secreto: igual se valida consultando el pago a la API
  const sig = req.get('x-signature') || '';
  const requestId = req.get('x-request-id') || '';
  const parts = Object.fromEntries(sig.split(',').map((p) => p.trim().split('=').map((s) => s.trim())));
  if (!parts.ts || !parts.v1) return false;
  const id = /^[a-z0-9]+$/i.test(String(dataId)) ? String(dataId).toLowerCase() : String(dataId);
  let manifest = '';
  if (id) manifest += `id:${id};`;
  if (requestId) manifest += `request-id:${requestId};`;
  manifest += `ts:${parts.ts};`;
  const hmac = crypto.createHmac('sha256', secret).update(manifest).digest('hex');
  try {
    return crypto.timingSafeEqual(Buffer.from(hmac), Buffer.from(parts.v1));
  } catch (_) {
    return false;
  }
}

module.exports = { enabled, createPreference, getPayment, searchPaymentsByReference, verifyWebhookSignature };
