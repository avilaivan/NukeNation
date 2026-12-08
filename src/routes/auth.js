const express = require('express');
const { asyncH, flash } = require('../middleware');
const steam = require('../services/steam');
const users = require('../services/users');

const router = express.Router();

router.get('/steam', (req, res) => {
  res.redirect(steam.loginUrl());
});

router.get('/steam/return', asyncH(async (req, res, next) => {
  const steamid64 = await steam.verifyLogin(req.query);
  if (!steamid64) {
    flash(req, 'error', 'No pudimos verificar tu inicio de sesión con Steam. Probá de nuevo.');
    return res.redirect('/');
  }
  const user = await users.upsertFromSteam(steamid64);
  const returnTo = req.session.returnTo;
  // Regenerar sesion para evitar fijacion de sesion
  req.session.regenerate((err) => {
    if (err) return next(err); // un throw acá (callback) tiraba abajo todo el proceso
    req.session.user = {
      steamid64: user.steamid64,
      account_id: user.account_id,
      name: user.persona_name || 'Jugador',
      avatar: user.avatar,
    };
    req.session.flash = { type: 'success', message: `¡Bienvenido, ${req.session.user.name}!` };
    const dest = returnTo && returnTo.startsWith('/') && !returnTo.startsWith('//') ? returnTo : `/perfil/${user.steamid64}`;
    req.session.save(() => res.redirect(dest));
  });
}));

// Solo desarrollo local: DEV_LOGIN=true y NODE_ENV distinto de production
if (process.env.DEV_LOGIN === 'true' && process.env.NODE_ENV !== 'production') {
  router.get('/dev-login/:steamid64', asyncH(async (req, res) => {
    if (!steam.isSteamId64(req.params.steamid64)) return res.status(400).send('SteamID64 invalido');
    const user = await users.upsertFromSteam(req.params.steamid64);
    req.session.user = { steamid64: user.steamid64, account_id: user.account_id, name: user.persona_name || 'Dev', avatar: user.avatar };
    req.session.save(() => res.redirect('/mi-vip'));
  }));
}

router.post('/logout', (req, res) => {
  req.session.destroy(() => res.redirect('/'));
});

module.exports = router;
