// PayPal Orders v2 (pagos en USD)
// Docs: https://developer.paypal.com/docs/api/orders/v2/
const config = require('../config');

const API = () => (config.paypal.mode === 'live' ? 'https://api-m.paypal.com' : 'https://api-m.sandbox.paypal.com');

function enabled() {
  return !!(config.paypal.enabled && config.paypal.clientId && config.paypal.clientSecret);
}

let token = { value: null, exp: 0 };
async function accessToken() {
  if (token.value && Date.now() < token.exp - 60000) return token.value;
  const auth = Buffer.from(`${config.paypal.clientId}:${config.paypal.clientSecret}`).toString('base64');
  const res = await fetch(`${API()}/v1/oauth2/token`, {
    method: 'POST',
    headers: { Authorization: `Basic ${auth}`, 'Content-Type': 'application/x-www-form-urlencoded' },
    body: 'grant_type=client_credentials',
    signal: AbortSignal.timeout(15000),
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`PayPal auth ${res.status}: ${json.error_description || ''}`);
  token = { value: json.access_token, exp: Date.now() + json.expires_in * 1000 };
  return token.value;
}

async function ppFetch(path, opts = {}) {
  const res = await fetch(`${API()}${path}`, {
    ...opts,
    headers: {
      Authorization: `Bearer ${await accessToken()}`,
      'Content-Type': 'application/json',
      ...(opts.headers || {}),
    },
    signal: AbortSignal.timeout(20000),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    const err = new Error(`PayPal ${res.status}: ${json.message || json.name || ''} ${JSON.stringify(json.details || '')}`);
    err.status = res.status;
    err.body = json;
    throw err;
  }
  return json;
}

async function createOrder(order, user) {
  const body = {
    intent: 'CAPTURE',
    purchase_units: [{
      reference_id: order.public_id,
      custom_id: order.public_id,
      description: `VIP ${order.vip_group} Nuke Nation - ${order.days} dias (SteamID ${user.steamid64})`.slice(0, 127),
      amount: { currency_code: 'USD', value: Number(order.amount).toFixed(2) },
    }],
    payment_source: {
      paypal: {
        experience_context: {
          brand_name: 'Nuke Nation',
          shipping_preference: 'NO_SHIPPING',
          user_action: 'PAY_NOW',
          locale: 'es-AR',
          return_url: `${config.baseUrl}/pago/paypal/retorno`,
          cancel_url: `${config.baseUrl}/pago/paypal/cancelado`,
        },
      },
    },
  };
  const json = await ppFetch('/v2/checkout/orders', {
    method: 'POST',
    headers: { 'PayPal-Request-Id': order.public_id },
    body: JSON.stringify(body),
  });
  const link = (json.links || []).find((l) => l.rel === 'payer-action' || l.rel === 'approve');
  return { id: json.id, url: link?.href };
}

async function getOrder(id) {
  return ppFetch(`/v2/checkout/orders/${encodeURIComponent(id)}`);
}

async function captureOrder(id) {
  try {
    return await ppFetch(`/v2/checkout/orders/${encodeURIComponent(id)}/capture`, {
      method: 'POST',
      headers: { 'PayPal-Request-Id': `cap-${id}` },
      body: '{}',
    });
  } catch (e) {
    // Ya capturada antes (webhook o reintento): devolver el estado actual
    if (e.status === 422 && JSON.stringify(e.body || '').includes('ORDER_ALREADY_CAPTURED')) return getOrder(id);
    throw e;
  }
}

// Extrae datos utiles de una orden capturada
function captureInfo(ppOrder) {
  const pu = (ppOrder.purchase_units || [])[0] || {};
  const cap = (pu.payments?.captures || [])[0] || null;
  return {
    orderStatus: ppOrder.status,
    customId: pu.custom_id || pu.reference_id,
    captureId: cap?.id || null,
    captureStatus: cap?.status || null,
    amount: Number(cap?.amount?.value ?? pu.amount?.value ?? 0),
    currency: cap?.amount?.currency_code || pu.amount?.currency_code,
    payerEmail: ppOrder.payer?.email_address || null,
  };
}

async function verifyWebhook(req) {
  if (!config.paypal.webhookId) return false;
  const body = {
    auth_algo: req.get('paypal-auth-algo'),
    cert_url: req.get('paypal-cert-url'),
    transmission_id: req.get('paypal-transmission-id'),
    transmission_sig: req.get('paypal-transmission-sig'),
    transmission_time: req.get('paypal-transmission-time'),
    webhook_id: config.paypal.webhookId,
    webhook_event: req.body,
  };
  const json = await ppFetch('/v1/notifications/verify-webhook-signature', { method: 'POST', body: JSON.stringify(body) });
  return json.verification_status === 'SUCCESS';
}

module.exports = { enabled, createOrder, getOrder, captureOrder, captureInfo, verifyWebhook };
