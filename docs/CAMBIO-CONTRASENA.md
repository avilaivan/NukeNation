# Cambio de contraseña de la base de datos (y otros datos sensibles)

Guía para rotar la contraseña de MySQL de GarryHost sin dejar nada desconectado.
**Este archivo no lleva contraseñas**: solo dice dónde va cada una. Las contraseñas nuevas
anotalas en `CREDENCIALES.md` (está en `.gitignore`, no se sube).

Orden importa: primero se cambia en GarryHost y enseguida se actualiza en todos lados.
Entre el paso 1 y el último, los plugins y la web van a fallar al conectar: hacelo con el
servidor con contraseña (`sv_password`) o en un horario tranquilo.

---

## 0. Antes de empezar

- [ ] La base tiene que estar funcionando (phpMyAdmin abre). Si está caída, primero el ticket a GarryHost.
- [ ] Generá una contraseña nueva **larga y al azar** (20+ caracteres, letras y números; evitá `"` `'` `\` `;` `#` porque rompen el `databases.cfg`).
- [ ] Anotala en `CREDENCIALES.md`, sección 1.

## 1. GarryHost: cambiar la contraseña del usuario MySQL

- [ ] Panel de GarryHost → Bases de datos → usuario de la base `_jose55` → cambiar contraseña.
- [ ] Probá entrar a phpMyAdmin con la contraseña nueva.

## 2. Servidor de juego: `addons/sourcemod/configs/databases.cfg`

Cambiar el campo `"pass"` en **cada** conexión que apunta a `45.235.98.238`:

| Conexión | Plugins que la usan |
|---|---|
| `lilac_db` | Little Anti-Cheat |
| `reports` | reports.smx |
| `sourcebans` | SourceBans++ (main, comms, checker, sleuth) |
| `topweapon` | topweapon.smx |
| `vip_core` | sistemavipmysql, SincronizacionDeReserva |
| `vip_estados` | nn_vip_estados (estados de los módulos VIP) |
| `levels_ranks` | Levels Ranks: en el servidor real apunta a MySQL (el log lo confirma) |

- [ ] Buscá en el archivo `45.235.98.238` y revisá que no quede **ninguna** conexión con la contraseña vieja.
- [ ] Si algún plugin tiene la contraseña en su propio `.cfg` (fuera de `databases.cfg`), cambiala ahí también.
- [ ] Reiniciá el servidor (o `sm plugins reload` de cada uno) y mirá la consola: no tiene que aparecer
      `Access denied` ni `Can't connect`.

## 3. Render (la web)

**Automático (recomendado):** completá `CAMBIAR-CLAVE.env` (API key de Render y la contraseña nueva)
y hacé doble clic en `CAMBIAR-CLAVE-RENDER.cmd`. Prueba la contraseña contra MySQL antes de tocar
Render, cambia `DB_PASSWORD`, despliega, comprueba la web, actualiza tu `.env` y borra la contraseña
del archivo. Si la contraseña no conecta, no toca nada.

**A mano:**

- [ ] Render → servicio `nukenation-web` → **Environment** → `DB_PASSWORD` → Edit → pegar la nueva.
- [ ] **Save, rebuild, and deploy**. Esperar que el deploy quede *Live* (2-3 minutos).
- [ ] Comprobar: https://nukenation.com.ar/ranking carga y los perfiles muestran estadísticas.

## 4. Tu PC

- [ ] `nukenation-web/.env` → `DB_PASSWORD=` la nueva (para scripts y pruebas locales).
- [ ] `nukenation-web/game-config/databases.NUEVO.cfg` y `databases.cfg` (copias locales del servidor).
- [ ] `D:\NUKENATION WEB\Nueva carpeta\database.txt` tiene datos de la base en texto plano:
      actualizalo o, mejor, **borralo** y quedate solo con `CREDENCIALES.md`.

## 5. Panel web de SourceBans (si lo tenés publicado)

- [ ] Si hay un panel de SourceBans en algún hosting, su `config.php` también tiene la contraseña de MySQL.

---

## Otros datos sensibles para rotar si sospechás de un acceso

No hace falta cambiarlos por una caída del servidor. Solo si hay señales de que alguien entró.

| Qué | Dónde se cambia | Dónde se actualiza después |
|---|---|---|
| Contraseña del panel de GarryHost | GarryHost | Solo vos |
| `rcon_password` | `cfg/server.cfg` del servidor | Herramientas que usen RCON |
| `SESSION_SECRET` | Render → Environment (texto al azar, 32+ caracteres) | Nada; todos tienen que volver a iniciar sesión |
| Token de Mercado Pago (`MP_ACCESS_TOKEN`) | Mercado Pago → Tus integraciones → Credenciales | Render → Environment |
| Token del bot (`DISCORD_BOT_TOKEN`) | Discord Developer Portal → Bot → Reset Token | Render → Environment |
| `STEAM_API_KEY` | steamcommunity.com/dev/apikey (revocar y crear) | Render → Environment |
| Cuentas de Render, GitHub, Cloudflare, NIC | Cada sitio | Activá verificación en dos pasos en todas |

## Después del cambio

- [ ] Consola del servidor sin errores de MySQL.
- [ ] https://nukenation.com.ar/ranking y un perfil cargan bien.
- [ ] Un VIP prueba un módulo (por ejemplo Neon), reconecta y el estado se mantiene.
- [ ] `git status` no muestra `.env`, `CREDENCIALES.md`, `*.cfg` de `game-config` ni `database.txt`.
