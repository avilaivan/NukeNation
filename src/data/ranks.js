// Rangos de LevelRanks (settings_ranks.ini, lr_type_statistics 0) + nombres de lr_core_ranks.phrases.txt
const RANKS = [
  { name: 'Plata I', min: 0, tier: 'silver' },
  { name: 'Plata II', min: 10, tier: 'silver' },
  { name: 'Plata III', min: 25, tier: 'silver' },
  { name: 'Plata IV', min: 50, tier: 'silver' },
  { name: 'Plata Elite', min: 75, tier: 'silver' },
  { name: 'Plata Elite Maestro', min: 100, tier: 'silver' },
  { name: 'Nova I', min: 150, tier: 'gold' },
  { name: 'Nova II', min: 200, tier: 'gold' },
  { name: 'Nova III', min: 300, tier: 'gold' },
  { name: 'Nova Maestro', min: 500, tier: 'gold' },
  { name: 'Guardián Maestro I', min: 750, tier: 'mg' },
  { name: 'Guardián Maestro II', min: 1000, tier: 'mg' },
  { name: 'Guardián Maestro Elite', min: 1500, tier: 'mg' },
  { name: 'Maestro Guardián Distinguido', min: 2000, tier: 'mg' },
  { name: 'Águila Legendaria', min: 3000, tier: 'eagle' },
  { name: 'Águila Legendaria Maestra', min: 5000, tier: 'eagle' },
  { name: 'Supremo Maestro', min: 7500, tier: 'supreme' },
  { name: 'Élite Global', min: 10000, tier: 'global' },
];

module.exports = { RANKS };
