// Estado del servidor de juego en tiempo (casi) real.
//  - Se consulta en segundo plano cada 10 s por UDP (A2S), con reintentos.
//  - Si UDP no responde, respaldo con la API de Steam (IGameServersService/GetServerList).
//  - Un paquete perdido no borra los datos: se conserva el último estado bueno hasta 3 min.
//  - Las páginas y /api/status leen siempre de memoria (respuesta instantánea).
const config = require('../config');
const { queryInfo, queryPlayers } = require('./a2s');

const POLL_MS = 10 * 1000;
const KEEP_LAST_GOOD_MS = 3 * 60 * 1000;

let current = null; // último estado publicado
let lastGood = null; // último estado online
let lastList = { at: 0, list: [] }; // última lista de jugadores obtenida
let inflight = null;
let timer = null;

async function retry(fn, attempts, timeout) {
  let err;
  for (let i = 0; i < attempts; i++) {
    try { return await fn(timeout); } catch (e) { err = e; }
  }
  throw err;
}

// Respaldo HTTP: la API de Steam conoce el servidor por el master server (sin lista de jugadores)
async function steamApiStatus(host, port) {
  if (!config.steam.apiKey) throw new Error('sin STEAM_API_KEY');
  const url = `https://api.steampowered.com/IGameServersService/GetServerList/v1/?key=${config.steam.apiKey}&filter=${encodeURIComponent(`\\appid\\240\\addr\\${host}:${port}`)}&limit=1`;
  const r = await fetch(url, { signal: AbortSignal.timeout(6000) });
  const s = (await r.json())?.response?.servers?.[0];
  if (!s) throw new Error('Steam no lista el servidor');
  return { name: s.name, map: s.map, players: (s.players || 0) - (s.bots || 0), bots: s.bots || 0, maxPlayers: s.max_players, vac: !!s.secure };
}

async function fetchStatus() {
  const { host, port } = config.server;
  const base = { address: `${host}:${port}`, updatedAt: Date.now() };
  let info = null;
  let source = 'a2s';
  try {
    const i = await retry((t) => queryInfo(host, port, t), 3, 2000);
    info = { name: i.name, map: i.map, players: i.players - i.bots, bots: i.bots, maxPlayers: i.maxPlayers, vac: !!i.vac };
  } catch (e) {
    try { info = await steamApiStatus(host, port); source = 'steam'; } catch (e2) {
      return { ...base, online: false, error: `${e.message}; ${e2.message}` };
    }
  }
  let list = null;
  if (source === 'a2s' && info.players > 0) {
    try {
      list = await retry((t) => queryPlayers(host, port, t), 2, 2500);
      lastList = { at: Date.now(), list };
    } catch (_) { /* se usa la última lista conocida */ }
  } else if (info.players === 0) {
    list = [];
    lastList = { at: Date.now(), list };
  }
  if (!list && Date.now() - lastList.at < KEEP_LAST_GOOD_MS) list = lastList.list;
  return {
    ...base, online: true, source, ...info,
    list: list || [],
    listAvailable: !!list, // false: hay gente pero la lista no se pudo leer
  };
}

async function poll() {
  if (inflight) return inflight;
  inflight = fetchStatus().then((d) => {
    if (d.online) {
      lastGood = d;
      current = d;
    } else if (lastGood && Date.now() - lastGood.updatedAt < KEEP_LAST_GOOD_MS) {
      current = { ...lastGood, stale: true }; // falla puntual: se muestra lo último bueno
    } else {
      current = {
        online: false, name: config.server.name, map: '-', players: 0, bots: 0, maxPlayers: lastGood?.maxPlayers || 0,
        list: [], listAvailable: true, address: d.address, error: d.error, updatedAt: d.updatedAt,
      };
    }
    return current;
  }).catch((e) => {
    console.warn('[estado servidor]', e.message);
    return current;
  }).finally(() => { inflight = null; });
  return inflight;
}

function start() {
  if (timer) return;
  poll();
  timer = setInterval(poll, POLL_MS);
  timer.unref?.();
}

async function getStatus() {
  start();
  // Primera vez o dato viejo (por ejemplo tras dormir el servicio): se espera una consulta nueva
  if (!current || Date.now() - current.updatedAt > POLL_MS * 3) return (await poll()) || current;
  return current;
}

module.exports = { getStatus, start };
