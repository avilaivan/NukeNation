// Gestion de VIP directamente sobre la tabla vip_users que lee sistemavipmysql.sp (sin RCON)
const db = require('../db');
const config = require('../config');

const GROUP_RANK = { elite: 1, 'mítico': 2, mitico: 2 };
const now = () => Math.floor(Date.now() / 1000);

function normalizeGroup(g) {
  if (!g) return g;
  return /^m[ií]tico$/i.test(g) ? 'Mítico' : /^elite$/i.test(g) ? 'Elite' : g;
}

function describe(row) {
  if (!row) return { active: false };
  const permanent = Number(row.expires) === 0;
  const expires = Number(row.expires);
  const active = permanent || expires > now();
  return {
    active,
    permanent,
    group: normalizeGroup(row.vip_group),
    expires,
    daysLeft: permanent ? null : Math.max(0, Math.ceil((expires - now()) / 86400)),
    name: row.name,
  };
}

async function getVip(accountId) {
  const row = await db.one('SELECT account_id, name, vip_group, expires FROM vip_users WHERE account_id = ?', [accountId]);
  return describe(row);
}

/**
 * Acredita dias de VIP. Si ya es VIP suma desde el vencimiento actual; si esta vencido, desde ahora.
 * Nunca baja de grupo (Mítico > Elite) y nunca toca un VIP permanente.
 * Sentencia unica => atomica aunque vip_users sea MyISAM.
 */
async function grantVip({ accountId, name, days, group = config.vip.group }) {
  const seconds = Math.round(days * 86400);
  const g = normalizeGroup(group);
  const safeName = String(name || 'web').slice(0, 64);
  await db.query(
    `INSERT INTO vip_users (account_id, name, lastvisit, vip_group, expires)
     VALUES (?, ?, UNIX_TIMESTAMP(), ?, UNIX_TIMESTAMP() + ?)
     ON DUPLICATE KEY UPDATE
       vip_group = IF(vip_users.expires <> 0 AND vip_users.expires < UNIX_TIMESTAMP(), VALUES(vip_group),
                    IF(? >= IF(vip_users.vip_group IN ('Mítico','Mitico'), 2, 1), VALUES(vip_group), vip_users.vip_group)),
       expires   = IF(vip_users.expires = 0, 0, GREATEST(vip_users.expires, UNIX_TIMESTAMP()) + ?),
       name      = IF(vip_users.name IN ('', 'unknown', 'desconectado'), VALUES(name), vip_users.name)`,
    [accountId, safeName, g, seconds, GROUP_RANK[g.toLowerCase()] || 1, seconds],
  );
  return getVip(accountId);
}

async function setVip({ accountId, name, group, expires }) {
  await db.query(
    `REPLACE INTO vip_users (account_id, name, lastvisit, vip_group, expires) VALUES (?, ?, UNIX_TIMESTAMP(), ?, ?)`,
    [accountId, String(name || 'web').slice(0, 64), normalizeGroup(group), expires],
  );
  return getVip(accountId);
}

async function removeVip(accountId) {
  await db.query('DELETE FROM vip_users WHERE account_id = ?', [accountId]);
}

// ---------------------------------------------------------------------------
// Niveles y medallas del perfil (segun meses VIP acumulados en la web)
// ---------------------------------------------------------------------------
const LEVELS = [
  { level: 0, key: 'civil', name: 'Civil', min: 0, color: '#5b6b7f', desc: 'Todavía sin VIP' },
  { level: 1, key: 'isotopo', name: 'Isótopo', min: 1, color: '#d08a4c', desc: '1 mes de VIP' },
  { level: 2, key: 'reactor', name: 'Reactor', min: 3, color: '#c7d2de', desc: '3 meses de VIP' },
  { level: 3, key: 'fision', name: 'Fisión', min: 6, color: '#f2c14e', desc: '6 meses de VIP' },
  { level: 4, key: 'fusion', name: 'Fusión', min: 12, color: '#2fc0ff', desc: '12 meses de VIP' },
  { level: 5, key: 'supernova', name: 'Supernova', min: 24, color: '#b06cff', desc: '24 meses de VIP' },
  { level: 6, key: 'nucleo', name: 'Núcleo', min: 36, color: '#ff4d6d', desc: '36 meses de VIP — leyenda de la comunidad' },
];

function levelFor(months) {
  let cur = LEVELS[0];
  for (const l of LEVELS) if (months >= l.min) cur = l;
  const next = LEVELS.find((l) => l.min > months) || null;
  const progress = next ? Math.round(((months - cur.min) / (next.min - cur.min)) * 100) : 100;
  return { ...cur, months, next, progress };
}

async function getHistory(steamid64) {
  return db.query(
    'SELECT id, vip_group, days, source, expires_after, created_at FROM web_vip_history WHERE steamid64 = ? ORDER BY id DESC LIMIT 100',
    [steamid64],
  );
}

async function monthsOf(steamid64) {
  const r = await db.one('SELECT COALESCE(SUM(days),0) d FROM web_vip_history WHERE steamid64 = ?', [steamid64]);
  return Math.floor(Number(r.d) / 30);
}

// Medallas visibles según el rol:
//  - jugador: solo las que puede conseguir jugando (las de staff/admin/fundador no se muestran)
//  - staff: además la de staff, y la de admin en gris (puede llegar a tenerla)
//  - admin: staff + admin · fundador: staff + admin + fundador
// Pionero solo se muestra si todavía se puede conseguir (o si ya la tiene).
function medalsFor({ months, vip, role, lrRank, userIndex, pioneerOpen = true }) {
  const isFounder = role === 'Fundador';
  const isAdmin = isFounder || role === 'Admin';
  const isStaff = isAdmin || role === 'Staff';
  const medals = [];
  for (const l of LEVELS.slice(1)) {
    medals.push({ key: l.key, name: l.name, desc: l.desc, color: l.color, unlocked: months >= l.min, icon: 'atom' });
  }
  medals.push({ key: 'permanente', name: 'Eterno', desc: 'VIP permanente', color: '#ffffff', unlocked: !!vip?.permanent, icon: 'infinity' });
  if (isFounder) medals.push({ key: 'fundador', name: 'Fundador', desc: 'Fundador del servidor', color: '#f2c14e', unlocked: true, icon: 'crown' });
  if (isStaff) medals.push({ key: 'admin', name: 'Admin', desc: 'Administrador de Nuke Nation', color: '#ff6b81', unlocked: isAdmin, icon: 'diamond' });
  if (isStaff) medals.push({ key: 'staff', name: 'Staff', desc: 'Miembro del staff de Nuke Nation', color: '#43e2ff', unlocked: true, icon: 'shield' });
  medals.push({ key: 'elite-global', name: 'Élite Global', desc: 'Alcanzó el rango máximo en LevelRanks', color: '#ff9f43', unlocked: lrRank >= 18, icon: 'star' });
  const pioneer = userIndex > 0 && userIndex <= 100;
  if (pioneer || pioneerOpen) medals.push({ key: 'pionero', name: 'Pionero', desc: 'Uno de los primeros 100 en registrarse en la web', color: '#7bed9f', unlocked: pioneer, icon: 'flag' });
  return medals;
}

module.exports = {
  normalizeGroup, describe, getVip, grantVip, setVip, removeVip,
  LEVELS, levelFor, getHistory, monthsOf, medalsFor,
};
