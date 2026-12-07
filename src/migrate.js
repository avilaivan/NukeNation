const fs = require('fs');
const path = require('path');
const { pool } = require('./db');

async function migrate() {
  const sql = fs.readFileSync(path.join(__dirname, '..', 'sql', 'schema.sql'), 'utf8');
  const statements = sql
    .split('\n')
    .filter((l) => !l.trim().startsWith('--'))
    .join('\n')
    .split(';')
    .map((s) => s.trim())
    .filter(Boolean);
  for (const st of statements) {
    await pool.query(st);
  }
  // Columnas agregadas despues de la primera version (CREATE IF NOT EXISTS no las suma solo)
  await ensureColumn('web_users', 'steam2', "VARCHAR(32) NOT NULL DEFAULT '' AFTER `account_id`");
  await ensureColumn('web_orders', 'steam2', "VARCHAR(32) NOT NULL DEFAULT '' AFTER `account_id`");
  await pool.query("UPDATE web_users SET steam2 = CONCAT('STEAM_0:', account_id % 2, ':', account_id DIV 2) WHERE steam2 = ''");
  await pool.query("UPDATE web_orders SET steam2 = CONCAT('STEAM_0:', account_id % 2, ':', account_id DIV 2) WHERE steam2 = ''");
  return statements.length;
}

async function ensureColumn(table, column, definition) {
  const [rows] = await pool.query(
    'SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ?',
    [table, column],
  );
  if (!rows.length) await pool.query(`ALTER TABLE \`${table}\` ADD COLUMN \`${column}\` ${definition}`);
}

module.exports = { migrate };
