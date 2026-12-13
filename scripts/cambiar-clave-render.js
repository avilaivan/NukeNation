// Cambia DB_PASSWORD en Render a partir del archivo CAMBIAR-CLAVE.env (no se sube a GitHub).
//
// Uso: editá CAMBIAR-CLAVE.env y hacé doble clic en CAMBIAR-CLAVE-RENDER.cmd
//      (o: npm run clave:render)
//
// Qué hace, en orden:
//   1. Prueba la contraseña nueva contra MySQL. Si no conecta, no toca Render.
//   2. Cambia DB_PASSWORD en Render por la API y lanza un deploy.
//   3. Espera a que el deploy quede Live y comprueba que /ranking cargue.
//   4. Actualiza DB_PASSWORD en el .env de esta PC.
//   5. Borra la contraseña de CAMBIAR-CLAVE.env para que no quede escrita.
const fs = require('fs');
const path = require('path');
const mysql = require('mysql2/promise');

const ROOT = path.join(__dirname, '..');
const FILE = path.join(ROOT, 'CAMBIAR-CLAVE.env');
const ENV_FILE = path.join(ROOT, '.env');
const API = 'https://api.render.com/v1';

function parseEnv(text) {
  const out = {};
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith('#')) continue;
    const i = line.indexOf('=');
    if (i < 0) continue;
    let v = line.slice(i + 1).trim();
    if ((v.startsWith('"') && v.endsWith('"')) || (v.startsWith("'") && v.endsWith("'"))) v = v.slice(1, -1);
    out[line.slice(0, i).trim()] = v;
  }
  return out;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const fail = (msg) => { console.error(`\n  ERROR: ${msg}\n`); process.exit(1); };

async function render(method, url, body) {
  const r = await fetch(`${API}${url}`, {
    method,
    headers: { Authorization: `Bearer ${cfg.RENDER_API_KEY}`, Accept: 'application/json', 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await r.text();
  if (!r.ok) {
    if (r.status === 401) fail('Render rechazó la API key (401). Revisá RENDER_API_KEY.');
    if (r.status === 404) fail(`Render no encontró el servicio (404). Revisá RENDER_SERVICE_ID.`);
    fail(`Render respondió ${r.status} en ${method} ${url}: ${text.slice(0, 200)}`);
  }
  return text ? JSON.parse(text) : {};
}

if (!fs.existsSync(FILE)) fail('No existe CAMBIAR-CLAVE.env. Copiá CAMBIAR-CLAVE.env.example con ese nombre y completalo.');
const cfg = parseEnv(fs.readFileSync(FILE, 'utf8'));
const local = fs.existsSync(ENV_FILE) ? parseEnv(fs.readFileSync(ENV_FILE, 'utf8')) : {};

(async () => {
  console.log('\nNuke Nation: cambio de contraseña de la base en Render\n');
  const pass = cfg.NUEVA_DB_PASSWORD || '';
  const serviceId = cfg.RENDER_SERVICE_ID || 'srv-dcbmtp4ipgvc73fi8ec0';
  const site = (cfg.SITIO || 'https://nukenation.com.ar').replace(/\/+$/, '');
  if (!cfg.RENDER_API_KEY) fail('Falta RENDER_API_KEY en CAMBIAR-CLAVE.env.');
  if (!pass) fail('NUEVA_DB_PASSWORD está vacía. Escribí la contraseña nueva (la que ya cambiaste en GarryHost).');
  if (pass.length < 12) fail('La contraseña nueva tiene menos de 12 caracteres. Usá una más larga.');
  if (/["'\\;#\s]/.test(pass)) fail('La contraseña tiene comillas, \\, ;, # o espacios: rompen el databases.cfg del servidor. Elegí otra.');

  // 1) Probar contra MySQL antes de tocar nada
  const host = cfg.DB_HOST || local.DB_HOST;
  const user = cfg.DB_USER || local.DB_USER;
  const database = cfg.DB_NAME || local.DB_NAME;
  if (!host || !user || !database) fail('Faltan DB_HOST, DB_USER o DB_NAME (en .env o en CAMBIAR-CLAVE.env).');
  process.stdout.write('1/5 Probando la contraseña nueva en MySQL... ');
  try {
    const c = await mysql.createConnection({ host, port: Number(cfg.DB_PORT || local.DB_PORT || 3306), user, password: pass, database, connectTimeout: 15000 });
    await c.query('SELECT 1');
    await c.end();
    console.log('OK');
  } catch (e) {
    console.log('FALLA');
    fail(`MySQL no aceptó la contraseña nueva (${e.code || e.message}). ¿Ya la cambiaste en GarryHost? Render NO se tocó.`);
  }

  // 2) Cambiar la variable en Render y desplegar
  process.stdout.write('2/5 Cambiando DB_PASSWORD en Render... ');
  await render('PUT', `/services/${serviceId}/env-vars/DB_PASSWORD`, { value: pass });
  console.log('OK');
  process.stdout.write('    Lanzando deploy... ');
  const dep = await render('POST', `/services/${serviceId}/deploys`, { clearCache: 'do_not_clear' });
  const depId = dep.id || dep.deploy?.id;
  console.log(depId ? `OK (${depId})` : 'OK');

  // 3) Esperar a que quede Live y probar la web
  process.stdout.write('3/5 Esperando que el deploy quede Live');
  let status = '';
  for (let i = 0; i < 60 && depId; i++) {
    await sleep(10000);
    const d = await render('GET', `/services/${serviceId}/deploys/${depId}`);
    status = d.status || d.deploy?.status || '';
    process.stdout.write('.');
    if (status === 'live') break;
    if (/failed|canceled|deactivated/.test(status)) { console.log(` ${status}`); fail(`El deploy terminó en "${status}". Revisá los logs en Render.`); }
  }
  console.log(status === 'live' ? ' Live' : ` (${status || 'sin estado'})`);
  process.stdout.write('    Probando la web... ');
  await sleep(5000);
  const r = await fetch(`${site}/ranking`).catch(() => null);
  console.log(r && r.ok ? `OK (${r.status})` : `ATENCIÓN: /ranking respondió ${r ? r.status : 'sin respuesta'}`);

  // 4) Actualizar el .env local
  process.stdout.write('4/5 Actualizando el .env de esta PC... ');
  if (fs.existsSync(ENV_FILE)) {
    const txt = fs.readFileSync(ENV_FILE, 'utf8');
    const next = /^DB_PASSWORD=.*$/m.test(txt) ? txt.replace(/^DB_PASSWORD=.*$/m, () => `DB_PASSWORD=${pass}`) : `${txt.replace(/\s*$/, '\n')}DB_PASSWORD=${pass}\n`;
    fs.writeFileSync(ENV_FILE, next);
    console.log('OK');
  } else console.log('no hay .env, se omite');

  // 5) Borrar la contraseña del archivo de cambio
  process.stdout.write('5/5 Borrando la contraseña de CAMBIAR-CLAVE.env... ');
  const own = fs.readFileSync(FILE, 'utf8').replace(/^NUEVA_DB_PASSWORD=.*$/m, 'NUEVA_DB_PASSWORD=');
  fs.writeFileSync(FILE, own);
  console.log('OK');

  console.log('\nListo. Falta: poner la misma contraseña en el databases.cfg del servidor de juego');
  console.log('(conexiones lilac_db, reports, sourcebans, topweapon, vip_core, vip_estados, levels_ranks).\n');
})().catch((e) => fail(e.message));
