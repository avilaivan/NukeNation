// Lectura/escritura de cookies de SourceMod clientprefs (sm_cookies + sm_cookie_cache)
// IMPORTANTE: el servidor debe tener "clientprefs" apuntando a esta MySQL en databases.cfg.
// clientprefs carga las cookies al conectar el jugador => los cambios aplican al reconectar.
const db = require('../db');
const config = require('../config');
const steam = require('./steam');

const ACCESS = { public: 0, protected: 1, private: 2 };
const cookieIdCache = new Map();

function playerKey(steamid64) {
  return steam.toSteam2(steamid64, config.clientprefsSteamPrefix);
}

async function cookieId(name, { create = false, access = ACCESS.protected } = {}) {
  if (cookieIdCache.has(name)) return cookieIdCache.get(name);
  let row = await db.one('SELECT id FROM sm_cookies WHERE name = ?', [name]);
  if (!row && create) {
    await db.query('INSERT IGNORE INTO sm_cookies (name, description, access) VALUES (?, ?, ?)', [name, `${name} (web)`, access]);
    row = await db.one('SELECT id FROM sm_cookies WHERE name = ?', [name]);
  }
  if (row) cookieIdCache.set(name, row.id);
  return row ? row.id : null;
}

async function getCookies(steamid64, names) {
  const out = {};
  if (!names.length) return out;
  // Buscar con STEAM_0 y STEAM_1 por compatibilidad entre versiones de SourceMod
  const keys = [steam.toSteam2(steamid64, 'STEAM_0'), steam.toSteam2(steamid64, 'STEAM_1')];
  try {
    const rows = await db.query(
      `SELECT c.name, cc.value, cc.player FROM sm_cookie_cache cc JOIN sm_cookies c ON c.id = cc.cookie_id
       WHERE cc.player IN (?, ?) AND c.name IN (?)`,
      [...keys, names],
    );
    for (const r of rows) {
      if (out[r.name] === undefined || r.player === playerKey(steamid64)) out[r.name] = r.value;
    }
  } catch (e) {
    if (e.code !== 'ER_NO_SUCH_TABLE') throw e;
  }
  return out;
}

async function setCookies(steamid64, values, access = ACCESS.protected) {
  const player = playerKey(steamid64);
  const ts = Math.floor(Date.now() / 1000);
  for (const [name, value] of Object.entries(values)) {
    const id = await cookieId(name, { create: true, access });
    await db.query(
      `INSERT INTO sm_cookie_cache (player, cookie_id, value, timestamp) VALUES (?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE value = VALUES(value), timestamp = VALUES(timestamp)`,
      [player, id, String(value).slice(0, 100), ts],
    );
  }
}

module.exports = { ACCESS, getCookies, setCookies, playerKey };
