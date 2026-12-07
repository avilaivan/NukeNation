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
  s = s.replace(/`([^`]+)`/g, '<code>$1</code>');
  s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noopener nofollow">$1</a>');
  s = s.replace(/(^|[\s(])(https?:\/\/[^\s<]+)/g, '$1<a href="$2" target="_blank" rel="noopener nofollow">$2</a>');
  return s.replace(/\n/g, '<br>');
}

function firstLineTitle(content) {
  const line = String(content || '').split('\n').map((l) => l.replace(/[#*_~`>]/g, '').replace(/<a?:\w+:\d+>/g, '').trim()).find(Boolean);
  return line ? line.slice(0, 120) : 'Anuncio';
}

async function fetchDiscordNews() {
  const { botToken, newsChannelId } = config.discord;
  if (!botToken || !newsChannelId) return [];
  const res = await fetch(`${API}/channels/${newsChannelId}/messages?limit=15`, {
    headers: { Authorization: `Bot ${botToken}` },
    signal: AbortSignal.timeout(10000),
  });
  if (!res.ok) throw new Error(`Discord ${res.status}`);
  const msgs = await res.json();
  return msgs
    .filter((m) => m.type === 0 || m.type === 19)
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

function clearNewsCache() { newsCache = { at: 0, data: [] }; }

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

module.exports = { getNews, getInvite, clearNewsCache, discordMarkdown };
