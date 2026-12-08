// Completa ya mismo los nombres y fotos de Steam de todos los jugadores del ranking.
// Uso: npm run steam:sync   (necesita STEAM_API_KEY y la base en el .env)
require('dotenv').config({ quiet: true });
const { migrate } = require('../src/migrate');
const profiles = require('../src/services/profiles');
const config = require('../src/config');
const { pool } = require('../src/db');

(async () => {
  if (!config.steam.apiKey) { console.error('Falta STEAM_API_KEY en el .env'); process.exit(1); }
  await migrate();
  const n = await profiles.syncAll({ log: true });
  console.log(`Listo: ${n} perfiles actualizados.`);
  await pool.end();
})().catch((e) => { console.error(e); process.exit(1); });
