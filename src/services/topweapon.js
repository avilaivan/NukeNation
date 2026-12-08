// Top armas y ACEs: SOLO datos del plugin topweapon.sp (tablas nn_topweapon_*), nunca de LevelRanks.
const db = require('../db');
const steam = require('./steam');
const ranking = require('./ranking');
const { weaponInfo, CATS } = require('../data/weapons');

const SINCE = '7/12/2026';

// Último nombre que usó cada jugador en el server (se pisa con el de Steam en enrich)
const NAMES = `names AS (
  SELECT steamid, name FROM (
    SELECT steamid, name, ROW_NUMBER() OVER (PARTITION BY steamid ORDER BY last_updated DESC) rn
    FROM nn_topweapon_kills) x WHERE rn = 1)`;

const safe = async (fn, empty) => {
  try { return await fn(); } catch (e) { if (e.code === 'ER_NO_SUCH_TABLE') return empty; throw e; }
};

// Pasa filas { steamid, name, ... } a jugadores con foto, nombre de Steam, VIP y staff
async function players(rows) {
  const out = rows.map((r, i) => ({ ...r, pos: r.pos ?? i + 1, steamid64: steam.fromSteam2(r.steamid) })).filter((r) => r.steamid64);
  await ranking.enrich(out);
  return out;
}

// Todas las armas con total, cantidad de jugadores y su top 3. Empate: gana quien llegó primero.
async function overview() {
  return safe(async () => {
    const rows = await db.query(
      `WITH ranked AS (
         SELECT weapon, steamid, kills,
           SUM(kills) OVER (PARTITION BY weapon) total,
           COUNT(*) OVER (PARTITION BY weapon) players,
           ROW_NUMBER() OVER (PARTITION BY weapon ORDER BY kills DESC, last_updated ASC, steamid) pos
         FROM nn_topweapon_kills WHERE kills > 0), ${NAMES}
       SELECT r.weapon, r.total, r.players, r.pos, r.steamid, r.kills, n.name
       FROM ranked r JOIN names n ON n.steamid = r.steamid WHERE r.pos <= 3
       ORDER BY r.total DESC, r.weapon, r.pos`,
    );
    const top = await players(rows.map((r) => ({ ...r, pos: Number(r.pos), kills: Number(r.kills) })));
    const byWeapon = new Map();
    for (const r of top) {
      if (!byWeapon.has(r.weapon)) byWeapon.set(r.weapon, { ...weaponInfo(r.weapon), total: Number(r.total), players: Number(r.players), top: [] });
      byWeapon.get(r.weapon).top.push(r);
    }
    const weapons = [...byWeapon.values()];
    const [t] = await db.query('SELECT COALESCE(SUM(kills),0) kills, COUNT(DISTINCT steamid) players FROM nn_topweapon_kills');
    const [a] = await db.query('SELECT COALESCE(SUM(aces),0) aces FROM nn_topweapon_aces').catch(() => [{ aces: 0 }]);
    const cats = CATS.filter(([c]) => weapons.some((w) => w.cat === c));
    return { weapons, cats, totals: { kills: Number(t.kills), players: Number(t.players), weapons: weapons.length, aces: Number(a.aces) } };
  }, { weapons: [], cats: [], totals: { kills: 0, players: 0, weapons: 0, aces: 0 } });
}

// Todos los jugadores de un arma, ordenados
async function weapon(key) {
  if (!/^[a-z0-9_]{1,32}$/.test(key)) return null;
  return safe(async () => {
    const rows = await db.query(
      `WITH ranked AS (
         SELECT steamid, kills, ROW_NUMBER() OVER (ORDER BY kills DESC, last_updated ASC, steamid) pos
         FROM nn_topweapon_kills WHERE weapon = ? AND kills > 0), ${NAMES}
       SELECT r.pos, r.steamid, r.kills, n.name FROM ranked r JOIN names n ON n.steamid = r.steamid ORDER BY r.pos`, [key],
    );
    if (!rows.length) return null;
    const list = await players(rows.map((r) => ({ ...r, pos: Number(r.pos), kills: Number(r.kills) })));
    const total = list.reduce((s, r) => s + r.kills, 0);
    const lead = list[0]?.kills || 1;
    for (const r of list) {
      r.share = total ? (r.kills * 100) / total : 0;
      r.bar = (r.kills * 100) / lead;
    }
    return { ...weaponInfo(key), total, players: list.length, list };
  }, null);
}

// Lista corta de armas (para el selector de la página de cada arma)
async function weaponList() {
  return safe(async () => (await db.query(
    'SELECT weapon, SUM(kills) total FROM nn_topweapon_kills WHERE kills > 0 GROUP BY weapon ORDER BY total DESC',
  )).map((r) => ({ ...weaponInfo(r.weapon), total: Number(r.total) })), []);
}

async function aces(limit = 50) {
  return safe(async () => {
    const rows = await db.query(
      'SELECT steamid, name, aces FROM nn_topweapon_aces WHERE aces > 0 ORDER BY aces DESC, last_updated ASC, steamid LIMIT ?', [limit],
    );
    return players(rows.map((r, i) => ({ ...r, aces: Number(r.aces), pos: i + 1 })));
  }, []);
}

module.exports = { SINCE, overview, weapon, weaponList, aces };
