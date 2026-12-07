// Migra los datos que hoy viven en SQLite dentro del servidor de juego hacia la MySQL,
// para que al cambiar databases.cfg a MySQL nadie pierda su rango ni sus efectos VIP.
//
//   1) Apagá el servidor (o cambiá de mapa justo antes) para que los .sq3 estén al día.
//   2) Descargá por SFTP desde cstrike/addons/sourcemod/data/sqlite/:
//        lr_base.sq3               (LevelRanks)
//        clientprefs-sqlite.sq3    (cookies: colores, estelas, paintball...)
//   3) Copialos en game-config/sqlite/
//   4) Prueba sin escribir nada:   node scripts/migrate-sqlite-to-mysql.js --dry-run
//   5) Migración real:             node scripts/migrate-sqlite-to-mysql.js
//      Opcional: --only=lr  |  --only=cookies
//   6) Subí el databases.cfg nuevo y reiniciá el servidor.
//
// Qué hace con cada jugador:
//   * SteamID: se guarda igual que lo escribe el plugin en CS:S (STEAM_0:Y:Z). Si en el SQLite hay
//     STEAM_1:Y:Z se convierte a STEAM_0:Y:Z (es la misma cuenta).
//   * Nombre: se recorta a 32 caracteres y se quitan emojis/caracteres de 4 bytes si la tabla
//     MySQL es utf8 (así lo haría también el plugin; si no, MySQL rechaza la fila).
//   * Si el jugador ya existe en MySQL, gana el SQLite (es lo que usa el servidor hoy). Si MySQL tiene
//     actividad más nueva que el SQLite (el plugin ya escribe en MySQL), se frena salvo --force.
//   * Antes de escribir crea una copia de respaldo: lvl_base_backup_AAAAMMDD_HHMM.
//
// Es seguro correrlo más de una vez.
const path = require('path');
const fs = require('fs');
const { DatabaseSync } = require('node:sqlite');
const db = require('../src/db');
const config = require('../src/config');

const DIR = path.join(__dirname, '..', 'game-config', 'sqlite');
const DRY = process.argv.includes('--dry-run');
const FORCE = process.argv.includes('--force');
const ONLY = (process.argv.find((a) => a.startsWith('--only=')) || '').split('=')[1] || 'all';
const BATCH = 1000;

const LR_COLS = ['steam', 'name', 'value', 'rank', 'kills', 'deaths', 'shoots', 'hits', 'headshots',
  'assists', 'round_win', 'round_lose', 'playtime', 'lastconnect'];

const stamp = () => new Date().toISOString().slice(0, 19).replace(/[-:]/g, '').replace('T', '_');
const q = (n) => `\`${n}\``;

function normSteam(s) {
  const m = /^STEAM_[0-5]:([01]):(\d+)$/i.exec(String(s || '').trim());
  return m ? `STEAM_0:${m[1]}:${m[2]}` : null;
}

function cleanName(name, utf8mb4) {
  let n = String(name ?? '');
  if (!utf8mb4) n = n.replace(/[\u{10000}-\u{10FFFF}]/gu, '');
  n = n.replace(/[\u0000-\u001f]/g, '');
  return [...n].slice(0, 32).join('');
}

async function tableCharset(table) {
  const r = await db.one(
    `SELECT CCSA.CHARACTER_SET_NAME cs FROM information_schema.TABLES T
     JOIN information_schema.COLLATION_CHARACTER_SET_APPLICABILITY CCSA ON CCSA.COLLATION_NAME = T.TABLE_COLLATION
     WHERE T.TABLE_SCHEMA = DATABASE() AND T.TABLE_NAME = ?`, [table]);
  return r ? r.cs : null;
}

async function migrateLR() {
  const file = path.join(DIR, 'lr_base.sq3');
  if (!fs.existsSync(file)) return console.log('- lr_base.sq3 no encontrado en game-config/sqlite/, salteo LevelRanks');
  const table = config.tables.lr.replace(/[^\w]/g, '');
  const lite = new DatabaseSync(file, { readOnly: true });

  const liteTables = lite.prepare("SELECT name FROM sqlite_master WHERE type='table'").all().map((r) => r.name);
  if (!liteTables.includes(table)) throw new Error(`El SQLite no tiene la tabla "${table}". Tablas: ${liteTables.join(', ')}`);
  const liteCols = lite.prepare(`PRAGMA table_info("${table}")`).all().map((c) => c.name);
  const missing = LR_COLS.filter((c) => !liteCols.includes(c));
  if (missing.includes('steam') || missing.includes('value')) throw new Error(`Faltan columnas clave en el SQLite: ${missing.join(', ')}`);

  const raw = lite.prepare(`SELECT * FROM "${table}"`).all();
  console.log(`\nLevelRanks: ${raw.length} filas en el SQLite (${liteCols.length} columnas${missing.length ? `, faltan: ${missing.join(', ')}` : ''})`);

  // MySQL: crear la tabla con el mismo esquema que usa LevelRanks si todavía no existe
  const exists = await db.one('SELECT 1 x FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?', [table]);
  if (!exists && !DRY) {
    await db.query(`CREATE TABLE ${q(table)} (
      steam varchar(22) NOT NULL, name varchar(32) NOT NULL DEFAULT '', value int NOT NULL DEFAULT 0, \`rank\` int NOT NULL DEFAULT 0,
      kills int NOT NULL DEFAULT 0, deaths int NOT NULL DEFAULT 0, shoots int NOT NULL DEFAULT 0, hits int NOT NULL DEFAULT 0,
      headshots int NOT NULL DEFAULT 0, assists int NOT NULL DEFAULT 0, round_win int NOT NULL DEFAULT 0, round_lose int NOT NULL DEFAULT 0,
      playtime int NOT NULL DEFAULT 0, lastconnect int NOT NULL DEFAULT 0, PRIMARY KEY (steam)) DEFAULT CHARSET=utf8mb4`);
  }
  const utf8mb4 = exists ? (await tableCharset(table)) === 'utf8mb4' : true;

  // Normalizar y deduplicar (si la misma cuenta aparece como STEAM_0 y STEAM_1, gana la conexión más reciente)
  const byId = new Map();
  let invalid = 0; let steam1 = 0; let trimmed = 0;
  for (const r of raw) {
    const steam = normSteam(r.steam);
    if (!steam) { invalid++; continue; }
    if (/^STEAM_1/i.test(r.steam)) steam1++;
    const name = cleanName(r.name, utf8mb4);
    if (name !== String(r.name ?? '')) trimmed++;
    const row = { steam, name };
    for (const c of LR_COLS.slice(2)) row[c] = Math.max(0, Math.trunc(Number(r[c]) || 0));
    const prev = byId.get(steam);
    if (!prev || row.lastconnect >= prev.lastconnect) byId.set(steam, row);
  }
  const rows = [...byId.values()];
  const before = exists ? await db.one(`SELECT COUNT(*) n, COALESCE(MAX(lastconnect),0) lc FROM ${q(table)}`) : { n: 0, lc: 0 };

  console.log(`  válidas: ${rows.length}  |  SteamID inválidos: ${invalid}  |  STEAM_1 convertidos: ${steam1}  |  nombres ajustados: ${trimmed}`);
  console.log(`  MySQL hoy: ${before.n} filas en \`${table}\` (${exists ? `charset ${utf8mb4 ? 'utf8mb4' : 'utf8'}` : 'la tabla no existe, se crea'})`);
  const top = [...rows].sort((a, b) => b.value - a.value).slice(0, 5);
  console.log('  top 5 por puntos:', top.map((r) => `${r.name} (${r.value})`).join(', '));

  // El SQLite es lo que usa el servidor hoy: sus datos reemplazan a los de MySQL.
  // Protección: si MySQL tiene actividad MÁS NUEVA que el SQLite, el plugin ya está escribiendo en MySQL
  // y pisarlo haría perder progreso. En ese caso se frena (salvo --force).
  const liteLast = rows.reduce((m, r) => Math.max(m, r.lastconnect), 0);
  const mysqlLast = Number(before.lc) || 0;
  console.log(`  última conexión: SQLite ${liteLast ? new Date(liteLast * 1000).toLocaleString('es-AR', { timeZone: 'America/Argentina/Buenos_Aires', hour12: false }) : '-'}  |  MySQL ${mysqlLast ? new Date(mysqlLast * 1000).toLocaleString('es-AR', { timeZone: 'America/Argentina/Buenos_Aires', hour12: false }) : '-'}`);
  if (mysqlLast > liteLast && !FORCE) {
    throw new Error('MySQL tiene datos más nuevos que el SQLite: parece que LevelRanks ya escribe en MySQL. No se migró nada (usá --force solo si estás seguro).');
  }

  if (DRY) return console.log('  [--dry-run] no se escribió nada');

  if (exists && Number(before.n) > 0) {
    const bk = `${table}_backup_${stamp()}`;
    await db.query(`CREATE TABLE ${q(bk)} LIKE ${q(table)}`);
    await db.query(`INSERT INTO ${q(bk)} SELECT * FROM ${q(table)}`);
    console.log(`  respaldo creado: \`${bk}\` (${before.n} filas)`);
  }

  const upd = LR_COLS.slice(1).map((c) => `${q(c)} = VALUES(${q(c)})`).join(', ');
  const t0 = Date.now();
  for (let i = 0; i < rows.length; i += BATCH) {
    const chunk = rows.slice(i, i + BATCH);
    await db.query(
      `INSERT INTO ${q(table)} (${LR_COLS.map(q).join(', ')}) VALUES ? ON DUPLICATE KEY UPDATE ${upd}`,
      [chunk.map((r) => LR_COLS.map((c) => r[c]))],
    );
    process.stdout.write(`\r  escribiendo... ${Math.min(i + BATCH, rows.length)}/${rows.length}`);
  }
  // Copia exacta: los jugadores que solo están en MySQL (restos viejos) se quitan, porque el
  // servidor no los tiene. Quedan en el respaldo. Usá --keep-extra para conservarlos.
  if (!process.argv.includes('--keep-extra')) {
    const keep = new Set(rows.map((r) => r.steam));
    const extra = (await db.query(`SELECT steam FROM ${q(table)}`)).map((r) => r.steam).filter((s) => !keep.has(s));
    for (let i = 0; i < extra.length; i += BATCH) {
      await db.query(`DELETE FROM ${q(table)} WHERE steam IN (?)`, [extra.slice(i, i + BATCH)]);
    }
    if (extra.length) console.log(`\n  quitados ${extra.length} jugadores que solo estaban en MySQL (quedan en el respaldo)`);
  }
  const after = await db.one(`SELECT COUNT(*) n FROM ${q(table)}`);
  console.log(`\n  listo en ${((Date.now() - t0) / 1000).toFixed(1)} s. MySQL ahora: ${after.n} jugadores en \`${table}\``);
}

async function migrateClientprefs() {
  const file = path.join(DIR, 'clientprefs-sqlite.sq3');
  if (!fs.existsSync(file)) return console.log('\n- clientprefs-sqlite.sq3 no encontrado, salteo cookies');
  const lite = new DatabaseSync(file, { readOnly: true });
  const cookies = lite.prepare('SELECT id, name, description, access FROM sm_cookies').all();
  const cache = lite.prepare('SELECT player, cookie_id, value, timestamp FROM sm_cookie_cache').all();
  console.log(`\nclientprefs: ${cookies.length} cookies, ${cache.length} valores de jugadores`);
  if (DRY) return console.log('  [--dry-run] no se escribió nada');

  const idMap = new Map();
  for (const c of cookies) {
    await db.query('INSERT IGNORE INTO sm_cookies (name, description, access) VALUES (?, ?, ?)', [c.name, c.description || '', c.access ?? 0]);
    const row = await db.one('SELECT id FROM sm_cookies WHERE name = ?', [c.name]);
    idMap.set(c.id, row.id);
  }
  const rows = [];
  for (const c of cache) {
    const id = idMap.get(c.cookie_id);
    const player = normSteam(c.player) || String(c.player || '').slice(0, 65);
    if (id && player) rows.push([player, id, String(c.value ?? '').slice(0, 100), Number(c.timestamp) || 0]);
  }
  for (let i = 0; i < rows.length; i += BATCH) {
    await db.query(
      `INSERT INTO sm_cookie_cache (player, cookie_id, value, timestamp) VALUES ?
       ON DUPLICATE KEY UPDATE value = IF(VALUES(timestamp) >= timestamp, VALUES(value), value), timestamp = GREATEST(VALUES(timestamp), timestamp)`,
      [rows.slice(i, i + BATCH)],
    );
    process.stdout.write(`\r  escribiendo... ${Math.min(i + BATCH, rows.length)}/${rows.length}`);
  }
  console.log(`\n  listo: ${rows.length} valores migrados`);
}

(async () => {
  console.log(`Destino: ${config.db.host}/${config.db.database}${DRY ? '  (modo prueba)' : ''}`);
  if (ONLY === 'all' || ONLY === 'lr') await migrateLR();
  if (ONLY === 'all' || ONLY === 'cookies') {
    if (!DRY) await require('../src/migrate').migrate();
    await migrateClientprefs();
  }
})()
  .catch((e) => { console.error('\nError:', e.message); process.exitCode = 1; })
  .finally(() => db.pool.end());
