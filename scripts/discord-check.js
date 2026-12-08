// Verifica el bot de Discord y muestra los IDs de canales para completar el .env
// Uso: npm run discord:check   (lee DISCORD_BOT_TOKEN del .env)
require('dotenv').config({ quiet: true });

const API = 'https://discord.com/api/v10';
const token = process.env.DISCORD_BOT_TOKEN;
const PERMS = 1024 + 65536; // Ver canales + Leer historial de mensajes

async function get(path) {
  const r = await fetch(API + path, { headers: { Authorization: `Bot ${token}` } });
  if (!r.ok) throw new Error(`${r.status} ${path}: ${await r.text()}`);
  return r.json();
}

(async () => {
  if (!token) { console.error('Falta DISCORD_BOT_TOKEN en el .env'); process.exit(1); }
  const me = await get('/users/@me');
  console.log(`Bot: ${me.username} (id ${me.id})`);
  console.log(`Invitación (solo lectura): https://discord.com/oauth2/authorize?client_id=${me.id}&scope=bot&permissions=${PERMS}\n`);

  const guilds = await get('/users/@me/guilds');
  if (!guilds.length) { console.log('El bot todavía no está en ningún servidor: usá el link de invitación de arriba.'); return; }
  for (const g of guilds) {
    console.log(`Servidor: ${g.name} (id ${g.id})`);
    const chans = await get(`/guilds/${g.id}/channels`);
    for (const c of chans.filter((x) => x.type === 0 || x.type === 5).sort((a, b) => a.position - b.position)) {
      console.log(`  #${c.name.padEnd(28)} ${c.id}${c.type === 5 ? '  (anuncios)' : ''}`);
    }
  }

  const check = async (label, ids) => {
    for (const id of ids) {
      try {
        const msgs = await get(`/channels/${id}/messages?limit=5`);
        const conTexto = msgs.filter((m) => m.content || m.embeds?.length).length;
        console.log(`OK  ${label} ${id}: ${msgs.length} mensajes leídos${msgs.length && !conTexto ? ' — llegan SIN texto: activá "Message Content Intent" en el portal' : ''}`);
      } catch (e) { console.log(`ERR ${label} ${id}: ${e.message.split(':')[0]} (¿el bot puede ver el canal?)`); }
    }
  };
  console.log('');
  await check('noticias', (process.env.DISCORD_NEWS_CHANNEL_ID || '').split(',').map((s) => s.trim()).filter(Boolean));
  await check('reglas  ', [process.env.DISCORD_RULES_CHANNEL_ID].filter(Boolean));
  await check('info    ', [process.env.DISCORD_INFO_CHANNEL_ID].filter(Boolean));
  await check('vip     ', [process.env.DISCORD_VIP_CHANNEL_ID].filter(Boolean));
})().catch((e) => { console.error('Error:', e.message); process.exit(1); });
