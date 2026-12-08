// Copia los efectos guardados por el servidor (clientprefs en SQLite) a la MySQL que lee la web.
// Uso:
//   node scripts/migrate-clientprefs.js game-config/clientprefs-sqlite.sq3            -> simulación (no escribe)
//   node scripts/migrate-clientprefs.js game-config/clientprefs-sqlite.sq3 --aplicar  -> escribe en la MySQL
// Es seguro repetirlo: si un valor ya existe en MySQL se queda el más nuevo (por timestamp).
// Lee la conexión de .env (DB_HOST, DB_USER, DB_PASSWORD, DB_NAME).
require('dotenv').config({ quiet: true });
const { DatabaseSync } = require('node:sqlite');
const mysql = require('mysql2/promise');

const file = process.argv[2];
const apply = process.argv.includes('--aplicar');
if (!file) { console.error('Falta la ruta al .sq3'); process.exit(1); }

(async () => {
  const lite = new DatabaseSync(file, { readOnly: true });
  const cookies = lite.prepare('SELECT id, name, description, access FROM sm_cookies').all();
  const total = lite.prepare('SELECT COUNT(*) n FROM sm_cookie_cache').get().n;
  const players = lite.prepare('SELECT COUNT(DISTINCT player) n FROM sm_cookie_cache').get().n;
  const tooLong = lite.prepare('SELECT COUNT(*) n FROM sm_cookie_cache WHERE length(value) > 100 OR length(player) > 65').get().n;

  const my = await mysql.createConnection({
    host: process.env.DB_HOST, port: Number(process.env.DB_PORT) || 3306, user: process.env.DB_USER,
    password: process.env.DB_PASSWORD, database: process.env.DB_NAME, charset: 'utf8mb4', connectTimeout: 15000,
  });
  const [[before]] = await my.query('SELECT (SELECT COUNT(*) FROM sm_cookies) cookies, (SELECT COUNT(*) FROM sm_cookie_cache) filas');

  console.log(`SQLite: ${cookies.length} efectos/preferencias, ${total} valores guardados, ${players} jugadores`);
  console.log(`MySQL ${process.env.DB_NAME} antes: ${before.cookies} cookies, ${before.filas} valores`);
  if (tooLong) console.log(`Aviso: ${tooLong} valores exceden el largo de la tabla MySQL y se recortan`);

  // Cada cookie se busca por nombre en MySQL; si no está se crea (con el mismo id si está libre)
  const [existing] = await my.query('SELECT id, name FROM sm_cookies');
  const byName = new Map(existing.map((r) => [r.name, r.id]));
  const usedIds = new Set(existing.map((r) => r.id));
  const idMap = new Map(); // id SQLite -> id MySQL
  const toCreate = [];
  for (const c of cookies) {
    if (byName.has(c.name)) idMap.set(c.id, byName.get(c.name));
    else toCreate.push(c);
  }
  console.log(`Efectos a crear en MySQL: ${toCreate.length} · ya existentes: ${cookies.length - toCreate.length}`);

  if (!apply) {
    const vip = lite.prepare(`SELECT c.name, COUNT(*) n FROM sm_cookie_cache cc JOIN sm_cookies c ON c.id = cc.cookie_id
      WHERE c.name LIKE 'VIP_%' OR c.name LIKE '%trails%' OR c.name LIKE 'smoke%' GROUP BY c.name ORDER BY n DESC`).all();
    console.log('\nValores de efectos VIP que se copiarían:');
    for (const v of vip) console.log(`  ${v.name.padEnd(28)} ${v.n}`);
    console.log('\nSimulación: no se escribió nada. Para aplicar agregá --aplicar');
    await my.end();
    return;
  }

  for (const c of toCreate) {
    const id = usedIds.has(c.id) ? null : c.id;
    const [r] = await my.query('INSERT INTO sm_cookies (id, name, description, access) VALUES (?, ?, ?, ?)',
      [id, String(c.name).slice(0, 30), c.description, c.access]);
    idMap.set(c.id, id ?? r.insertId);
    usedIds.add(id ?? r.insertId);
  }

  const stmt = lite.prepare('SELECT player, cookie_id, value, timestamp FROM sm_cookie_cache LIMIT ? OFFSET ?');
  const BATCH = 2000;
  let done = 0;
  for (let off = 0; off < total; off += BATCH) {
    const rows = stmt.all(BATCH, off)
      .filter((r) => idMap.has(r.cookie_id))
      .map((r) => [String(r.player).slice(0, 65), idMap.get(r.cookie_id), r.value == null ? null : String(r.value).slice(0, 100), Number(r.timestamp) || 0]);
    if (rows.length) {
      // Si la fila ya existe se queda el valor más nuevo
      await my.query(`INSERT INTO sm_cookie_cache (player, cookie_id, value, timestamp) VALUES ?
        ON DUPLICATE KEY UPDATE value = IF(VALUES(timestamp) >= timestamp, VALUES(value), value),
                                timestamp = GREATEST(timestamp, VALUES(timestamp))`, [rows]);
    }
    done += rows.length;
    if ((off / BATCH) % 20 === 0) console.log(`  ${done}/${total}`);
  }
  const [[after]] = await my.query('SELECT (SELECT COUNT(*) FROM sm_cookies) cookies, (SELECT COUNT(*) FROM sm_cookie_cache) filas');
  console.log(`Listo. MySQL después: ${after.cookies} cookies, ${after.filas} valores`);
  await my.end();
})().catch((e) => { console.error('Error:', e.message); process.exit(1); });
