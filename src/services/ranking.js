// Ranking LevelRanks (tabla lvl_base) y TopWeapon (nn_topweapon_*)
const db = require('../db');
const config = require('../config');
const steam = require('./steam');
const profiles = require('./profiles');
const { RANKS, UNRANKED } = require('../data/ranks');
const ADMINS = require('../data/admins.json');
const STAFF = new Map(ADMINS.filter((a) => a.visible !== false).map((a) => [a.steamid64, a.role || 'Staff']));

const T = () => `\`${config.tables.lr.replace(/[^a-zA-Z0-9_]/g, '')}\``;

// rango 0 = todavía sin rango asignado por LevelRanks
function rankInfo(rank) {
  const n = Math.trunc(Number(rank) || 0);
  if (n <= 0) return { ...UNRANKED, index: 0 };
  return { ...RANKS[Math.min(RANKS.length, n) - 1], index: Math.min(RANKS.length, n) };
}

function decorate(row, pos) {
  const kills = Number(row.kills) || 0;
  const deaths = Number(row.deaths) || 0;
  const steamid64 = steam.fromSteam2(row.steam);
  return {
    pos,
    steam2: row.steam,
    steamid64,
    name: row.name,
    points: Number(row.value) || 0,
    rank: rankInfo(row.rank),
    kills,
    deaths,
    kd: deaths ? (kills / deaths).toFixed(2) : kills.toFixed(2),
    hs: kills ? Math.round((Number(row.headshots) / kills) * 1000) / 10 : 0,
    accuracy: Number(row.shoots) ? Math.round((Number(row.hits) / Number(row.shoots)) * 1000) / 10 : 0,
    assists: Number(row.assists) || 0,
    roundsWon: Number(row.round_win) || 0,
    roundsLost: Number(row.round_lose) || 0,
    playtimeHours: Math.round((Number(row.playtime) || 0) / 360) / 10,
    lastConnect: Number(row.lastconnect) || 0,
  };
}

// Filtros del ranking: busqueda, orden, grupo de rangos y actividad reciente.
const ORDERS = {
  value: '`value` DESC',
  kills: '`kills` DESC',
  kd: '(`kills` / GREATEST(`deaths`, 1)) DESC',
  hs: '(`headshots` / GREATEST(`kills`, 1)) DESC',
  playtime: '`playtime` DESC',
  recent: '`lastconnect` DESC',
};
const TIERS = [...new Set(RANKS.map((r) => r.tier)), 'none'];

async function top({ limit = 50, offset = 0, search = '', order = 'value', tier = '', active = 0 } = {}) {
  const orderSql = ORDERS[order] || ORDERS.value;
  const params = [];
  const where = ['1=1'];
  if (search) {
    where.push('(`name` LIKE ? OR `steam` = ?)');
    params.push(`%${search.replace(/[%_\\]/g, '\\$&')}%`, search);
  }
  if (tier === 'none') {
    where.push('`rank` <= 0');
  } else if (TIERS.includes(tier)) {
    // el indice de rango de LevelRanks empieza en 1
    const idx = RANKS.map((r, i) => (r.tier === tier ? i + 1 : null)).filter(Boolean);
    where.push('`rank` BETWEEN ? AND ?');
    params.push(idx[0], idx[idx.length - 1]);
  }
  if (active > 0) {
    where.push('`lastconnect` > UNIX_TIMESTAMP() - ?');
    params.push(active * 86400);
  }
  if (order === 'hs' || order === 'kd') where.push('`kills` >= 10');
  const w = 'WHERE ' + where.join(' AND ');
  try {
    const rows = await db.query(
      `SELECT * FROM ${T()} ${w} ORDER BY ${orderSql}, \`value\` DESC, \`kills\` DESC LIMIT ? OFFSET ?`,
      [...params, limit, offset],
    );
    const totalRow = await db.one(`SELECT COUNT(*) n FROM ${T()} ${w}`, params);
    return { rows: await enrich(rows.map((r, i) => decorate(r, offset + i + 1))), total: Number(totalRow.n) };
  } catch (e) {
    if (e.code === 'ER_NO_SUCH_TABLE') return { rows: [], total: 0 };
    throw e;
  }
}

async function playerStats(steamid64) {
  const steam2 = steam.toSteam2(steamid64, 'STEAM_0');
  const steam2b = steam.toSteam2(steamid64, 'STEAM_1');
  try {
    const row = await db.one(`SELECT * FROM ${T()} WHERE \`steam\` IN (?, ?) LIMIT 1`, [steam2, steam2b]);
    if (!row) return null;
    const pos = await db.one(`SELECT COUNT(*) + 1 p FROM ${T()} WHERE \`value\` > ?`, [row.value]);
    return (await enrich([decorate(row, Number(pos.p))]))[0];
  } catch (e) {
    if (e.code === 'ER_NO_SUCH_TABLE') return null;
    throw e;
  }
}

async function summary() {
  try {
    return await db.one(`SELECT COUNT(*) players, COALESCE(SUM(kills),0) kills, COALESCE(SUM(headshots),0) hs, COALESCE(SUM(playtime),0) playtime FROM ${T()}`);
  } catch (_) {
    return { players: 0, kills: 0, hs: 0, playtime: 0 };
  }
}

// ---------------- TopWeapon (por ahora solo admins) ----------------
// topweapon.sp empezó a contar el 7/12/2026: sus kills NO son comparables con las de LevelRanks
// (que son de toda la historia del jugador). Además topweapon no cuenta kills a bots, entre
// compañeros, con sv_cheats ni con menos de 2 jugadores reales.
const TOPWEAPON_SINCE = '7/12/2026';

// Total por arma + líder (nombre y kills de la MISMA fila). Empate: gana quien llegó primero
// a esa cantidad (last_updated más viejo). El nombre es el último que usó el jugador.
async function topWeapons(limit = 40) {
  try {
    const rows = await db.query(
      `WITH ranked AS (
         SELECT weapon, steamid, kills,
           SUM(kills) OVER (PARTITION BY weapon) total,
           COUNT(*) OVER (PARTITION BY weapon) players,
           ROW_NUMBER() OVER (PARTITION BY weapon ORDER BY kills DESC, last_updated ASC, steamid) rn
         FROM nn_topweapon_kills WHERE kills > 0),
       names AS (
         SELECT steamid, name FROM (
           SELECT steamid, name, ROW_NUMBER() OVER (PARTITION BY steamid ORDER BY last_updated DESC) rn
           FROM nn_topweapon_kills) x WHERE rn = 1)
       SELECT r.weapon, r.total, r.players, r.steamid leader_steamid, n.name leader, r.kills leader_kills
       FROM ranked r JOIN names n ON n.steamid = r.steamid
       WHERE r.rn = 1 ORDER BY r.total DESC, r.weapon LIMIT ?`, [limit],
    );
    return rows.map((r) => ({ ...r, total: Number(r.total), leader_steamid64: steam.fromSteam2(r.leader_steamid) }));
  } catch (e) {
    if (e.code === 'ER_NO_SUCH_TABLE') return [];
    throw e;
  }
}

async function topAces(limit = 20) {
  try {
    return await db.query('SELECT name, steamid, aces FROM nn_topweapon_aces WHERE aces > 0 ORDER BY aces DESC LIMIT ?', [limit]);
  } catch (e) {
    if (e.code === 'ER_NO_SUCH_TABLE') return [];
    throw e;
  }
}

async function playerWeapons(steamid64) {
  try {
    return await db.query(
      'SELECT weapon, SUM(kills) kills FROM nn_topweapon_kills WHERE steamid IN (?, ?) GROUP BY weapon ORDER BY kills DESC',
      [steam.toSteam2(steamid64, 'STEAM_0'), steam.toSteam2(steamid64, 'STEAM_1')],
    );
  } catch (_) {
    return [];
  }
}


// Si el jugador ya entro a la web con Steam, mostramos su nombre y foto de Steam
// (en lugar del nombre del juego) y marcamos si es VIP.
async function enrich(rows) {
  if (!rows.length) return rows;
  const ids = rows.map((r) => r.steamid64).filter(Boolean);
  const accs = ids.map((id) => steam.toAccountId(id));
  const [users, vips, prof] = await Promise.all([
    db.query('SELECT steamid64, persona_name, avatar, country FROM web_users WHERE steamid64 IN (?)', [ids]).catch(() => []),
    db.query('SELECT account_id, vip_group, expires FROM vip_users WHERE account_id IN (?) AND (expires = 0 OR expires > UNIX_TIMESTAMP())', [accs]).catch(() => []),
    profiles.getProfiles(ids),
  ]);
  const u = new Map(users.map((x) => [x.steamid64, x]));
  const v = new Map(vips.map((x) => [Number(x.account_id), x]));
  for (const r of rows) {
    // nombre y foto: primero los de quien entró a la web, si no los del caché de Steam
    const wu = u.get(r.steamid64);
    const sp = prof.get(r.steamid64);
    r.gameName = r.name;
    const persona = wu?.persona_name || sp?.persona_name;
    if (persona) r.name = persona;
    r.avatar = wu?.avatar || sp?.avatar || '';
    r.country = wu?.country || sp?.country || null;
    const vv = v.get(steam.toAccountId(r.steamid64));
    r.vip = vv ? String(vv.vip_group) : null;
    r.staff = STAFF.get(r.steamid64) || null;
    // clase del efecto del nombre: top 1/2/3 primero, luego staff
    r.fx = r.pos <= 3 ? `fx-${r.pos}` : r.staff === 'Fundador' ? 'fx-founder' : r.staff ? 'fx-staff' : '';
  }
  return rows;
}

module.exports = {
  ORDERS, TIERS, top, playerStats, summary, topWeapons, topAces, playerWeapons, rankInfo, TOPWEAPON_SINCE, enrich };
