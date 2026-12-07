// Login con Steam (OpenID 2.0) + Steam Web API + conversiones de SteamID
const config = require('../config');

const STEAM_OPENID = 'https://steamcommunity.com/openid/login';
const BASE64 = 76561197960265728n;

// ---------- Conversiones ----------
function toAccountId(steamid64) {
  return Number(BigInt(steamid64) - BASE64);
}
function fromAccountId(accountId) {
  return (BASE64 + BigInt(accountId)).toString();
}
function toSteam2(steamid64, prefix = 'STEAM_0') {
  const acc = toAccountId(steamid64);
  return `${prefix}:${acc & 1}:${Math.floor(acc / 2)}`;
}
function fromSteam2(steam2) {
  const m = /^STEAM_[0-5]:([01]):(\d+)$/.exec(String(steam2).trim());
  if (!m) return null;
  return fromAccountId(Number(m[2]) * 2 + Number(m[1]));
}
function toSteam3(steamid64) {
  return `[U:1:${toAccountId(steamid64)}]`;
}
function isSteamId64(v) {
  return /^7656119\d{10}$/.test(String(v));
}

// ---------- OpenID ----------
function loginUrl() {
  const returnTo = `${config.baseUrl}/auth/steam/return`;
  const params = new URLSearchParams({
    'openid.ns': 'http://specs.openid.net/auth/2.0',
    'openid.mode': 'checkid_setup',
    'openid.return_to': returnTo,
    'openid.realm': config.baseUrl,
    'openid.identity': 'http://specs.openid.net/auth/2.0/identifier_select',
    'openid.claimed_id': 'http://specs.openid.net/auth/2.0/identifier_select',
  });
  return `${STEAM_OPENID}?${params}`;
}

// Verifica la respuesta de Steam directamente contra Steam. Devuelve el SteamID64 o null.
async function verifyLogin(query) {
  const returnTo = `${config.baseUrl}/auth/steam/return`;
  if (query['openid.mode'] !== 'id_res') return null;
  if (query['openid.op_endpoint'] !== STEAM_OPENID) return null;
  if (!String(query['openid.return_to'] || '').startsWith(returnTo)) return null;

  const claimed = String(query['openid.claimed_id'] || '');
  const m = /^https:\/\/steamcommunity\.com\/openid\/id\/(7656119\d{10})$/.exec(claimed);
  if (!m) return null;

  const body = new URLSearchParams();
  for (const [k, v] of Object.entries(query)) {
    if (k.startsWith('openid.')) body.set(k, String(v));
  }
  body.set('openid.mode', 'check_authentication');

  const res = await fetch(STEAM_OPENID, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body,
    signal: AbortSignal.timeout(10000),
  });
  const text = await res.text();
  if (!/is_valid\s*:\s*true/i.test(text)) return null;
  return m[1];
}

// ---------- Web API (con cache en memoria) ----------
const summaryCache = new Map(); // steamid64 -> { at, data }
const SUMMARY_TTL = 30 * 60 * 1000;

async function getPlayerSummaries(ids) {
  const unique = [...new Set(ids.filter(isSteamId64))];
  const out = {};
  const missing = [];
  for (const id of unique) {
    const c = summaryCache.get(id);
    if (c && Date.now() - c.at < SUMMARY_TTL) out[id] = c.data;
    else missing.push(id);
  }
  if (missing.length && config.steam.apiKey) {
    for (let i = 0; i < missing.length; i += 100) {
      const chunk = missing.slice(i, i + 100);
      try {
        const url = `https://api.steampowered.com/ISteamUser/GetPlayerSummaries/v2/?key=${config.steam.apiKey}&steamids=${chunk.join(',')}`;
        const res = await fetch(url, { signal: AbortSignal.timeout(8000) });
        const json = await res.json();
        for (const p of json?.response?.players || []) {
          const data = {
            steamid: p.steamid,
            name: p.personaname,
            avatar: p.avatarfull || p.avatarmedium || p.avatar,
            avatarSmall: p.avatarmedium || p.avatar,
            profileUrl: p.profileurl,
            country: p.loccountrycode || null,
            online: p.personastate > 0,
            inGame: p.gameid === '240',
            visibility: p.communityvisibilitystate,
          };
          summaryCache.set(p.steamid, { at: Date.now(), data });
          out[p.steamid] = data;
        }
      } catch (e) {
        console.warn('[steam] GetPlayerSummaries fallo:', e.message);
      }
    }
  }
  return out;
}

async function getPlayerSummary(id) {
  const all = await getPlayerSummaries([id]);
  return all[id] || null;
}


// Acepta cualquier formato y devuelve el SteamID64 (o null):
//   76561199407612552 | STEAM_0:0:723673412 | [U:1:1447346824] | 1447346824 (account id)
//   https://steamcommunity.com/profiles/76561199407612552 | https://steamcommunity.com/id/<vanity>
async function resolveAnyId(input) {
  const s = String(input || '').trim();
  if (!s) return null;
  if (isSteamId64(s)) return s;
  const s2 = fromSteam2(s);
  if (s2) return s2;
  const s3 = /^\[?U:1:(\d+)\]?$/i.exec(s);
  if (s3) return fromAccountId(Number(s3[1]));
  const prof = /steamcommunity\.com\/profiles\/(7656119\d{10})/i.exec(s);
  if (prof) return prof[1];
  if (/^\d{1,10}$/.test(s) && Number(s) > 0) return fromAccountId(Number(s));
  const vanity = /steamcommunity\.com\/id\/([\w-]{2,64})/i.exec(s);
  if (vanity && config.steam.apiKey) {
    try {
      const r = await fetch(`https://api.steampowered.com/ISteamUser/ResolveVanityURL/v1/?key=${config.steam.apiKey}&vanityurl=${encodeURIComponent(vanity[1])}`);
      const j = await r.json();
      if (j?.response?.success === 1 && isSteamId64(j.response.steamid)) return j.response.steamid;
    } catch (_) { /* sin red o key invalida */ }
  }
  return null;
}

// Todos los formatos de un mismo jugador (para mostrar y copiar)
function allIds(steamid64) {
  return {
    steam2: toSteam2(steamid64, 'STEAM_0'),
    steam3: toSteam3(steamid64),
    steamid64: String(steamid64),
    accountId: toAccountId(steamid64),
    profileUrl: `https://steamcommunity.com/profiles/${steamid64}`,
  };
}

module.exports = {
  resolveAnyId, allIds,
  toAccountId, fromAccountId, toSteam2, fromSteam2, toSteam3, isSteamId64,
  loginUrl, verifyLogin, getPlayerSummaries, getPlayerSummary,
};
