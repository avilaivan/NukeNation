// Bot de Discord 24/7: se conecta al gateway, aparece "en línea" y escucha los canales
// configurados (anuncios, reglas, info del servidor, VIP). Cuando alguien publica, edita o
// borra un mensaje ahí, invalida la caché de esa sección y la web muestra el cambio al instante.
// Solo lee: no escribe ni modera. No tiene relación con los pagos.
// Usa el WebSocket nativo de Node 22, sin dependencias.
const config = require('../config');
const discord = require('./discord');

const GATEWAY = 'wss://gateway.discord.gg/?v=10&encoding=json';
// GUILDS (1) + GUILD_MESSAGES (512) + MESSAGE_CONTENT (32768)
const INTENTS = 1 | 512 | 32768;
// Errores que no se arreglan reconectando
const FATAL = { 4004: 'token inválido', 4010: 'shard inválido', 4011: 'requiere sharding', 4012: 'versión de API inválida', 4013: 'intents inválidos', 4014: 'falta activar "Message Content Intent" en el portal de Discord' };
const WATCHED_EVENTS = new Set(['MESSAGE_CREATE', 'MESSAGE_UPDATE', 'MESSAGE_DELETE', 'MESSAGE_DELETE_BULK']);

const state = { ws: null, seq: null, sessionId: null, resumeUrl: null, hb: null, acked: true, retries: 0, online: false, user: null, stopped: false };

function send(op, d) {
  if (state.ws && state.ws.readyState === 1) state.ws.send(JSON.stringify({ op, d }));
}

function identify() {
  send(2, {
    token: config.discord.botToken,
    intents: INTENTS,
    properties: { os: 'linux', browser: 'nukenation-web', device: 'nukenation-web' },
    presence: { status: 'online', afk: false, since: null, activities: [{ name: 'los anuncios de Nuke Nation', type: 3 }] },
  });
}

function heartbeat() {
  if (!state.acked) { // el gateway no respondió el último latido: conexión zombie
    state.ws?.close(4000, 'sin heartbeat ack');
    return;
  }
  state.acked = false;
  send(1, state.seq);
}

function onDispatch(t, d) {
  if (t === 'READY') {
    state.sessionId = d.session_id;
    state.resumeUrl = d.resume_gateway_url;
    state.user = d.user;
    state.online = true;
    state.retries = 0;
    console.log(`[bot] en línea como ${d.user.username}; escuchando ${discord.watchedChannels().length} canales`);
  } else if (t === 'RESUMED') {
    state.online = true;
    state.retries = 0;
  } else if (WATCHED_EVENTS.has(t) && d?.channel_id && discord.watchedChannels().includes(d.channel_id)) {
    discord.invalidateChannel(d.channel_id);
    console.log(`[bot] ${t} en canal ${d.channel_id}: sección actualizada`);
  }
}

function connect(resume = false) {
  if (state.stopped) return;
  const url = resume && state.resumeUrl ? `${state.resumeUrl}/?v=10&encoding=json` : GATEWAY;
  const ws = new WebSocket(url);
  state.ws = ws;

  ws.addEventListener('message', (ev) => {
    const msg = JSON.parse(ev.data);
    if (msg.s != null) state.seq = msg.s;
    switch (msg.op) {
      case 10: // HELLO
        clearInterval(state.hb);
        state.acked = true;
        // primer latido con jitter, como pide Discord
        setTimeout(heartbeat, Math.random() * msg.d.heartbeat_interval);
        state.hb = setInterval(heartbeat, msg.d.heartbeat_interval);
        if (resume && state.sessionId) send(6, { token: config.discord.botToken, session_id: state.sessionId, seq: state.seq });
        else identify();
        break;
      case 11: state.acked = true; break; // HEARTBEAT ACK
      case 1: send(1, state.seq); break; // el gateway pide latido ya
      case 7: ws.close(4000, 'reconnect pedido'); break; // RECONNECT
      case 9: // INVALID SESSION: d=true se puede reanudar
        if (!msg.d) { state.sessionId = null; state.seq = null; }
        setTimeout(() => ws.close(4000, 'sesión inválida'), 1000 + Math.random() * 4000);
        break;
      case 0: onDispatch(msg.t, msg.d); break;
      default: break;
    }
  });

  ws.addEventListener('close', (ev) => {
    clearInterval(state.hb);
    state.online = false;
    if (FATAL[ev.code]) {
      console.error(`[bot] desconectado definitivamente (${ev.code}): ${FATAL[ev.code]}`);
      state.stopped = true;
      return;
    }
    // reconexión con espera creciente (máx. 60 s); se reanuda la sesión si se puede
    const wait = Math.min(60000, 1000 * 2 ** state.retries) + Math.random() * 1000;
    state.retries += 1;
    setTimeout(() => connect(!!state.sessionId), wait);
  });

  ws.addEventListener('error', () => { /* el evento close maneja la reconexión */ });
}

function start() {
  const d = config.discord;
  if (!d.botToken || !d.botEnabled) {
    console.log('[bot] desactivado (falta DISCORD_BOT_TOKEN o DISCORD_BOT_ENABLED=false)');
    return;
  }
  if (typeof WebSocket === 'undefined') {
    console.error('[bot] este Node no tiene WebSocket nativo (hace falta Node 22+)');
    return;
  }
  connect(false);
}

function status() {
  return { online: state.online, user: state.user?.username || null, channels: discord.watchedChannels().length };
}

module.exports = { start, status };
