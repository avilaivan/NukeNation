/**
 * Nuke Nation - Estados VIP en MySQL
 *
 * Guarda en MySQL SOLO el estado de los módulos VIP (activado / color / textura / prefijo...),
 * para que la web y el juego compartan las mismas preferencias.
 *
 *  - Los efectos NUNCA esperan a la base: cada módulo funciona con lo que tiene en memoria
 *    (y con la cookie local de clientprefs como respaldo). Si MySQL tarda, lo único que tarda
 *    es que cambie el color, no que salga el láser.
 *  - Todas las consultas son en segundo plano (threaded): el servidor no se congela nunca.
 *  - Una sola conexión para todos los módulos (entrada "vip_estados" de databases.cfg).
 *  - Cada 15 s se leen los cambios hechos desde la web y se aplican en vivo.
 *  - Importación automática: si un jugador no tiene estado en MySQL, se copia el que tenía
 *    en la cookie local (clientprefs) la primera vez que entra.
 *
 * Tabla: nn_vip_prefs (steamid, name, value, updated)  ->  name = nombre de la cookie del módulo
 */
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <clientprefs>

#define DB_CONFIG   "vip_estados"
#define VAL_LEN     128
#define NAME_LEN    40
#define POLL_SECS   15.0

public Plugin myinfo = {
    name = "NN VIP Estados (MySQL)",
    author = "Nuke Nation",
    description = "Estados de los módulos VIP en MySQL, sin bloquear el juego",
    version = "1.0.0",
    url = "https://nukenation-web.onrender.com"
};

Database g_hDb = null;
bool g_bConnecting = false;
int g_iLastPoll = 0;            // marca de tiempo (reloj de MySQL) de la última lectura de cambios

ArrayList g_hNames;             // nombres registrados por los módulos
StringMap g_hVals[MAXPLAYERS + 1];     // nombre -> valor conocido en MySQL (o puesto en el juego)
StringMap g_hPending[MAXPLAYERS + 1];  // nombre -> escrituras en curso (no pisar con datos viejos)
StringMap g_hDirty[MAXPLAYERS + 1];    // nombre -> cambiado en el juego antes de terminar de cargar
char g_sSteam[MAXPLAYERS + 1][32];
bool g_bLoaded[MAXPLAYERS + 1];
bool g_bImported[MAXPLAYERS + 1];
int g_iSerial[MAXPLAYERS + 1];         // invalida respuestas viejas si el slot cambió de jugador

GlobalForward g_hFwdLoaded;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max) {
    CreateNative("NNP_Register", Native_Register);
    CreateNative("NNP_GetValue", Native_GetValue);
    CreateNative("NNP_SetValue", Native_SetValue);
    CreateNative("NNP_IsLoaded", Native_IsLoaded);
    RegPluginLibrary("nn_vip_estados");
    return APLRes_Success;
}

public void OnPluginStart() {
    g_hNames = new ArrayList(ByteCountToCells(NAME_LEN));
    g_hFwdLoaded = new GlobalForward("NNP_OnClientStateLoaded", ET_Ignore, Param_Cell);
    for (int i = 0; i <= MaxClients; i++) {
        g_hVals[i] = new StringMap();
        g_hPending[i] = new StringMap();
        g_hDirty[i] = new StringMap();
    }
    Connect();
    CreateTimer(POLL_SECS, Timer_Poll, _, TIMER_REPEAT);
    // Si MySQL se cae, se reintenta solo
    CreateTimer(60.0, Timer_Reconnect, _, TIMER_REPEAT);
}

void Connect() {
    if (g_hDb != null || g_bConnecting) return;
    if (!SQL_CheckConfig(DB_CONFIG)) {
        LogError("[NN Estados] Falta la entrada \"%s\" en databases.cfg. Los módulos siguen con clientprefs local.", DB_CONFIG);
        return;
    }
    g_bConnecting = true;
    Database.Connect(OnConnect, DB_CONFIG);
}

public Action Timer_Reconnect(Handle timer) {
    Connect();
    return Plugin_Continue;
}

public void OnConnect(Database db, const char[] error, any data) {
    g_bConnecting = false;
    if (db == null) {
        LogError("[NN Estados] No se pudo conectar a MySQL: %s", error);
        return;
    }
    g_hDb = db;
    g_hDb.SetCharset("utf8mb4");
    g_hDb.Query(OnGeneric, "CREATE TABLE IF NOT EXISTS `nn_vip_prefs` (`steamid` VARCHAR(32) NOT NULL, `name` VARCHAR(40) NOT NULL, `value` VARCHAR(128) NOT NULL DEFAULT '', `updated` INT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (`steamid`, `name`), KEY `idx_updated` (`updated`)) DEFAULT CHARSET=utf8mb4", _, DBPrio_High);
    g_hDb.Query(OnServerTime, "SELECT UNIX_TIMESTAMP()", _, DBPrio_High);

    // Carga tardía / reconexión: jugadores que ya están adentro
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i) && IsClientAuthorized(i) && !g_bLoaded[i]) {
            LoadClient(i);
        }
    }
}

public void OnServerTime(Database db, DBResultSet rs, const char[] error, any data) {
    if (rs != null && rs.FetchRow()) g_iLastPoll = rs.FetchInt(0) - 5;
}

public void OnGeneric(Database db, DBResultSet rs, const char[] error, any data) {
    if (rs == null) {
        LogError("[NN Estados] Error de consulta: %s", error);
        CheckLost(error);
    }
}

// Si la conexión se perdió, se descarta para que el temporizador reconecte
void CheckLost(const char[] error) {
    if (StrContains(error, "gone away", false) != -1 || StrContains(error, "Lost connection", false) != -1) {
        delete g_hDb;
    }
}

// ---------------------------------------------------------------- jugadores

public void OnClientConnected(int client) {
    ResetClient(client);
}

public void OnClientDisconnect(int client) {
    ResetClient(client);
}

void ResetClient(int client) {
    g_hVals[client].Clear();
    g_hPending[client].Clear();
    g_hDirty[client].Clear();
    g_sSteam[client][0] = '\0';
    g_bLoaded[client] = false;
    g_bImported[client] = false;
    g_iSerial[client]++;
}

public void OnClientPostAdminCheck(int client) {
    if (IsFakeClient(client)) return;
    LoadClient(client);
}

void LoadClient(int client) {
    if (!GetClientAuthId(client, AuthId_Steam2, g_sSteam[client], sizeof(g_sSteam[]))) {
        g_sSteam[client][0] = '\0';
        return;
    }
    if (g_hDb == null) return;
    char esc[80], query[256];
    g_hDb.Escape(g_sSteam[client], esc, sizeof(esc));
    FormatEx(query, sizeof(query), "SELECT `name`, `value` FROM `nn_vip_prefs` WHERE `steamid` = '%s'", esc);
    DataPack dp = new DataPack();
    dp.WriteCell(GetClientUserId(client));
    dp.WriteCell(g_iSerial[client]);
    g_hDb.Query(OnLoad, query, dp, DBPrio_High);
}

int ClientFromPack(DataPack dp) {
    dp.Reset();
    int client = GetClientOfUserId(dp.ReadCell());
    int serial = dp.ReadCell();
    delete dp;
    if (client <= 0 || g_iSerial[client] != serial) return 0;
    return client;
}

public void OnLoad(Database db, DBResultSet rs, const char[] error, any data) {
    int client = ClientFromPack(view_as<DataPack>(data));
    if (rs == null) {
        LogError("[NN Estados] No se pudo cargar un jugador: %s", error);
        CheckLost(error);
        return;
    }
    if (!client) return;

    char name[NAME_LEN], value[VAL_LEN];
    int dummy;
    while (rs.FetchRow()) {
        rs.FetchString(0, name, sizeof(name));
        rs.FetchString(1, value, sizeof(value));
        // Lo que el jugador cambió en el juego mientras cargaba tiene prioridad
        if (g_hDirty[client].GetValue(name, dummy)) continue;
        g_hVals[client].SetString(name, value);
    }

    // Cambios hechos en el juego antes de que llegara la carga: se guardan ahora
    StringMapSnapshot snap = g_hDirty[client].Snapshot();
    for (int i = 0; i < snap.Length; i++) {
        snap.GetKey(i, name, sizeof(name));
        if (g_hVals[client].GetString(name, value, sizeof(value))) Save(client, name, value);
    }
    delete snap;
    g_hDirty[client].Clear();

    g_bLoaded[client] = true;
    if (AreClientCookiesCached(client)) ImportFromCookies(client);
    FireLoaded(client);
}

public void OnClientCookiesCached(int client) {
    if (g_bLoaded[client] && !IsFakeClient(client)) {
        if (ImportFromCookies(client)) FireLoaded(client);
    }
}

// Primera vez en MySQL: copia lo que el jugador tenía guardado en el servidor (clientprefs local)
bool ImportFromCookies(int client) {
    if (g_bImported[client] || g_hDb == null || g_sSteam[client][0] == '\0') return false;
    g_bImported[client] = true;
    bool any = false;
    char name[NAME_LEN], value[VAL_LEN];
    for (int i = 0; i < g_hNames.Length; i++) {
        g_hNames.GetString(i, name, sizeof(name));
        if (g_hVals[client].GetString(name, value, sizeof(value))) continue;
        Handle c = FindClientCookie(name);
        if (c == null) continue;
        GetClientCookie(client, c, value, sizeof(value));
        delete c;
        if (value[0] == '\0') continue;
        g_hVals[client].SetString(name, value);
        Save(client, name, value);
        any = true;
    }
    return any;
}

void FireLoaded(int client) {
    Call_StartForward(g_hFwdLoaded);
    Call_PushCell(client);
    Call_Finish();
}

// ---------------------------------------------------------------- escritura

void Save(int client, const char[] name, const char[] value) {
    if (g_hDb == null || g_sSteam[client][0] == '\0') return;
    char eSteam[80], eName[96], eVal[VAL_LEN * 2 + 1], query[640];
    g_hDb.Escape(g_sSteam[client], eSteam, sizeof(eSteam));
    g_hDb.Escape(name, eName, sizeof(eName));
    g_hDb.Escape(value, eVal, sizeof(eVal));
    FormatEx(query, sizeof(query), "INSERT INTO `nn_vip_prefs` (`steamid`, `name`, `value`, `updated`) VALUES ('%s', '%s', '%s', UNIX_TIMESTAMP()) ON DUPLICATE KEY UPDATE `value` = VALUES(`value`), `updated` = VALUES(`updated`)", eSteam, eName, eVal);

    int n = 0;
    g_hPending[client].GetValue(name, n);
    g_hPending[client].SetValue(name, n + 1);

    DataPack dp = new DataPack();
    dp.WriteCell(GetClientUserId(client));
    dp.WriteCell(g_iSerial[client]);
    dp.WriteString(name);
    g_hDb.Query(OnSaved, query, dp, DBPrio_Normal);
}

public void OnSaved(Database db, DBResultSet rs, const char[] error, any data) {
    DataPack dp = view_as<DataPack>(data);
    char name[NAME_LEN];
    dp.Reset();
    dp.ReadCell(); dp.ReadCell();
    dp.ReadString(name, sizeof(name));
    dp.Reset();
    int client = ClientFromPack(dp);
    if (rs == null) {
        LogError("[NN Estados] No se pudo guardar %s: %s", name, error);
        CheckLost(error);
    }
    if (!client) return;
    int n = 0;
    if (g_hPending[client].GetValue(name, n) && n > 1) g_hPending[client].SetValue(name, n - 1);
    else g_hPending[client].Remove(name);
}

// ---------------------------------------------------------------- cambios desde la web

public Action Timer_Poll(Handle timer) {
    if (g_hDb == null || g_iLastPoll <= 0) return Plugin_Continue;
    bool anyone = false;
    for (int i = 1; i <= MaxClients; i++) {
        if (g_bLoaded[i]) { anyone = true; break; }
    }
    if (!anyone) return Plugin_Continue;
    char query[256];
    FormatEx(query, sizeof(query), "SELECT `steamid`, `name`, `value`, `updated` FROM `nn_vip_prefs` WHERE `updated` >= %d", g_iLastPoll);
    g_hDb.Query(OnPoll, query, _, DBPrio_Low);
    return Plugin_Continue;
}

public void OnPoll(Database db, DBResultSet rs, const char[] error, any data) {
    if (rs == null) {
        CheckLost(error);
        return;
    }
    bool changed[MAXPLAYERS + 1];
    char steam[32], name[NAME_LEN], value[VAL_LEN], old[VAL_LEN];
    int n;
    while (rs.FetchRow()) {
        rs.FetchString(0, steam, sizeof(steam));
        rs.FetchString(1, name, sizeof(name));
        rs.FetchString(2, value, sizeof(value));
        int upd = rs.FetchInt(3);
        if (upd > g_iLastPoll) g_iLastPoll = upd;

        int client = FindClientBySteam(steam);
        if (!client || !g_bLoaded[client]) continue;
        if (g_hPending[client].GetValue(name, n) && n > 0) continue; // hay un cambio del juego en camino
        if (g_hVals[client].GetString(name, old, sizeof(old)) && StrEqual(old, value)) continue;
        g_hVals[client].SetString(name, value);
        changed[client] = true;
    }
    for (int i = 1; i <= MaxClients; i++) {
        if (changed[i] && IsClientInGame(i)) FireLoaded(i);
    }
}

int FindClientBySteam(const char[] steam) {
    for (int i = 1; i <= MaxClients; i++) {
        if (g_sSteam[i][0] != '\0' && StrEqual(g_sSteam[i], steam)) return i;
    }
    return 0;
}

// ---------------------------------------------------------------- natives

// int NNP_Register(const char[] name)
public int Native_Register(Handle plugin, int numParams) {
    char name[NAME_LEN];
    GetNativeString(1, name, sizeof(name));
    int idx = g_hNames.FindString(name);
    if (idx == -1) idx = g_hNames.PushString(name);
    return idx;
}

// bool NNP_GetValue(int client, const char[] name, char[] buffer, int maxlen)
public int Native_GetValue(Handle plugin, int numParams) {
    int client = GetNativeCell(1);
    if (client <= 0 || client > MaxClients) return 0;
    char name[NAME_LEN], value[VAL_LEN];
    GetNativeString(2, name, sizeof(name));
    if (!g_hVals[client].GetString(name, value, sizeof(value))) return 0;
    SetNativeString(3, value, GetNativeCell(4));
    return 1;
}

// void NNP_SetValue(int client, const char[] name, const char[] value)
public int Native_SetValue(Handle plugin, int numParams) {
    int client = GetNativeCell(1);
    if (client <= 0 || client > MaxClients || IsFakeClient(client)) return 0;
    char name[NAME_LEN], value[VAL_LEN];
    GetNativeString(2, name, sizeof(name));
    GetNativeString(3, value, sizeof(value));
    g_hVals[client].SetString(name, value);
    if (!g_bLoaded[client]) g_hDirty[client].SetValue(name, 1);
    if (g_sSteam[client][0] == '\0') GetClientAuthId(client, AuthId_Steam2, g_sSteam[client], sizeof(g_sSteam[]));
    Save(client, name, value);
    return 0;
}

// bool NNP_IsLoaded(int client)
public int Native_IsLoaded(Handle plugin, int numParams) {
    int client = GetNativeCell(1);
    return (client > 0 && client <= MaxClients && g_bLoaded[client]) ? 1 : 0;
}
