// Ejecuta sql/schema.sql manualmente:  npm run migrate
const { migrate } = require('../src/migrate');
const { pool } = require('../src/db');

migrate()
  .then((n) => { console.log(`OK: ${n} sentencias aplicadas`); })
  .catch((e) => { console.error('Error de migracion:', e.message); process.exitCode = 1; })
  .finally(() => pool.end());
