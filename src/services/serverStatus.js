// Estado del servidor de juego con cache (evita consultar UDP en cada request)
const config = require('../config');
const { queryInfo, queryPlayers } = require('./a2s');

const TTL = 15 * 1000;
let cache = { at: 0, data: null };
let inflight = null;

async function fetchStatus() {
  const { host, port } = config.server;
  try {
    const info = await queryInfo(host, port);
    let players = [];
    try { players = await queryPlayers(host, port); } catch (_) { /* algunos server bloquean A2S_PLAYER */ }
    return {
      online: true,
      name: info.name,
      map: info.map,
      players: info.players - info.bots,
      bots: info.bots,
      maxPlayers: info.maxPlayers,
      vac: !!info.vac,
      list: players,
      address: `${host}:${port}`,
      updatedAt: Date.now(),
    };
  } catch (e) {
    return {
      online: false, name: config.server.name, map: '-', players: 0, bots: 0, maxPlayers: 0,
      list: [], address: `${host}:${port}`, error: e.message, updatedAt: Date.now(),
    };
  }
}

async function getStatus() {
  if (cache.data && Date.now() - cache.at < TTL) return cache.data;
  if (!inflight) {
    inflight = fetchStatus().then((d) => {
      // Si falla un sondeo puntual pero hace poco estaba online, mantener el dato anterior
      if (!d.online && cache.data?.online && Date.now() - cache.at < 60000) return cache.data;
      cache = { at: Date.now(), data: d };
      return d;
    }).finally(() => { inflight = null; });
  }
  return inflight;
}

module.exports = { getStatus };
