const db = require('../db');
const steam = require('./steam');
const config = require('../config');
const ADMINS = require('../data/admins.json');

async function upsertFromSteam(steamid64) {
  const s = await steam.getPlayerSummary(steamid64);
  const accountId = steam.toAccountId(steamid64);
  await db.query(
    `INSERT INTO web_users (steamid64, account_id, steam2, persona_name, avatar, profile_url, country, last_login)
     VALUES (?, ?, ?, ?, ?, ?, ?, UTC_TIMESTAMP())
     ON DUPLICATE KEY UPDATE steam2 = VALUES(steam2), persona_name = IF(VALUES(persona_name) = '', web_users.persona_name, VALUES(persona_name)),
       avatar = IF(VALUES(avatar) = '', web_users.avatar, VALUES(avatar)), profile_url = IF(VALUES(profile_url) = '', web_users.profile_url, VALUES(profile_url)),
       country = COALESCE(VALUES(country), web_users.country), last_login = UTC_TIMESTAMP()`,
    [steamid64, accountId, steam.toSteam2(steamid64, config.clientprefsSteamPrefix || 'STEAM_0'), s?.name || '', s?.avatar || '', s?.profileUrl || `https://steamcommunity.com/profiles/${steamid64}`, s?.country || null],
  );
  return getUser(steamid64);
}

async function getUser(steamid64) {
  return db.one('SELECT * FROM web_users WHERE steamid64 = ?', [steamid64]);
}

async function userIndex(steamid64) {
  const r = await db.one('SELECT COUNT(*) n FROM web_users WHERE created_at <= (SELECT created_at FROM web_users WHERE steamid64 = ?)', [steamid64]);
  return Number(r?.n || 0);
}

function adminEntry(steamid64) {
  return ADMINS.find((a) => a.steamid64 === steamid64) || null;
}

// Acceso al panel /admin: flag "z" (root) en admins.json o listado en ADMIN_STEAMIDS
function isWebAdmin(steamid64) {
  if (!steamid64) return false;
  if (config.extraAdminIds.includes(steamid64)) return true;
  const a = adminEntry(steamid64);
  return !!(a && a.flags.includes('z'));
}

async function totalUsers() {
  const r = await db.one('SELECT COUNT(*) n FROM web_users');
  return Number(r?.n || 0);
}

// Solo el fundador puede dar o quitar VIP desde la web
function isFounder(steamid64) {
  return adminEntry(steamid64)?.role === 'Fundador';
}

function isStaff(steamid64) {
  return !!adminEntry(steamid64);
}

module.exports = { upsertFromSteam, getUser, userIndex, totalUsers, adminEntry, isWebAdmin, isFounder, isStaff, ADMINS };
