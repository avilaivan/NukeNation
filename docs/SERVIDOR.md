# Cambios en el servidor de juego (GarryHost)

La web y el servidor comparten la MySQL de GarryHost. Para que todo funcione hay que hacer estos pasos **una sola vez**.

## 1. Migrar datos de SQLite a MySQL (antes de cambiar databases.cfg)

Hoy LevelRanks y clientprefs (cookies de módulos VIP) guardan en SQLite dentro del servidor, así que la web no los puede ver.

1. Apagar el servidor (o cambiar de mapa) para que los archivos estén al día.
2. Descargar por SFTP desde `cstrike/addons/sourcemod/data/sqlite/`:
   - `lr_base.sq3`
   - `clientprefs-sqlite.sq3`
3. Copiarlos en `game-config/sqlite/` (está en `.gitignore`).
4. Con el `.env` apuntando a la MySQL real: `npm run migrate:sqlite`.

Es seguro repetirlo: se queda con el dato más reciente.

## 2. Subir el nuevo databases.cfg

Archivo: `game-server/addons/sourcemod/configs/databases.cfg`.
Reemplazar `TU_USUARIO` / `TU_PASSWORD` y subirlo a `cstrike/addons/sourcemod/configs/`.

Cambios:
- `clientprefs` → MySQL (la web lee/escribe colores, estelas, paintball, CCC).
- `levels_ranks` → MySQL (ranking en la web).
- `topweapon` → conexión nueva MySQL.

## 3. Compilar y subir los plugins parcheados

Compilar con `spcomp` de SourceMod **1.12** (incluir los `.inc` que usa cada plugin) y subir los `.smx` a `addons/sourcemod/plugins/`:

- `game-server/addons/sourcemod/scripting/sistemavipmysql.sp` (v3.1-Web): cada 60 s recarga el VIP de los jugadores conectados que no son VIP o están por vencer. Así una compra hecha en la web se activa **sin reconectar ni RCON**.
- `game-server/addons/sourcemod/scripting/topweapon.sp`: usa la conexión `topweapon` (antes `default`, que es SQLite y no aceptaba la sintaxis MySQL de sus tablas).

Reiniciar el servidor.

## 4. Opciones de los módulos VIP en la web

Para que la web ofrezca exactamente los colores/efectos del servidor:

1. Descargar por SFTP `addons/sourcemod/data/vip/modules/*.ini` y `configs/custom-chatcolors/CustomChatColors.presets.cfg` (o donde esté).
2. Copiarlos en `game-config/modules/`.
3. `npm run import:modules` → genera `src/data/modules.generated.json`. Commitear ese JSON.

Las estelas (`public/img/trails`) y paintball (`public/img/paintball`) ya están convertidas de VTF a PNG. Para agregar nuevas: `python tools/vtf2png.py <entrada.vtf> <salida.png>`.

## 5. MySQL remota

Render no tiene IP fija en planes básicos: el usuario MySQL de GarryHost debe permitir conexiones remotas desde cualquier host (`%`), que hoy ya funciona. Si GarryHost pide whitelist, usar las IPs de salida que muestra Render (Settings → Outbound IPs).

## Limitaciones conocidas

- Cambios de módulos/colores hechos en la web se aplican al **reconectar** (clientprefs carga las cookies al entrar).
- El estado del servidor usa consultas A2S por UDP desde Render al puerto 27055.
- La invitación de Discord `TSVTYeHz4` vence el 2027-01-06: crear una permanente y cambiar `DISCORD_INVITE`.
- Mientras `levels_ranks` siga en SQLite, el ranking web queda congelado (`npm run check` lo avisa).

## Checklist de prueba de pagos (sandbox)

1. `MP_ACCESS_TOKEN=TEST-...` y `PAYPAL_MODE=sandbox` con credenciales sandbox.
2. Loguearse con Steam → `/vip` → comprar con cada medio usando usuarios de prueba.
3. Verificar: pedido "Aprobado" en `/admin`, fila en `vip_users` con +31 días, historial en el perfil.
4. Repetir la compra: los días se suman (62).
5. Reenviar el webhook desde el panel del proveedor: no debe sumar días de nuevo.
6. Volver a credenciales de producción.
