// OPCIONAL (correr una sola vez): reconoce en el perfil a los VIP que ya existian antes de la web,
// para que no arranquen en nivel "Civil".
//   VIP con vencimiento -> 1 mes   |   VIP permanente -> 12 meses (nivel Fusión)
// Uso: node scripts/seed-vip-history.js
const db = require('../src/db');
const steam = require('../src/services/steam');

(async () => {
  const vips = await db.query('SELECT account_id, vip_group, expires FROM vip_users WHERE expires = 0 OR expires > UNIX_TIMESTAMP()');
  let n = 0;
  for (const v of vips) {
    const sid = steam.fromAccountId(v.account_id);
    const exists = await db.one("SELECT 1 x FROM web_vip_history WHERE steamid64 = ? AND source = 'migration'", [sid]);
    if (exists) continue;
    const days = Number(v.expires) === 0 ? 360 : 30;
    await db.query(
      "INSERT INTO web_vip_history (steamid64, vip_group, days, source, expires_after) VALUES (?, ?, ?, 'migration', ?)",
      [sid, v.vip_group, days, v.expires],
    );
    n++;
  }
  console.log(`Historial inicial creado para ${n} VIPs (de ${vips.length} activos).`);
})().catch((e) => { console.error(e.message); process.exitCode = 1; }).finally(() => db.pool.end());
