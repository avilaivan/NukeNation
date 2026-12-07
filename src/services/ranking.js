// Ranking LevelRanks (tabla lvl_base) y TopWeapon (nn_topweapon_*)
const db = require('../db');
const config = require('../config');
const steam = require('./steam');
const { RANKS } = require('../data/ranks');

const T = () => `\`${config.tables.lr.replace(/[^a-zA-Z0-9_]/g, '')}\``;

function rankInfo(rank) {
  const r = RANKS[Math.max(0, Math.min(RANKS.length - 1, (Number(rank) || 1) - 1))];
  return { ...r, index: Number(rank) || 1 };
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

async function top({ limit = 50, offset = 0, search = '', order = 'value' } = {}) {
  const orderCol = { value: '`value`', kills: '`kills`', playtime: '`playtime`', headshots: '`headshots`' }[order] || '`value`';
  const params = [];
  let where = 'WHERE `lastconnect` > 0';
  if (search) {
    where += ' AND (`name` LIKE ? OR `steam` = ?)';
    params.push(`%${search.replace(/[%_]/g, '\\$&')}%`, search);
  }
  try {
    const rows = await db.query(
      `SELECT * FROM ${T()} ${where} ORDER BY ${orderCol} DESC, \`kills\` DESC LIMIT ? OFFSET ?`,
      [...params, limit, offset],
    );
    const totalRow = await db.one(`SELECT COUNT(*) n FROM ${T()} ${where}`, params);
    return { rows: rows.map((r, i) => decorate(r, offset + i + 1)), total: Number(totalRow.n) };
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
    const pos = await db.one(`SELECT COUNT(*) + 1 p FROM ${T()} WHERE \`value\` > ? AND \`lastconnect\` > 0`, [row.value]);
    return decorate(row, Number(pos.p));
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
async function topWeapons(limit = 40) {
  try {
    return await db.query(
      `SELECT w.weapon, SUM(w.kills) total,
        (SELECT w2.name FROM nn_topweapon_kills w2 WHERE w2.weapon = w.weapon ORDER BY w2.kills DESC LIMIT 1) leader,
        (SELECT w2.kills FROM nn_topweapon_kills w2 WHERE w2.weapon = w.weapon ORDER BY w2.kills DESC LIMIT 1) leader_kills
       FROM nn_topweapon_kills w GROUP BY w.weapon ORDER BY total DESC LIMIT ?`, [limit],
    );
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
      'SELECT weapon, kills FROM nn_topweapon_kills WHERE steamid IN (?, ?) ORDER BY kills DESC LIMIT 15',
      [steam.toSteam2(steamid64, 'STEAM_0'), steam.toSteam2(steamid64, 'STEAM_1')],
    );
  } catch (_) {
    return [];
  }
}

module.exports = { top, playerStats, summary, topWeapons, topAces, playerWeapons, rankInfo };
