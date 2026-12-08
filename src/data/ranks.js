// Rangos de LevelRanks (nombres oficiales de CS:GO, como en las insignias), umbrales de settings_ranks.ini.
// El servidor usa lr_type_statistics 1 (arranca en 1000 puntos): lo confirma la base real
// (rango 9 = 1000, rango 14 = 1800...). Si algún día cambian el tipo, ajustar LR_TYPE en el .env.
// Rango 0 en la base = el jugador todavía no recibió rango (queda en 1000 puntos iniciales).
const LR_TYPE = Number(process.env.LR_TYPE ?? 1);

// [nombre, grupo, value_0, value_1, value_2]
const TABLE = [
  ['Silver I', 'silver', 0, 0, 0],
  ['Silver II', 'silver', 10, 700, 850],
  ['Silver III', 'silver', 25, 800, 900],
  ['Silver IV', 'silver', 50, 850, 935],
  ['Silver Elite', 'silver', 75, 900, 950],
  ['Silver Elite Master', 'silver', 100, 925, 965],
  ['Gold Nova I', 'gold', 150, 950, 980],
  ['Gold Nova II', 'gold', 200, 975, 990],
  ['Gold Nova III', 'gold', 300, 1000, 1000],
  ['Gold Nova Master', 'gold', 500, 1100, 1050],
  ['Master Guardian I', 'mg', 750, 1250, 1100],
  ['Master Guardian II', 'mg', 1000, 1400, 1150],
  ['Master Guardian Elite', 'mg', 1500, 1600, 1200],
  ['Distinguished Master Guardian', 'mg', 2000, 1800, 1250],
  ['Legendary Eagle', 'eagle', 3000, 2100, 1300],
  ['Legendary Eagle Master', 'eagle', 5000, 2400, 1350],
  ['Supreme Master First Class', 'supreme', 7500, 3000, 1400],
  ['The Global Elite', 'global', 10000, 4000, 1500],
];

const RANKS = TABLE.map(([name, tier, v0, v1, v2]) => ({ name, tier, min: [v0, v1, v2][LR_TYPE] ?? v1 }));
const UNRANKED = { name: 'Sin rango', tier: 'none', min: 0 };

// Franjas de color tipo "Premier" para los puntos: arrancan en el primer rango de cada grupo.
// La franja dorada (p7) es Élite Global.
const PREMIER_STEPS = [
  [RANKS[17].min, 'p7'], [RANKS[16].min, 'p6'], [RANKS[14].min, 'p5'], [RANKS[10].min, 'p4'],
  [RANKS[8].min, 'p3'], [RANKS[6].min, 'p2'], [-Infinity, 'p1'],
];

module.exports = { RANKS, UNRANKED, LR_TYPE, PREMIER_STEPS };
