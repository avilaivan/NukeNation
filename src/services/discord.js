// Discord: noticias desde el canal de anuncios (bot) + contador de miembros (invite publica)
const config = require('../config');
const db = require('../db');

const API = 'https://discord.com/api/v10';
let newsCache = { at: 0, data: [] };
let inviteCache = { at: 0, data: null };

function escapeHtml(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

// Markdown basico de Discord -> HTML seguro
function discordMarkdown(text, msg = {}) {
  let s = escapeHtml(text || '');
  s = s.replace(/&lt;a?:(\w+):(\d+)&gt;/g, (_, n, id) => `<img class="emoji" alt=":${n}:" src="https://cdn.discordapp.com/emojis/${id}.webp?size=32">`);
  s = s.replace(/&lt;@&amp;(\d+)&gt;/g, (_, id) => {
    const role = (msg.mention_roles || []).includes(id) ? '@rol' : '@rol';
    return `<span class="mention">${role}</span>`;
  });
  s = s.replace(/&lt;@!?(\d+)&gt;/g, (_, id) => {
    const u = (msg.mentions || []).find((m) => m.id === id);
    return `<span class="mention">@${escapeHtml(u?.global_name || u?.username || 'usuario')}</span>`;
  });
  s = s.replace(/&lt;#(\d+)&gt;/g, '<span class="mention">#canal</span>');
  s = s.replace(/@everyone|@here/g, '<span class="mention">$&</span>');
  s = s.replace(/^### (.+)$/gm, '<h4>$1</h4>').replace(/^## (.+)$/gm, '<h3>$1</h3>').replace(/^# (.+)$/gm, '<h3>$1</h3>');
  s = s.replace(/\*\*(.+?)\*\*/gs, '<strong>$1</strong>').replace(/__(.+?)__/gs, '<u>$1</u>');
  s = s.replace(/(^|[^*])\*(?!\s)(.+?)\*/g, '$1<em>$2</em>').replace(/~~(.+?)~~/g, '<s>$1</s>');
  // Marcas de tiempo de Discord <t:1700000000:R> -> fecha en hora argentina
  s = s.replace(/&lt;t:(\d{1,12})(?::\w)?&gt;/g, (_, t) => new Date(Number(t) * 1000)
    .toLocaleString('es-AR', { timeZone: 'America/Argentina/Buenos_Aires', dateStyle: 'short', timeStyle: 'short' }));
  s = s.replace(/```(?:[a-z0-9+-]*\n)?([\s\S]*?)```/gi, (_, c) => `<code>${c.trim()}</code>`);
  s = s.replace(/`([^`]+)`/g, '<code>$1</code>');
  s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noopener nofollow">$1</a>');
  s = s.replace(/(^|[\s(])(https?:\/\/[^\s<]+)/g, '$1<a href="$2" target="_blank" rel="noopener nofollow">$2</a>');
  return s.replace(/\n/g, '<br>');
}

function firstLineTitle(content) {
  const line = String(content || '').split('\n').map((l) => l.replace(/[#*_~`>]/g, '').replace(/<a?:\w+:\d+>/g, '').replace(/@(everyone|here)|<@[!&]?\d+>/g, '').trim()).find(Boolean);
  return line ? line.slice(0, 120) : 'Anuncio';
}

async function channelMessages(channelId, limit) {
  const res = await fetch(`${API}/channels/${channelId}/messages?limit=${limit}`, {
    headers: { Authorization: `Bot ${config.discord.botToken}` },
    signal: AbortSignal.timeout(10000),
  });
  if (!res.ok) throw new Error(`Discord ${res.status} en canal ${channelId}`);
  return res.json();
}

async function fetchDiscordNews() {
  const { botToken, newsChannelIds } = config.discord;
  if (!botToken || !newsChannelIds.length) return [];
  const lists = await Promise.all(newsChannelIds.map((id) => channelMessages(id, 15).catch((e) => { console.warn('[discord]', e.message); return []; })));
  return lists.flat()
    .filter((m) => [0, 19, 20, 23].includes(m.type))
    .filter((m) => m.content || m.embeds?.length || m.attachments?.length)
    .map((m) => {
      const embed = m.embeds?.[0];
      const image = m.attachments?.find((a) => /^image\//.test(a.content_type || ''))?.url || embed?.image?.url || embed?.thumbnail?.url || null;
      const content = m.content || [embed?.title, embed?.description].filter(Boolean).join('\n');
      return {
        id: m.id,
        source: 'discord',
        title: embed?.title || firstLineTitle(content),
        html: discordMarkdown(content, m),
        image,
        author: m.author?.global_name || m.author?.username || 'Staff',
        authorAvatar: m.author?.avatar ? `https://cdn.discordapp.com/avatars/${m.author.id}/${m.author.avatar}.webp?size=64` : null,
        date: new Date(m.timestamp),
        url: m.guild_id ? `https://discord.com/channels/${m.guild_id}/${m.channel_id}/${m.id}` : null,
      };
    });
}

async function getNews(limit = 10) {
  if (Date.now() - newsCache.at < 5 * 60 * 1000 && newsCache.data.length) return newsCache.data.slice(0, limit);
  let items = [];
  try { items = items.concat(await fetchDiscordNews()); } catch (e) { console.warn('[discord] noticias:', e.message); }
  try {
    const rows = await db.query('SELECT id, title, body, image_url, author, created_at FROM web_news ORDER BY id DESC LIMIT 20');
    items = items.concat(rows.map((r) => ({
      id: `w${r.id}`, source: 'web', title: r.title, html: discordMarkdown(r.body), image: r.image_url,
      author: r.author, date: new Date(r.created_at),
    })));
  } catch (_) { /* tabla aun no creada */ }
  items.sort((a, b) => b.date - a.date);
  newsCache = { at: Date.now(), data: items };
  return items.slice(0, limit);
}

// ---------------- Reglas desde el canal #reglas ----------------
// Se aceptan reglas numeradas ("1. Título", "**1)** Título", "1️⃣ Título", "## 1 - Título")
// o embeds con un campo por regla. El texto que sigue a cada título es la descripción.
let rulesCache = { at: 0, data: null };
const RULE_START = /^\s*(?:[*_~>#\s]|\|\|)*(\d{1,2})(?:️?⃣|\s*[.)\-–—:º°]|\s+(?=[A-ZÁÉÍÓÚÑ¿¡]))\s*(?:[*_~]|\|\|)*\s*(.*)$/u;
const clean = (s) => String(s || '').replace(/<a?:\w+:\d+>/g, '').replace(/[*_~`>#|]/g, '').replace(/\s+/g, ' ').trim();

function parseRules(text) {
  const rules = [];
  const tail = [];
  let cur = null;
  for (const raw of String(text).split('\n')) {
    const m = RULE_START.exec(raw);
    if (m && clean(m[2]).length > 2) {
      let title = clean(m[2]);
      let body = '';
      // "Título: descripción" o "Título - descripción" en la misma línea
      const sp = /^(.{3,90}?)(?:\s[-–—]\s|:\s)(.{20,})$/.exec(title);
      if (sp) { title = sp[1].trim(); body = sp[2].trim(); }
      // "Título. Descripción..." en la misma línea: se corta en el primer punto
      const dot = !sp && title.length > 60 && /^(.{3,90}?)\.\s+(.{10,})$/.exec(title);
      if (dot) { title = dot[1].trim(); body = dot[2].trim(); }
      if (cur && tail.length) cur.lines.push('', ...tail); // párrafo extra de la regla anterior
      tail.length = 0;
      cur = { title, lines: body ? [body] : [], blankAfter: false };
      rules.push(cur);
      continue;
    }
    if (!cur) continue; // texto antes de la primera regla
    if (!raw.trim()) { cur.blankAfter = true; continue; }
    // un párrafo separado por línea en blanco después de la última regla puede ser el pie
    if (cur.blankAfter && cur.lines.length) tail.push(raw);
    else { cur.lines.push(...tail, raw); tail.length = 0; }
  }
  return {
    rules: rules.map((r) => {
      const t = r.lines.join('\n').trim();
      return { title: r.title, text: clean(t), html: discordMarkdown(t), severe: /ban\s+permanente|permanente/i.test(`${r.title} ${t}`) };
    }),
    footer: tail.length ? clean(tail.join(' ')) : null,
  };
}

async function fetchDiscordRules() {
  const { botToken, rulesChannelId } = config.discord;
  if (!botToken || !rulesChannelId) return null;
  const msgs = (await channelMessages(rulesChannelId, 50)).reverse(); // del más viejo al más nuevo
  // Embeds con campos: un campo = una regla
  const fields = msgs.flatMap((m) => (m.embeds || []).flatMap((e) => e.fields || []));
  if (fields.length >= 3) {
    return {
      rules: fields.map((f) => ({
        title: clean(f.name).replace(/^\d{1,2}\s*[.)\-–:]?\s*/, ''), text: clean(f.value), html: discordMarkdown(f.value), severe: /permanente/i.test(f.value),
      })),
      footer: null,
    };
  }
  const text = msgs.map((m) => [m.content, ...(m.embeds || []).map((e) => [e.title, e.description].filter(Boolean).join('\n'))]
    .filter(Boolean).join('\n')).join('\n\n');
  const parsed = parseRules(text);
  return parsed.rules.length >= 3 ? parsed : null;
}

// Devuelve { rules, footer, source }: las del canal de Discord si están configuradas, si no las de content.js
async function getRules(fallback) {
  if (rulesCache.data && Date.now() - rulesCache.at < 5 * 60 * 1000) return rulesCache.data;
  let data = null;
  try { data = await fetchDiscordRules(); } catch (e) { console.warn('[discord] reglas:', e.message); }
  if (data) data.source = 'discord';
  else data = { ...fallback, source: 'web' };
  rulesCache = { at: Date.now(), data };
  return data;
}

function clearNewsCache() { newsCache = { at: 0, data: [] }; rulesCache = { at: 0, data: null }; postsCache.clear(); }

async function getInvite() {
  if (inviteCache.data && Date.now() - inviteCache.at < 10 * 60 * 1000) return inviteCache.data;
  try {
    const res = await fetch(`${API}/invites/${config.discord.invite}?with_counts=true`, { signal: AbortSignal.timeout(8000) });
    if (!res.ok) throw new Error(String(res.status));
    const j = await res.json();
    inviteCache = {
      at: Date.now(),
      data: {
        url: `https://discord.gg/${config.discord.invite}`,
        name: j.guild?.name,
        members: j.approximate_member_count,
        online: j.approximate_presence_count,
        icon: j.guild?.icon ? `https://cdn.discordapp.com/icons/${j.guild.id}/${j.guild.icon}.webp?size=128` : null,
      },
    };
  } catch (e) {
    console.warn('[discord] invite:', e.message);
    if (!inviteCache.data) inviteCache = { at: Date.now(), data: { url: `https://discord.gg/${config.discord.invite}` } };
  }
  return inviteCache.data;
}

// ---------------- Canales de contenido (info del servidor, VIP) ----------------
// Muestran en la web lo publicado en un canal de Discord, en el orden en que se escribió.
const postsCache = new Map(); // channelId -> { at, data }

function toPost(m) {
  const embed = m.embeds?.[0];
  const content = m.content || [embed?.title, embed?.description].filter(Boolean).join('\n');
  const fields = (m.embeds || []).flatMap((e) => e.fields || []).map((f) => `**${f.name}**\n${f.value}`).join('\n\n');
  const text = [content, fields].filter(Boolean).join('\n\n');
  return {
    id: m.id,
    html: discordMarkdown(text, m),
    image: m.attachments?.find((a) => /^image\//.test(a.content_type || ''))?.url || embed?.image?.url || null,
    date: new Date(m.edited_timestamp || m.timestamp),
  };
}

async function getChannelPosts(channelId, limit = 20) {
  if (!config.discord.botToken || !channelId) return [];
  const c = postsCache.get(channelId);
  if (c && Date.now() - c.at < 5 * 60 * 1000) return c.data;
  let data = c?.data || [];
  try {
    const msgs = (await channelMessages(channelId, limit)).reverse();
    data = msgs.filter((m) => [0, 19, 20, 23].includes(m.type)).filter((m) => m.content || m.embeds?.length || m.attachments?.length).map(toPost);
  } catch (e) { console.warn('[discord] canal', channelId, e.message); }
  postsCache.set(channelId, { at: Date.now(), data });
  return data;
}

// El bot avisa qué canal cambió y se invalida solo esa parte
function invalidateChannel(channelId) {
  const d = config.discord;
  if (d.newsChannelIds.includes(channelId)) newsCache = { at: 0, data: [] };
  if (channelId === d.rulesChannelId) rulesCache = { at: 0, data: null };
  postsCache.delete(channelId);
}

function watchedChannels() {
  const d = config.discord;
  return [...d.newsChannelIds, d.rulesChannelId, d.infoChannelId, d.vipChannelId].filter(Boolean);
}

module.exports = {
  getNews, getRules, getInvite, clearNewsCache, discordMarkdown, parseRules, getChannelPosts, invalidateChannel, watchedChannels,
};
