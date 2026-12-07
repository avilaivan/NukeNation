const mysql = require('mysql2/promise');
const config = require('./config');

const pool = mysql.createPool({
  host: config.db.host,
  port: config.db.port,
  user: config.db.user,
  password: config.db.password,
  database: config.db.database,
  ssl: config.db.ssl ? { rejectUnauthorized: false } : undefined,
  charset: 'utf8mb4',
  waitForConnections: true,
  connectionLimit: 8,
  enableKeepAlive: true,
  connectTimeout: 10000,
  timezone: 'Z',
});

// Toda la web trabaja en UTC (DATETIME y UTC_TIMESTAMP coherentes)
pool.pool.on('connection', (conn) => {
  conn.query("SET time_zone = '+00:00'");
});

async function query(sql, params) {
  const [rows] = await pool.query(sql, params);
  return rows;
}

async function one(sql, params) {
  const rows = await query(sql, params);
  return rows[0] || null;
}

module.exports = { pool, query, one };
