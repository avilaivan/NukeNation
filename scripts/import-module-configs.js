// Importa las opciones REALES de los modulos VIP desde los .ini del servidor.
//
// 1) Descarga por SFTP: cstrike/addons/sourcemod/data/vip/modules/*  (todos los .ini y CustomChatColors.presets.cfg)
// 2) Copialos en:       game-config/modules/
// 3) Ejecuta:           node scripts/import-module-configs.js
// 4) Commit de src/data/modules.generated.json  -> Render redeploya solo.
const fs = require('fs');
const path = require('path');

const DIR = path.join(__dirname, '..', 'game-config', 'modules');
const OUT = path.join(__dirname, '..', 'src', 'data', 'modules.generated.json');

// --- Parser minimo de KeyValues de Valve ---
function parseKV(text) {
  const tokens = [];
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (/\s/.test(c)) { i++; continue; }
    if (c === '/' && text[i + 1] === '/') { while (i < text.length && text[i] !== '\n') i++; continue; }
    if (c === '{' || c === '}') { tokens.push(c); i++; continue; }
    if (c === '"') {
      let j = i + 1; let s = '';
      while (j < text.length && text[j] !== '"') { if (text[j] === '\\' && text[j + 1]) { s += text[j + 1]; j += 2; } else s += text[j++]; }
      tokens.push({ s }); i = j + 1; continue;
    }
    let j = i; let s = '';
    while (j < text.length && !/[\s{}"]/.test(text[j])) s += text[j++];
    tokens.push({ s }); i = j;
  }
  let p = 0;
  function block() {
    const obj = [];
    while (p < tokens.length && tokens[p] !== '}') {
      const key = tokens[p++].s;
      if (tokens[p] === '{') { p++; obj.push([key, block()]); p++; } else obj.push([key, tokens[p++]?.s ?? '']);
    }
    return obj;
  }
  const root = block();
  // root = [["NombreRaiz", [...]]]
  return root.length === 1 && Array.isArray(root[0][1]) ? root[0][1] : root;
}
const get = (kv, key) => (kv.find(([k]) => k.toLowerCase() === key.toLowerCase()) || [])[1];
const read = (file) => {
  const f = fs.readdirSync(DIR).find((n) => n.toLowerCase() === file.toLowerCase());
  return f ? parseKV(fs.readFileSync(path.join(DIR, f), 'utf8').replace(/^﻿/, '')) : null;
};
const rgb = (s) => { const m = String(s).match(/(\d+)\s+(\d+)\s+(\d+)/); return m ? `rgb(${m[1]},${m[2]},${m[3]})` : null; };
const base = (p) => path.basename(String(p)).replace(/\.(vmt|vtf|mdl)$/i, '');

const out = {};
const sections = (kv, name) => (get(kv, name) || []).filter(([, v]) => Array.isArray(v));
const pairs = (kv) => (kv || []).filter(([, v]) => typeof v === 'string');

if (!fs.existsSync(DIR)) {
  console.error(`No existe ${DIR}. Copiá ahí los .ini de data/vip/modules del servidor.`);
  process.exit(1);
}

let kv;
if ((kv = read('neon_colors.ini'))) out.neon = { options: pairs(get(kv, 'Colors')).map(([n, v]) => ({ name: n, value: n, color: rgb(v) })) };
for (const [key, file] of [['laserawp', 'laser_colors.ini'], ['tracers', 'tracer_colors.ini']]) {
  // Estos plugins guardan en la cookie el color "R G B A" ya resuelto (no el nombre):
  // aleatorio = "0 0 -1 255", color de equipo = "0 0 -2 150" (solo tracers), alfa <= 0 pasa a 255
  if ((kv = read(file))) {
    out[key] = { options: sections(kv, 'Colors').map(([n, v]) => {
      const c = String(get(v, 'color') || '').trim();
      if (/^randomcolor$/i.test(c)) return key === 'tracers' ? { name: n, value: '0 0 -1 255', color: null } : null;
      if (/^teamcolor$/i.test(c)) return key === 'tracers' ? { name: n, value: '0 0 -2 150', color: null } : null;
      const [r, g, b, a] = c.split(/\s+/).map((x) => parseInt(x, 10) || 0);
      if (!r && !g && !b) return null; // el plugin rechaza el negro
      return { name: n, value: `${r} ${g} ${b} ${a > 0 ? a : 255}`, color: `rgb(${r},${g},${b})` };
    }).filter(Boolean) };
  }
}
if ((kv = read('aura_colors.ini'))) {
  out.aura = { options: sections(kv, 'Colors').map(([n, v]) => ({ name: n, value: n, color: get(v, 'r') ? `rgb(${get(v, 'r')},${get(v, 'g')},${get(v, 'b')})` : null })) };
}
if ((kv = read('SmokeColors.ini'))) out.smoke = { options: pairs(kv).map(([n, v]) => ({ name: n, value: v })) };
for (const [key, file] of [['grenadetrails', 'grenade_trails.ini'], ['playertrails', 'player_trails.ini']]) {
  if ((kv = read(file))) out[key] = { options: pairs(get(kv, 'Colors')).map(([n, v]) => ({ name: n, value: v })) };
}
if ((kv = read('player_trails2.ini'))) out.trails2 = { options: pairs(get(kv, 'Textures')).map(([n, v]) => ({ name: n, value: v, image: base(v) })) };
if ((kv = read('paintball_decals.ini'))) out.paintball = { options: sections(kv, 'Decals').map(([n, v]) => ({ name: n, value: n, image: base(get(v, 'material')) })) };
if ((kv = read('grenade_skins.ini'))) out.grenadeskins = { options: sections(kv, 'Models').map(([n]) => ({ name: n, value: n })) };
if ((kv = read('CustomChatColors.presets.cfg'))) {
  const flat = [];
  const walk = (node) => node.forEach(([k, v]) => (Array.isArray(v) ? walk(v) : flat.push([k, String(v).replace('#', '').toUpperCase()])));
  walk(kv);
  out.ccc = { presets: flat.filter(([, h]) => /^[0-9A-F]{6}$/.test(h)) };
}

fs.writeFileSync(OUT, JSON.stringify(out, null, 2));
for (const [k, v] of Object.entries(out)) console.log(`${k.padEnd(14)} ${(v.options || v.presets).length} opciones`);
console.log(`\nGenerado ${path.relative(process.cwd(), OUT)}`);
