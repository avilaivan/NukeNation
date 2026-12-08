// Catalogo de modulos VIP editables desde la web.
// Cada modulo guarda su estado en la tabla nn_vip_prefs (compartida con el plugin nn_vip_estados del servidor).
//
// mode:
//   'name'  -> la cookie guarda el NOMBRE de la seccion del .ini (ej: "Rojo")
//   'value' -> la cookie guarda el VALOR del .ini (ej: la ruta del material)
//   'rgba'  -> la cookie guarda el color resuelto "R G B A" (láser y tracers)
//
// Las opciones reales salen de addons/sourcemod/data/vip/modules/*.ini del servidor.
// Copiá esos .ini en /game-config/modules y corré:  node scripts/import-module-configs.js
// Eso genera src/data/modules.generated.json que reemplaza las opciones por defecto de abajo.
const fs = require('fs');
const path = require('path');

const COLORS = [
  ['Rojo', '255 0 0 255'], ['Verde', '0 255 0 255'], ['Azul', '0 0 255 255'], ['Celeste', '67 226 255 255'],
  ['Amarillo', '255 255 0 255'], ['Naranja', '255 128 0 255'], ['Rosa', '255 0 255 255'],
  ['Violeta', '128 0 255 255'], ['Blanco', '255 255 255 255'],
];
const colorOpts = (withAlpha = true) => COLORS.map(([name, v]) => ({ name, value: withAlpha ? v : v.split(' ').slice(0, 3).join(' ') }));

const TRAIL_TEXTURES = fs.existsSync(path.join(__dirname, '..', '..', 'public', 'img', 'trails'))
  ? fs.readdirSync(path.join(__dirname, '..', '..', 'public', 'img', 'trails'))
    .filter((f) => f.endsWith('.png')).map((f) => f.slice(0, -4)).sort()
  : [];

const MODULES = [
  {
    key: 'neon', title: 'Neón', command: '!Neon', desc: 'Luz de neón debajo de tu jugador.',
    enabledCookie: 'VIP_Neon_Enabled', valueCookie: 'VIP_Neon_Color', mode: 'name', ini: 'neon_colors.ini',
    type: 'color', options: colorOpts(),
  },
  {
    key: 'laserawp', title: 'Láser AWP', command: '!LaserAwp', desc: 'Mira láser de color al usar AWP.',
    enabledCookie: 'VIP_Laser_Enabled', valueCookie: 'VIP_Laser_Color', mode: 'rgba', ini: 'laser_colors.ini',
    type: 'color', options: colorOpts(),
  },
  {
    key: 'tracers', title: 'Disparo Láser', command: '!DisparoLaser', desc: 'Tracers de color en tus disparos.',
    enabledCookie: 'VIP_Tracer_Enabled', valueCookie: 'VIP_Tracer_Color', mode: 'rgba', ini: 'tracer_colors.ini',
    type: 'color', options: colorOpts(),
  },
  {
    key: 'smoke', title: 'Smoke Colors', command: '!SmokeColors', desc: 'Humo de granada de color.',
    enabledCookie: 'smokecolors_enabled', valueCookie: 'VIP_SmokeColors', mode: 'value', ini: 'SmokeColors.ini',
    type: 'color', options: colorOpts(false),
  },
  {
    key: 'grenadetrails', title: 'Grenade Trails', command: '!GrenadeTrails', desc: 'Estela de color al lanzar granadas.',
    enabledCookie: 'grenadetrails_enabled', valueCookie: 'grenadetrails_color', mode: 'value', ini: 'grenade_trails.ini',
    type: 'color', options: colorOpts(),
  },
  {
    key: 'playertrails', title: 'Estela de color', command: '!EstelaDeColores', desc: 'Estela de color detrás de tu jugador.',
    enabledCookie: 'playertrails_enabled', valueCookie: 'playertrails_color', mode: 'value', ini: 'player_trails.ini',
    type: 'color', options: colorOpts(),
  },
  {
    key: 'trails2', title: 'Custom Trail', command: '!EstelaPersonalizada', desc: 'Estela con textura personalizada.',
    enabledCookie: 'playertrails2_enabled', valueCookie: 'playertrails2_texture', mode: 'value', ini: 'player_trails2.ini',
    type: 'texture', imageDir: 'trails',
    options: TRAIL_TEXTURES.map((t) => ({ name: t, value: `materials/sprites/store/trails/${t}.vmt`, image: t })),
  },
  {
    key: 'paintball', title: 'Paintball', command: '!Paintball', desc: 'Tus disparos dejan manchas de pintura.',
    enabledCookie: 'VIP_Paintball_Enabled', valueCookie: 'VIP_Paintball_Decal', mode: 'name', ini: 'paintball_decals.ini',
    type: 'texture', imageDir: 'paintball',
    options: [
      { name: 'Cyan', value: 'Cyan', image: 'pb_cyan' }, { name: 'Verde', value: 'Verde', image: 'pb_green' },
      { name: 'Naranja', value: 'Naranja', image: 'pb_orange' }, { name: 'Rosa', value: 'Rosa', image: 'pb_pink' },
      { name: 'Amarillo', value: 'Amarillo', image: 'pb_yellow' },
    ],
  },
  {
    key: 'aura', title: 'Aura', command: '!AuraSpawn', desc: 'Aura de color al reaparecer.',
    enabledCookie: 'VIP_Aura_Enabled', valueCookie: 'VIP_Aura_Color', mode: 'name', ini: 'aura_colors.ini',
    type: 'color', options: colorOpts(),
  },
  {
    key: 'grenadeskins', title: 'Skins de granadas', command: '!GrenadeSkins', desc: 'Modelos exclusivos para granadas.',
    enabledCookie: 'VIP_Grenade_Enabled', valueCookie: 'VIP_Grenade_Model', mode: 'name', ini: 'grenade_skins.ini',
    type: 'list', options: [],
  },
  {
    key: 'electro', title: 'Disparo eléctrico', command: '!electroeffects', desc: 'Rayos eléctricos en cada impacto.',
    enabledCookie: 'VIP_Electro_Enabled', valueCookie: null, type: 'toggle', options: [],
  },
];

// Custom Chat Colors (vip__cc.sp): cookies privadas, colores como entero decimal de 0xRRGGBB
const CCC = {
  prefix: 'VIP_CCC_Prefix',
  chatColor: 'VIP_CCC_ChatColor',
  nameColor: 'VIP_CCC_NameColor',
  prefixColor: 'VIP_CCC_PrefixColor',
  enabled: 'VIP_CCC_Enabled',
  presets: [
    ['Celeste Nuke', '43E2FF'], ['Azul', '2FC0FF'], ['Blanco', 'FFFFFF'], ['Rojo', 'FF4040'], ['Verde', '4CFF6A'],
    ['Amarillo', 'FFE14D'], ['Naranja', 'FF9F43'], ['Rosa', 'FF6BD5'], ['Violeta', 'B06CFF'], ['Dorado', 'F2C14E'],
  ],
};

// Opciones importadas desde los .ini reales del servidor (si existen)
try {
  const gen = require('./modules.generated.json');
  for (const m of MODULES) {
    if (gen[m.key] && Array.isArray(gen[m.key].options) && gen[m.key].options.length) {
      m.options = gen[m.key].options.map((o) => ({ ...o, image: o.image || m.options.find((x) => x.name === o.name)?.image }));
      m.imported = true;
    }
  }
  if (gen.ccc?.presets?.length) CCC.presets = gen.ccc.presets;
} catch (_) { /* sin archivo generado: se usan opciones por defecto */ }

// Hex de muestra para pintar el swatch
function swatch(opt) {
  const v = String(opt.value || opt.color || '');
  const m = v.match(/^(\d{1,3})\s+(\d{1,3})\s+(\d{1,3})/);
  if (m) return `rgb(${m[1]},${m[2]},${m[3]})`;
  if (opt.color) return opt.color;
  const named = COLORS.find(([n]) => n.toLowerCase() === String(opt.name).toLowerCase());
  if (named) return `rgb(${named[1].split(' ').slice(0, 3).join(',')})`;
  return null;
}
for (const m of MODULES) for (const o of m.options) o.swatch = swatch(o);

module.exports = { MODULES, CCC, swatch };
