const express = require('express');
const config = require('../config');
const { asyncH } = require('../middleware');
const serverStatus = require('../services/serverStatus');
const ranking = require('../services/ranking');
const topweapon = require('../services/topweapon');
const { weaponInfo } = require('../data/weapons');
const discord = require('../services/discord');
const steam = require('../services/steam');
const users = require('../services/users');
const vip = require('../services/vip');
const content = require('../data/content');

const router = express.Router();

router.get('/', asyncH(async (req, res) => {
  const [status, news, top, invite, summary] = await Promise.all([
    serverStatus.getStatus(),
    discord.getNews(3),
    ranking.top({ limit: 5 }).catch(() => ({ rows: [] })),
    discord.getInvite(),
    ranking.summary(),
  ]);
  res.render('home', {
    title: 'Nuke Nation | Servidor de Counter-Strike: Source',
    status, news, top: top.rows, invite, summary,
    benefits: content.VIP_BENEFITS, price: config.vip,
  });
}));

router.get('/api/status', asyncH(async (req, res) => {
  const s = await serverStatus.getStatus();
  // Cloudflare la guarda 10 s: cientos de pestañas abiertas = 1 pedido a Render cada 10 s
  res.set('Cache-Control', 'public, max-age=5, s-maxage=10');
  res.json(s);
}));

router.get('/servidor', asyncH(async (req, res) => {
  const [status, invite, info] = await Promise.all([serverStatus.getStatus(), discord.getInvite(), discord.getChannelPosts(config.discord.infoChannelId)]);
  res.render('server', { title: 'Servidor | Nuke Nation', status, invite, info });
}));

router.get('/ranking', asyncH(async (req, res) => {
  const perPage = 50;
  const page = Math.max(1, parseInt(req.query.page, 10) || 1);
  const q = String(req.query.q || '').trim().slice(0, 40);
  const order = Object.keys(ranking.ORDERS).includes(req.query.order) ? req.query.order : 'value';
  const tier = ranking.TIERS.includes(req.query.tier) ? req.query.tier : '';
  const active = [7, 30, 90].includes(Number(req.query.active)) ? Number(req.query.active) : 0;
  const data = await ranking.top({ limit: perPage, offset: (page - 1) * perPage, search: q, order, tier, active });
  res.render('ranking', {
    title: 'Ranking | Nuke Nation', rows: data.rows, total: data.total, page,
    pages: Math.max(1, Math.ceil(data.total / perPage)), q, order, tier, active,
  });
}));

router.get('/staff', asyncH(async (req, res) => {
  const visible = users.ADMINS.filter((a) => a.visible !== false);
  const summaries = await steam.getPlayerSummaries(visible.map((a) => a.steamid64));
  const order = { Fundador: 0, Admin: 1, Staff: 2 };
  const staff = visible
    .map((a) => ({ ...a, steam: summaries[a.steamid64] || null }))
    .sort((a, b) => (order[a.role] ?? 9) - (order[b.role] ?? 9) || b.immunity - a.immunity);
  res.render('staff', { title: 'Staff | Nuke Nation', staff });
}));

router.get('/reglas', asyncH(async (req, res) => {
  const fallback = { rules: content.RULES, footer: content.RULES_FOOTER };
  const r = await discord.getRules(fallback);
  res.render('rules', { title: 'Reglas | Nuke Nation', rules: r.rules, footer: r.footer || content.RULES_FOOTER, rulesSource: r.source });
}));

router.get('/noticias', asyncH(async (req, res) => {
  const news = await discord.getNews(20);
  res.render('news', { title: 'Noticias | Nuke Nation', news });
}));

// Perfil publico de cualquier jugador (SteamID64, STEAM_0:x:y o account id)
router.get('/perfil/:id', asyncH(async (req, res) => {
  let raw = String(req.params.id);
  try { raw = decodeURIComponent(raw); } catch (_) { /* ya viene decodificado */ }
  const id = await steam.resolveAnyId(raw.slice(0, 200));
  if (!id) return res.status(404).render('error', { title: 'Perfil no encontrado', message: 'SteamID inválido.' });

  const accountId = steam.toAccountId(id);
  const [summary, webUser, vipInfo, stats, months, history] = await Promise.all([
    steam.getPlayerSummary(id),
    users.getUser(id),
    vip.getVip(accountId),
    ranking.playerStats(id),
    vip.monthsOf(id).catch(() => 0),
    vip.getHistory(id).catch(() => []),
  ]);
  if (!summary && !webUser && !stats && !vipInfo.active) {
    return res.status(404).render('error', { title: 'Perfil no encontrado', message: 'Este jugador todavía no pasó por Nuke Nation.' });
  }
  const admin = users.adminEntry(id);
  const level = vip.levelFor(months);
  const [idx, totalUsers, weapons] = await Promise.all([
    webUser ? users.userIndex(id) : 0,
    users.totalUsers().catch(() => 0),
    ranking.playerWeapons(id).then((ws) => ws.map((w) => ({ ...w, name: weaponInfo(w.weapon).name }))),
  ]);
  const medals = vip.medalsFor({
    months, vip: vipInfo, role: admin?.role || null, lrRank: stats?.rank?.index || 0, userIndex: idx, pioneerOpen: totalUsers < 100,
  });
  const viewer = req.session.user;

  res.render('profile', {
    title: `${summary?.name || webUser?.persona_name || stats?.name || 'Jugador'} | Nuke Nation`,
    description: `Perfil de ${summary?.name || webUser?.persona_name || stats?.name || 'jugador'} en Nuke Nation CS:Source${stats ? `: puesto #${stats.pos} del ranking, ${stats.points} puntos, rango ${stats.rank?.name || 'sin rango'}, ${stats.kills ?? 0} kills` : ''}${vipInfo.active ? ', VIP Mítico' : ''}.`,
    profile: {
      steamid64: id, steam2: steam.toSteam2(id), steam3: steam.toSteam3(id),
      name: summary?.name || webUser?.persona_name || stats?.name || 'Jugador',
      avatar: summary?.avatar || webUser?.avatar || '/img/logo-mark.png',
      profileUrl: summary?.profileUrl || `https://steamcommunity.com/profiles/${id}`,
      country: summary?.country || webUser?.country || stats?.country || null,
      memberSince: webUser?.created_at,
    },
    isOwn: viewer?.steamid64 === id,
    admin, vipInfo, stats, level, medals, history, weapons, levels: vip.LEVELS, weaponsSince: ranking.TOPWEAPON_SINCE,
  });
}));

router.get('/perfil', (req, res) => {
  if (!req.session.user) return res.redirect('/auth/steam');
  res.redirect(`/perfil/${req.session.user.steamid64}`);
});

router.get('/buscar', (req, res) => {
  const q = String(req.query.q || '').trim();
  const sid = steam.isSteamId64(q) ? q : steam.fromSteam2(q);
  if (sid) return res.redirect(`/perfil/${sid}`);
  const m = /steamcommunity\.com\/profiles\/(7656119\d{10})/.exec(q);
  if (m) return res.redirect(`/perfil/${m[1]}`);
  return res.redirect(`/ranking?q=${encodeURIComponent(q)}`);
});

// Top armas: SOLO datos del plugin topweapon.sp (nn_topweapon_*), nunca de LevelRanks
router.get('/topweapon', asyncH(async (req, res) => {
  const [data, aces] = await Promise.all([topweapon.overview(), topweapon.aces()]);
  res.render('topweapon', { title: 'Top armas y ACEs | Nuke Nation', ...data, aces, since: topweapon.SINCE });
}));

router.get('/topweapon/:weapon', asyncH(async (req, res) => {
  const key = String(req.params.weapon).toLowerCase();
  const [w, weapons] = await Promise.all([topweapon.weapon(key), topweapon.weaponList()]);
  if (!w) return res.status(404).render('error', { title: 'Arma sin datos', message: 'Todavía no hay kills registradas con esa arma.' });
  res.render('topweapon-weapon', {
    title: `Top ${w.name} | Nuke Nation`,
    description: `Ranking de kills con ${w.name} en Nuke Nation CS:Source: ${w.players} jugadores y ${w.total} kills. Líder: ${w.list[0].name} con ${w.list[0].kills}.`,
    w, weapons, since: topweapon.SINCE,
  });
}));

router.get('/health', (req, res) => res.set('Cache-Control', 'no-store').json({ ok: true, bot: require('../services/discord-bot').status() }));

module.exports = router;
