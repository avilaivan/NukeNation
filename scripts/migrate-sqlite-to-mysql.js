// Migra los datos que hoy viven en SQLite dentro del servidor de juego hacia la MySQL,
// para no perder ranking ni efectos VIP al cambiar databases.cfg.
//
// 1) Apagá el servidor (o cambiá de mapa justo antes) para que los .sq3 esten al dia.
// 2) Descargá por SFTP desde cstrike/addons/sourcemod/data/sqlite/:
//      lr_base.sq3               (LevelRanks)
//      clientprefs-sqlite.sq3    (cookies: colores, estelas, paintball...)
// 3) Copialos en game-config/sqlite/
// 4) node scripts/migrate-sqlite-to-mysql.js        (usa las credenciales del .env)
// 5) Subí el databases.cfg nuevo y reiniciá el servidor.
//
// Es seguro correrlo mas de una vez: en el ranking se queda con el registro de conexion mas reciente
// y en las cookies con el timestamp mas nuevo.
const path = require('path');
const fs = require('fs');
const { DatabaseSync } = require('node:sqlite');
const db = require('../src/db');
const { migrate } = require('../src/migrate');
const config = require('../src/config');

const DIR = path.join(__dirname, '..', 'game-config', 'sqlite');

async function migrateLR() {
  const file = path.join(DIR, 'lr_base.sq3');
  if (!fs.existsSync(file)) return console.log('- lr_base.sq3 no encontrado, salteo LevelRanks');
  const lite = new DatabaseSync(file, { readOnly: true });
  const table = config.tables.lr;
  const rows = lite.prepare(`SELECT * FROM "${table}"`).all();
  await db.query(`CREATE TABLE IF NOT EXISTS \`${table}\` (
    steam varchar(22) PRIMARY KEY, name varchar(32) NOT NULL DEFAULT '', value int NOT NULL DEFAULT 0, \`rank\` int NOT NULL DEFAULT 0,
    kills int NOT NULL DEFAULT 0, deaths int NOT NULL DEFAULT 0, shoots int NOT NULL DEFAULT 0, hits int NOT NULL DEFAULT 0,
    headshots int NOT NULL DEFAULT 0, assists int NOT NULL DEFAULT 0, round_win int NOT NULL DEFAULT 0, round_lose int NOT NULL DEFAULT 0,
    playtime int NOT NULL DEFAULT 0, lastconnect int NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4`);
  let n = 0;
  for (const r of rows) {
    const res = await db.query(
      `INSERT INTO \`${table}\` (steam, name, value, \`rank\`, kills, deaths, shoots, hits, headshots, assists, round_win, round_lose, playtime, lastconnect)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE
         name = IF(VALUES(lastconnect) >= lastconnect, VALUES(name), name),
         value = IF(VALUES(lastconnect) >= lastconnect, VALUES(value), value),
         \`rank\` = IF(VALUES(lastconnect) >= lastconnect, VALUES(\`rank\`), \`rank\`),
         kills = IF(VALUES(lastconnect) >= lastconnect, VALUES(kills), kills),
         deaths = IF(VALUES(lastconnect) >= lastconnect, VALUES(deaths), deaths),
         shoots = IF(VALUES(lastconnect) >= lastconnect, VALUES(shoots), shoots),
         hits = IF(VALUES(lastconnect) >= lastconnect, VALUES(hits), hits),
         headshots = IF(VALUES(lastconnect) >= lastconnect, VALUES(headshots), headshots),
         assists = IF(VALUES(lastconnect) >= lastconnect, VALUES(assists), assists),
         round_win = IF(VALUES(lastconnect) >= lastconnect, VALUES(round_win), round_win),
         round_lose = IF(VALUES(lastconnect) >= lastconnect, VALUES(round_lose), round_lose),
         playtime = IF(VALUES(lastconnect) >= lastconnect, VALUES(playtime), playtime),
         lastconnect = GREATEST(VALUES(lastconnect), lastconnect)`,
      [r.steam, r.name || '', r.value, r.rank, r.kills, r.deaths, r.shoots, r.hits, r.headshots, r.assists,
        r.round_win, r.round_lose, r.playtime, r.lastconnect],
    );
    n += res.affectedRows ? 1 : 0;
  }
  console.log(`+ LevelRanks: ${rows.length} jugadores leidos, ${n} insertados/actualizados en \`${table}\``);
}

async function migrateClientprefs() {
  const file = path.join(DIR, 'clientprefs-sqlite.sq3');
  if (!fs.existsSync(file)) return console.log('- clientprefs-sqlite.sq3 no encontrado, salteo cookies');
  const lite = new DatabaseSync(file, { readOnly: true });
  const cookies = lite.prepare('SELECT id, name, description, access FROM sm_cookies').all();
  const idMap = new Map();
  for (const c of cookies) {
    await db.query('INSERT IGNORE INTO sm_cookies (name, description, access) VALUES (?, ?, ?)', [c.name, c.description, c.access]);
    const row = await db.one('SELECT id FROM sm_cookies WHERE name = ?', [c.name]);
    idMap.set(c.id, row.id);
  }
  const cache = lite.prepare('SELECT player, cookie_id, value, timestamp FROM sm_cookie_cache').all();
  let n = 0;
  for (const c of cache) {
    const id = idMap.get(c.cookie_id);
    if (!id) continue;
    await db.query(
      `INSERT INTO sm_cookie_cache (player, cookie_id, value, timestamp) VALUES (?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE value = IF(VALUES(timestamp) >= timestamp, VALUES(value), value), timestamp = GREATEST(VALUES(timestamp), timestamp)`,
      [c.player, id, c.value, c.timestamp],
    );
    n++;
  }
  console.log(`+ clientprefs: ${cookies.length} cookies y ${n} valores de jugadores migrados`);
}

(async () => {
  await migrate();
  await migrateLR();
  await migrateClientprefs();
})()
  .catch((e) => { console.error('Error:', e.message); process.exitCode = 1; })
  .finally(() => db.pool.end());
