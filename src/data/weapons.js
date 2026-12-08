// Armas de CS:Source tal como las guarda topweapon.sp (nombre del evento sin "weapon_")
const CATS = [
  ['rifle', 'Rifles'],
  ['sniper', 'Francotiradores'],
  ['smg', 'Subfusiles'],
  ['pistol', 'Pistolas'],
  ['shotgun', 'Escopetas'],
  ['other', 'Otras'],
];

const WEAPONS = {
  ak47: ['AK-47', 'rifle'], m4a1: ['M4A1', 'rifle'], galil: ['Galil', 'rifle'], famas: ['FAMAS', 'rifle'],
  sg552: ['SG 552', 'rifle'], aug: ['AUG', 'rifle'],
  awp: ['AWP', 'sniper'], scout: ['Scout', 'sniper'], g3sg1: ['G3SG1', 'sniper'], sg550: ['SG 550', 'sniper'],
  mp5navy: ['MP5', 'smg'], tmp: ['TMP', 'smg'], p90: ['P90', 'smg'], mac10: ['MAC-10', 'smg'], ump45: ['UMP-45', 'smg'],
  glock: ['Glock', 'pistol'], usp: ['USP', 'pistol'], p228: ['P228', 'pistol'], deagle: ['Desert Eagle', 'pistol'],
  elite: ['Dual Berettas', 'pistol'], fiveseven: ['Five-SeveN', 'pistol'],
  m3: ['M3', 'shotgun'], xm1014: ['XM1014', 'shotgun'],
  m249: ['M249', 'other'], knife: ['Cuchillo', 'other'], hegrenade: ['Granada HE', 'other'],
  flashbang: ['Flash', 'other'], smokegrenade: ['Humo', 'other'],
};

function weaponInfo(key) {
  const k = String(key || '').toLowerCase();
  const [name, cat] = WEAPONS[k] || [k.toUpperCase(), 'other'];
  return { key: k, name, cat, catName: (CATS.find(([c]) => c === cat) || CATS[CATS.length - 1])[1] };
}

module.exports = { CATS, WEAPONS, weaponInfo };
