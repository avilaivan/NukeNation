// Perfiles de Steam (nombre y foto) para TODOS los jugadores del ranking, no solo los que
// entraron a la web. Se guardan en web_steam_profiles y se completan de a 100 por pedido
// (límite de GetPlayerSummaries). Hace falta STEAM_API_KEY.
//  - Al mostrar una página del ranking, los que faltan se piden en el momento (1 pedido por página).
//  - En segundo plano se completan todos los de lvl_base y se refrescan los viejos.
const db = require('../db');
const config = require('../config');
const steam = require('./steam');

const STALE_DAYS = 3;
let syncing = false;

async function save(summaries) {
  const rows = Object.values(summaries);
  if (!rows.length) return;
  await db.query(
    `INSERT INTO web_steam_profiles (steamid64, persona_name, avatar, profile_url, country, updated_at) VALUES ?
     ON DUPLICATE KEY UPDATE persona_name = VALUES(persona_name), avatar = VALUES(avatar),
       profile_url = VALUES(profile_url), country = VALUES(country), updated_at = VALUES(updated_at)`,
    [rows.map((p) => [p.steamid, String(p.name || '').slice(0, 64), p.avatarSmall || p.avatar || '', p.profileUrl || '', p.country, new Date()])],
  );
}

// Perfiles de una lista de SteamID64. Pide a Steam los que no estén guardados (con tope de tiempo).
async function getProfiles(ids) {
  const unique = [...new Set(ids.filter(Boolean))];
  if (!unique.length) return new Map();
  let rows = [];
  try {
    rows = await db.query('SELECT steamid64, persona_name, avatar, country, updated_at FROM web_steam_profiles WHERE steamid64 IN (?)', [unique]);
  } catch (_) { return new Map(); } // tabla aún no creada
  const map = new Map(rows.map((r) => [r.steamid64, r]));
  const missing = unique.filter((id) => !map.has(id));
  if (missing.length && config.steam.apiKey) {
    try {
      const fresh = await Promise.race([
        steam.getPlayerSummaries(missing),
        new Promise((resolve) => { setTimeout(() => resolve({}), 4000); }),
      ]);
      await save(fresh);
      for (const p of Object.values(fresh)) map.set(p.steamid, { steamid64: p.steamid, persona_name: p.name, avatar: p.avatarSmall || p.avatar, country: p.country });
    } catch (e) { console.warn('[perfiles]', e.message); }
  }
  return map;
}

// Completa en segundo plano: primero los jugadores sin perfil, después los desactualizados.
async function syncAll({ log = false } = {}) {
  if (syncing || !config.steam.apiKey) return 0;
  syncing = true;
  let done = 0;
  try {
    const table = config.tables.lr.replace(/[^\w]/g, '');
    // lvl_base guarda STEAM_0:X:Y: se convierte a SteamID64 en Node y se cruza con lo ya guardado
    const all = await db.query(`SELECT steam FROM \`${table}\` ORDER BY value DESC`);
    const ids = all.map((r) => steam.fromSteam2(r.steam)).filter(Boolean);
    const known = new Map((await db.query('SELECT steamid64, updated_at FROM web_steam_profiles')).map((r) => [r.steamid64, new Date(r.updated_at)]));
    const limit = Date.now() - STALE_DAYS * 86400000;
    const todo = [...ids.filter((id) => !known.has(id)), ...ids.filter((id) => known.has(id) && known.get(id) < limit)];
    for (let i = 0; i < todo.length; i += 100) {
      const chunk = todo.slice(i, i + 100);
      const fresh = await steam.getPlayerSummaries(chunk);
      await save(fresh);
      // los que Steam no devuelve (cuentas borradas) se marcan para no pedirlos de nuevo cada vez
      const gone = chunk.filter((id) => !fresh[id]);
      if (gone.length) {
        await db.query(
          `INSERT INTO web_steam_profiles (steamid64, persona_name, avatar, profile_url, country, updated_at) VALUES ?
           ON DUPLICATE KEY UPDATE updated_at = VALUES(updated_at)`,
          [gone.map((id) => [id, '', '', '', null, new Date()])],
        );
      }
      done += chunk.length;
      if (log && (i / 100) % 20 === 0) console.log(`[perfiles] ${done}/${todo.length}`);
      await new Promise((r) => { setTimeout(r, 1200); }); // respetar el límite de la API de Steam
    }
    if (log || todo.length) console.log(`[perfiles] sincronizados ${done} perfiles de Steam`);
  } catch (e) {
    console.warn('[perfiles] sync:', e.message);
  } finally {
    syncing = false;
  }
  return done;
}

module.exports = { getProfiles, syncAll };
