const db = require('../db');

async function log(actor, action, details) {
  try {
    await db.query('INSERT INTO web_audit (actor, action, details) VALUES (?, ?, ?)', [
      actor || null, action, details ? JSON.stringify(details).slice(0, 60000) : null,
    ]);
  } catch (e) {
    console.error('[audit]', action, e.message);
  }
}

module.exports = { log };
