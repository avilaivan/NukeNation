# Seguridad: base de datos, credenciales y deploy

La web corre en Render y lee/escribe la base MySQL de GarryHost (la misma que usan
los plugins del servidor). Este documento explica cómo mantener eso seguro.

## 1. Dónde viven las credenciales

| Dónde | Qué | ¿Se sube a GitHub? |
|---|---|---|
| `.env.example` | Lista de variables, **sin valores** | Sí |
| `.env` / `.env.local` | Valores para correr en tu PC | **No** (`.gitignore`) |
| `CREDENCIALES.md` | Planilla para completar a mano y tener todo junto | **No** (`.gitignore`) |
| Render → *Environment* | Valores de producción | No: quedan solo en Render |

Reglas:

- Nunca pegues una contraseña o token en un archivo que no esté en `.gitignore`.
- Antes de cada push, `git status` no debe mostrar `.env`, `CREDENCIALES.md`, `database.txt` ni archivos `.sq3`.
- Si una credencial se sube por error: **rotala** (cambiala en el proveedor). Borrarla del repo no alcanza, queda en el historial.
- En Render usá un *Environment Group* (por ejemplo `nukenation-secrets`) para cargar los secretos una sola vez.
- La web se niega a arrancar en producción si falta `SESSION_SECRET` (32+ caracteres), `DB_PASSWORD` o si `BASE_URL` no es `https://`.

## 2. Usuario de MySQL con permisos mínimos

Hoy la web usa el mismo usuario que los plugins. Lo recomendado es crear **un usuario solo para la web**
desde el panel de GarryHost (o con SQL si tenés acceso root) y darle solo lo que necesita.

Lo que la web hace en cada tabla:

| Tabla | Uso de la web |
|---|---|
| `lvl_base` (LevelRanks) | Solo lectura |
| `sb_admins` / admins | Solo lectura (si se usa) |
| `nn_topweapon_kills`, `nn_topweapon_aces` | Solo lectura |
| `vip_users` | Lectura y escritura (entrega/quita de VIP) |
| `sm_cookies`, `sm_cookie_cache` | Lectura y escritura (módulos de Mi VIP) |
| `web_*` (users, orders, vip_history, audit, news, sessions) | Todo: la web crea y migra estas tablas |

SQL de referencia (reemplazá `nukenation`, `web_nn` y la contraseña; ejecutalo después del primer arranque,
cuando las tablas `web_*` ya existan):

```sql
CREATE USER 'web_nn'@'%' IDENTIFIED BY 'UNA_CONTRASEÑA_LARGA_Y_NUEVA';

-- lectura de datos del juego
GRANT SELECT ON nukenation.lvl_base           TO 'web_nn'@'%';
GRANT SELECT ON nukenation.nn_topweapon_kills TO 'web_nn'@'%';
GRANT SELECT ON nukenation.nn_topweapon_aces  TO 'web_nn'@'%';

-- VIP y preferencias
GRANT SELECT, INSERT, UPDATE, DELETE ON nukenation.vip_users       TO 'web_nn'@'%';
GRANT SELECT, INSERT, UPDATE         ON nukenation.sm_cookies      TO 'web_nn'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE ON nukenation.sm_cookie_cache TO 'web_nn'@'%';

-- tablas propias de la web
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON nukenation.web_users       TO 'web_nn'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON nukenation.web_orders      TO 'web_nn'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON nukenation.web_vip_history TO 'web_nn'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON nukenation.web_audit       TO 'web_nn'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON nukenation.web_news        TO 'web_nn'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON nukenation.web_sessions    TO 'web_nn'@'%';
FLUSH PRIVILEGES;
```

Si el panel de GarryHost no permite permisos por tabla, crear igual un usuario aparte para la web
(así se puede rotar o cortar sin tocar los plugins) y no usar nunca el usuario root.

> La migración de LevelRanks (`npm run migrate:sqlite`) necesita escribir en `lvl_base`: correla
> con el usuario de los plugins, una sola vez, el día del cambio. No hace falta que la web tenga ese permiso.

## 3. Acceso remoto a MySQL

- La base tiene que aceptar conexiones desde Render. Render no tiene IP fija en los planes básicos:
  si GarryHost pide una lista blanca de IPs, usá las **Outbound IPs** que muestra Render en
  *Settings → Networking* del servicio (planes pagos) y cargalas en el panel de GarryHost.
- Si el servidor MySQL soporta TLS, activá `DB_SSL=true`.
- Contraseña de MySQL: larga (24+ caracteres) y **distinta** de la del panel, el FTP y el RCON.
- La contraseña actual pasó por archivos locales (`database.txt`): conviene rotarla antes de abrir la web al público.

## 4. Qué ya hace la aplicación

- Todas las consultas usan parámetros (`?`): no hay SQL armado concatenando texto del usuario.
  Las columnas de orden y filtros salen de listas fijas (`ORDERS`, `TIERS`).
- Sesiones en MySQL (`web_sessions`), cookie `httpOnly`, `sameSite=lax` y `secure` en producción.
- CSRF en todos los formularios; límite de pedidos en login, compra y webhooks.
- Cabeceras de seguridad con Helmet: CSP sin scripts inline, sin iframes (`frame-ancestors 'none'`).
- Pagos validados contra la API del proveedor (monto, moneda y estado) y entrega idempotente.
- Firma HMAC en webhooks de Mercado Pago y verificación de firma en PayPal.
- Los errores internos se registran en el log, nunca se muestran al visitante.

## 5. Deploy automático (GitHub → Render)

1. En Render: **New → Blueprint** y elegí el repo `NukeNation`. Render lee `render.yaml`.
2. Completá las variables marcadas como `sync: false` (Render las pide en el primer deploy).
3. Cada push a `main` redeploya solo (`autoDeploy: true`). El health check es `/health`.
4. Si querés revisar antes de publicar: trabajá en otra rama y uní a `main` cuando esté lista.
