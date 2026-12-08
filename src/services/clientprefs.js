// Estados de los módulos VIP compartidos con el juego (tabla nn_vip_prefs).
// En el servidor, el plugin nn_vip_estados.smx lee y escribe esta misma tabla en segundo plano:
//  - lo que se cambia acá llega al juego en ~15 s (sin reconectar);
//  - lo que el jugador cambia con los comandos del juego aparece acá al recargar.
// Cada fila es (steamid, nombre de la cookie del módulo, valor). Los nombres son los mismos
// que usaban las cookies de clientprefs (VIP_Laser_Color, VIP_Neon_Enabled, ...).
const db = require('../db');
const config = require('../config');
const steam = require('./steam');

// Se conserva por compatibilidad con las rutas (ya no se usa: la tabla no tiene permisos por cookie)
const ACCESS = { public: 0, protected: 1, private: 2 };
const TABLE = 'nn_vip_prefs';

function playerKey(steamid64) {
  return steam.toSteam2(steamid64, config.clientprefsSteamPrefix);
}

async function getCookies(steamid64, names) {
  const out = {};
  if (!names.length) return out;
  // STEAM_0 y STEAM_1 por compatibilidad entre versiones de SourceMod
  const keys = [steam.toSteam2(steamid64, 'STEAM_0'), steam.toSteam2(steamid64, 'STEAM_1')];
  try {
    const rows = await db.query(`SELECT steamid, name, value FROM ${TABLE} WHERE steamid IN (?, ?) AND name IN (?)`, [...keys, names]);
    for (const r of rows) {
      if (out[r.name] === undefined || r.steamid === playerKey(steamid64)) out[r.name] = r.value;
    }
  } catch (e) {
    if (e.code !== 'ER_NO_SUCH_TABLE') throw e;
  }
  return out;
}

async function setCookies(steamid64, values) {
  const player = playerKey(steamid64);
  for (const [name, value] of Object.entries(values)) {
    // updated con el reloj de MySQL: es el mismo que usa el plugin para detectar cambios
    await db.query(
      `INSERT INTO ${TABLE} (steamid, name, value, updated) VALUES (?, ?, ?, UNIX_TIMESTAMP())
       ON DUPLICATE KEY UPDATE value = VALUES(value), updated = VALUES(updated)`,
      [player, String(name).slice(0, 40), String(value).slice(0, 128)],
    );
  }
}

module.exports = { ACCESS, getCookies, setCookies, playerKey };
