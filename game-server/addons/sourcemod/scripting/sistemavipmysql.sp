#include <sourcemod>
#include <sdktools>
#include <adminmenu>

#pragma semicolon 1
#pragma newdecls required

#define PLUGIN_VERSION "3.1-Web"
#define VIP_GROUP "VIP"

// Definir grupos internos
char g_VIPInternalGroups[][32] = {
    "Elite",
    "Mítico"
};

// Variables globales
ArrayList g_VIPPluginsByGroup[2];
TopMenu g_hAdminMenu;
Database g_hMySQL = null;       // Base de datos remota MySQL (Gestión / Web / Altas)
Database g_hLocalDB = null;     // Base de datos local SQLite (Espejo / Respaldo sin delay)

GlobalForward g_VIPCheckForward;
GlobalForward g_VIPLoadedForward;

// Caché en RAM por jugador (0 ms de delay para natives y módulos)
bool g_bClientVIPLoaded[MAXPLAYERS + 1];
bool g_bClientIsVIP[MAXPLAYERS + 1];
char g_sClientVIPGroup[MAXPLAYERS + 1][32];
int g_iClientVIPExpires[MAXPLAYERS + 1];

native void VIP_CCC_DisplayMenu(int client);

public Plugin myinfo = {
    name = "VIP System for CS:S (MySQL + Local Cache)",
    author = "Lucio",
    description = "Sistema de VIP con gestión MySQL, respaldo SQLite local y caché RAM",
    version = PLUGIN_VERSION,
    url = "https://nukenation.com"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max) {
    CreateNative("VIP_IsClientVIP", Native_IsClientVIP);
    CreateNative("VIP_GetClientGroup", Native_GetClientGroup);
    CreateNative("VIP_GetClientExpires", Native_GetClientExpires);

    RegPluginLibrary("vip_system");
    return APLRes_Success;
}

public void OnPluginStart() {
    RegConsoleCmd("sm_vip", Command_VIP, "Muestra el menú VIP para jugadores con permisos VIP");
    
    AddCommandListener(Command_AddVIP_Listener, "addvip");

    RegAdminCmd("sm_addvip", Command_AddVIP, ADMFLAG_ROOT, "Añade un jugador como VIP desde consola: sm_addvip <steamid> <seconds> <group>");
    RegAdminCmd("sm_extendvip", Command_ExtendVIP, ADMFLAG_ROOT, "Extiende el VIP de un jugador: sm_extendvip <steamid> <seconds>");
    RegAdminCmd("sm_vipdebug", Command_VIPDebug, ADMFLAG_ROOT, "Muestra información de depuración del sistema VIP");
    
    for (int i = 0; i < sizeof(g_VIPInternalGroups); i++) {
        g_VIPPluginsByGroup[i] = new ArrayList(64);
    }

    if (LibraryExists("adminmenu")) {
        g_hAdminMenu = GetAdminTopMenu();
        if (g_hAdminMenu != null) {
            OnAdminMenuReady(g_hAdminMenu);
        }
    }

    DB_ConnectAll();
    CreateTimer(3600.0, Timer_CleanExpiredVIPs, _, TIMER_REPEAT);
    // [WEB] Detecta compras/altas hechas desde la web sin que el jugador tenga que reconectar
    CreateTimer(60.0, Timer_RefreshFromWeb, _, TIMER_REPEAT);
    LoadVIPPluginsFromConfig();

    g_VIPCheckForward = CreateGlobalForward("VIP_OnClientCheck", ET_Single, Param_Cell, Param_String, Param_Cell);
    g_VIPLoadedForward = CreateGlobalForward("VIP_OnClientLoaded", ET_Ignore, Param_Cell, Param_Cell, Param_String);

    // Si el plugin se recarga en caliente con jugadores adentro
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i) && IsClientAuthorized(i)) {
            OnClientPostAdminCheck(i);
        }
    }
}

public void OnClientConnected(int client) {
    ResetClientVIPCache(client);
}

public void OnClientDisconnect(int client) {
    ResetClientVIPCache(client);
}

void ResetClientVIPCache(int client) {
    g_bClientVIPLoaded[client] = false;
    g_bClientIsVIP[client] = false;
    g_sClientVIPGroup[client][0] = '\0';
    g_iClientVIPExpires[client] = -1;
}

// ============================================================================
// CONEXIÓN HÍBRIDA: SQLite Local (Espejo) + MySQL Remoto (Principal)
// ============================================================================

void DB_ConnectAll() {
    // 1. Conectar SQLite Local (Espejo instantáneo)
    char error[256];
    g_hLocalDB = SQLite_UseDatabase("vip_local", error, sizeof(error));
    if (g_hLocalDB == null) {
        LogError("[VIP] No se pudo inicializar SQLite local (vip_local): %s", error);
    } else {
        CreateTables(g_hLocalDB, true);
    }

    // 2. Conectar MySQL Remoto de forma asíncrona (sin congelar el server)
    if (SQL_CheckConfig("vip_core")) {
        Database.Connect(SQL_OnMySQLConnected, "vip_core");
    } else {
        SetFailState("[VIP] No se encontró la configuración 'vip_core' en databases.cfg");
    }
}

public void SQL_OnMySQLConnected(Database db, const char[] error, any data) {
    if (db == null) {
        LogError("[VIP] Error conectando a MySQL (vip_core): %s. Usando respaldo local SQLite y reintentando en 15s...", error);
        CreateTimer(15.0, Timer_RetryMySQL);
        return;
    }

    g_hMySQL = db;
    g_hMySQL.SetCharset("utf8mb4");
    LogMessage("[VIP] Conectado exitosamente a MySQL (vip_core).");
    CreateTables(g_hMySQL, false);

    // Sincronizar jugadores que hayan entrado antes de que terminara de conectar MySQL
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i) && IsClientAuthorized(i)) {
            LoadClientVIPData(i);
        }
    }
}

public Action Timer_RetryMySQL(Handle timer) {
    if (g_hMySQL == null) {
        Database.Connect(SQL_OnMySQLConnected, "vip_core");
    }
    return Plugin_Stop;
}

void CreateTables(Database db, bool isLocal) {
    char query[512];
    if (isLocal) {
        Format(query, sizeof(query), "CREATE TABLE IF NOT EXISTS vip_users (\
            account_id INTEGER PRIMARY KEY NOT NULL, \
            name VARCHAR(64) NOT NULL default 'unknown', \
            lastvisit INTEGER NOT NULL default 0, \
            vip_group VARCHAR(64) NOT NULL, \
            expires INTEGER NOT NULL default 0)");
    } else {
        Format(query, sizeof(query), "CREATE TABLE IF NOT EXISTS vip_users (\
            account_id INT PRIMARY KEY NOT NULL, \
            name VARCHAR(64) NOT NULL DEFAULT 'unknown', \
            lastvisit INT UNSIGNED NOT NULL DEFAULT 0, \
            vip_group VARCHAR(64) NOT NULL, \
            expires INT UNSIGNED NOT NULL DEFAULT 0) ");
    }
    db.Query(SQL_Callback_TableCreate, query, isLocal);
}

public void SQL_Callback_TableCreate(Database db, DBResultSet results, const char[] error, any isLocal) {
    if (error[0]) {
        LogError("[VIP] Error al crear tabla en %s: %s", isLocal ? "SQLite Local" : "MySQL", error);
    }
}

// Helper: Ejecuta escrituras en MySQL (principal) y replica en SQLite local
void DB_ExecuteSyncWrite(const char[] query, DataPack pack = null, SQLQueryCallback callback = INVALID_FUNCTION) {
    // Replicar en SQLite local en segundo plano
    if (g_hLocalDB != null) {
        g_hLocalDB.Query(SQL_Callback_ErrorCheck, query);
    }

    // Ejecutar en MySQL remoto (fuente de verdad)
    if (g_hMySQL != null) {
        if (callback != INVALID_FUNCTION) {
            g_hMySQL.Query(callback, query, pack);
        } else {
            g_hMySQL.Query(SQL_Callback_ErrorCheck, query);
        }
    } else {
        // Si MySQL está caído temporalmente, responder usando local si había callback
        if (g_hLocalDB != null && callback != INVALID_FUNCTION) {
            g_hLocalDB.Query(callback, query, pack);
        } else if (pack != null) {
            delete pack;
        }
    }
}

// ============================================================================
// VALIDACIÓN AL ENTRAR (MySQL -> Caché RAM + Espejo Local)
// ============================================================================

public void OnClientPostAdminCheck(int client) {
    if (!IsFakeClient(client)) {
        LoadClientVIPData(client);
    }
}

void LoadClientVIPData(int client) {
    int account_id = GetSteamAccountID(client);
    if (account_id <= 0) {
        return;
    }

    char query[256];
    Format(query, sizeof(query), "SELECT expires, vip_group FROM vip_users WHERE account_id = %d", account_id);

    DataPack pack = new DataPack();
    pack.WriteCell(GetClientUserId(client));
    pack.WriteCell(account_id);

    if (g_hMySQL != null) {
        g_hMySQL.Query(SQL_OnLoadClientVIP_MySQL, query, pack);
    } else if (g_hLocalDB != null) {
        g_hLocalDB.Query(SQL_OnLoadClientVIP_Local, query, pack);
    } else {
        delete pack;
    }
}

public void SQL_OnLoadClientVIP_MySQL(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int userid = pack.ReadCell();
    int account_id = pack.ReadCell();
    delete pack;

    int client = GetClientOfUserId(userid);
    if (!client || !IsClientInGame(client)) {
        return;
    }

    // Si falló la consulta remota, hacer fallback inmediato a SQLite local
    if (error[0] || results == null) {
        LogError("[VIP] Error leyendo MySQL para %N (%s). Usando caché local SQLite...", client, error);
        if (g_hLocalDB != null) {
            char query[256];
            Format(query, sizeof(query), "SELECT expires, vip_group FROM vip_users WHERE account_id = %d", account_id);
            DataPack fallbackPack = new DataPack();
            fallbackPack.WriteCell(userid);
            fallbackPack.WriteCell(account_id);
            g_hLocalDB.Query(SQL_OnLoadClientVIP_Local, query, fallbackPack);
        }
        return;
    }

    ProcessClientVIPResult(client, account_id, results, true);
}

public void SQL_OnLoadClientVIP_Local(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int userid = pack.ReadCell();
    int account_id = pack.ReadCell();
    delete pack;

    int client = GetClientOfUserId(userid);
    if (!client || !IsClientInGame(client)) {
        return;
    }

    if (error[0] || results == null) {
        LogError("[VIP] Error leyendo SQLite local para %N: %s", client, error);
        FinalizeClientVIPLoad(client, false, "", -1);
        return;
    }

    ProcessClientVIPResult(client, account_id, results, false);
}

void ProcessClientVIPResult(int client, int account_id, DBResultSet results, bool fromMySQL) {
    if (results.FetchRow()) {
        int expires = results.FetchInt(0);
        char group[64];
        results.FetchString(1, group, sizeof(group));

        // Normalizar "Mitico" sin tilde por si viene así desde la web/PHP
        if (StrEqual(group, "Mitico", false)) {
            strcopy(group, sizeof(group), "Mítico");
        }

        if (expires > 0 && expires < GetTime()) {
            // Expiró: limpiar de ambas DBs
            char delQuery[256];
            Format(delQuery, sizeof(delQuery), "DELETE FROM vip_users WHERE account_id = %d", account_id);
            DB_ExecuteSyncWrite(delQuery);
            FinalizeClientVIPLoad(client, false, "", -1);
        } else {
            // VIP Activo: actualizar nombre/lastvisit y espejar en SQLite local
            char name[64], escapedName[129], query[512];
            GetClientName(client, name, sizeof(name));
            
            if (g_hMySQL != null) {
                g_hMySQL.Escape(name, escapedName, sizeof(escapedName));
            } else if (g_hLocalDB != null) {
                g_hLocalDB.Escape(name, escapedName, sizeof(escapedName));
            } else {
                strcopy(escapedName, sizeof(escapedName), name);
            }

            if (fromMySQL && g_hLocalDB != null) {
                // Replicar fila actualizada en SQLite local
                Format(query, sizeof(query), "REPLACE INTO vip_users (account_id, name, lastvisit, vip_group, expires) VALUES (%d, '%s', %d, '%s', %d)",
                    account_id, escapedName, GetTime(), group, expires);
                g_hLocalDB.Query(SQL_Callback_ErrorCheck, query);
            }

            if (g_hMySQL != null) {
                Format(query, sizeof(query), "UPDATE vip_users SET name = '%s', lastvisit = %d WHERE account_id = %d", escapedName, GetTime(), account_id);
                g_hMySQL.Query(SQL_Callback_ErrorCheck, query);
            }

            FinalizeClientVIPLoad(client, true, group, expires);
        }
    } else {
        // No existe en MySQL: asegurarnos de borrarlo del SQLite local si alguna vez estuvo
        if (fromMySQL && g_hLocalDB != null) {
            char delLocal[256];
            Format(delLocal, sizeof(delLocal), "DELETE FROM vip_users WHERE account_id = %d", account_id);
            g_hLocalDB.Query(SQL_Callback_ErrorCheck, delLocal);
        }
        FinalizeClientVIPLoad(client, false, "", -1);
    }
}

void FinalizeClientVIPLoad(int client, bool isVIP, const char[] group, int expires) {
    // [WEB] Si el refresco periodico no cambio nada, no re-disparar forwards
    if (g_bClientVIPLoaded[client] && g_bClientIsVIP[client] == isVIP && g_iClientVIPExpires[client] == expires
        && StrEqual(g_sClientVIPGroup[client], group)) {
        return;
    }
    g_bClientVIPLoaded[client] = true;
    g_bClientIsVIP[client] = isVIP;
    strcopy(g_sClientVIPGroup[client], sizeof(g_sClientVIPGroup[]), group);
    g_iClientVIPExpires[client] = expires;

    // Avisar a todos los módulos (VIP CCC, SmokeColors, etc.) que el cliente ya está listo
    Call_StartForward(g_VIPLoadedForward);
    Call_PushCell(client);
    Call_PushCell(isVIP);
    Call_PushString(group);
    Call_Finish();

    if (isVIP) {
        char groupCopy[64];
        strcopy(groupCopy, sizeof(groupCopy), group);
        Call_StartForward(g_VIPCheckForward);
        Call_PushCell(client);
        Call_PushStringEx(groupCopy, sizeof(groupCopy), SM_PARAM_STRING_UTF8|SM_PARAM_STRING_COPY, SM_PARAM_COPYBACK);
        Call_PushCell(sizeof(groupCopy));
        Call_Finish();
    }
}

// ============================================================================
// [WEB] REFRESCO PERIODICO: la web escribe directo en vip_users (sin RCON).
// Cada 60s se re-consulta MySQL para los jugadores conectados que NO son VIP
// (compra nueva) o cuyo VIP vence en menos de 10 minutos (extension/renovacion).
// Si el jugador pasa a ser VIP, FinalizeClientVIPLoad dispara VIP_OnClientLoaded
// y todos los modulos (CCC, Neon, Trails...) se aplican en caliente.
// ============================================================================

public Action Timer_RefreshFromWeb(Handle timer) {
    if (g_hMySQL == null) {
        return Plugin_Continue;
    }
    int now = GetTime();
    for (int i = 1; i <= MaxClients; i++) {
        if (!IsClientInGame(i) || IsFakeClient(i) || !IsClientAuthorized(i) || !g_bClientVIPLoaded[i]) {
            continue;
        }
        bool needsRefresh = !g_bClientIsVIP[i]
            || (g_iClientVIPExpires[i] > 0 && g_iClientVIPExpires[i] - now < 600);
        if (needsRefresh) {
            LoadClientVIPData(i);
        }
    }
    return Plugin_Continue;
}

// ============================================================================
// NATIVES (Lectura instantánea desde RAM - 0 ms delay)
// ============================================================================

public int Native_IsClientVIP(Handle plugin, int numParams) {
    int client = GetNativeCell(1);
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return false;
    }
    if (!g_bClientIsVIP[client]) {
        return false;
    }
    // Verificar expiración en tiempo real por si venció mientras jugaba
    if (g_iClientVIPExpires[client] > 0 && g_iClientVIPExpires[client] < GetTime()) {
        ResetClientVIPCache(client);
        return false;
    }
    return true;
}

public int Native_GetClientGroup(Handle plugin, int numParams) {
    int client = GetNativeCell(1);
    int maxlen = GetNativeCell(3);

    if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client) || !g_bClientIsVIP[client]) {
        SetNativeString(2, "", maxlen);
        return false;
    }
    if (g_iClientVIPExpires[client] > 0 && g_iClientVIPExpires[client] < GetTime()) {
        ResetClientVIPCache(client);
        SetNativeString(2, "", maxlen);
        return false;
    }

    SetNativeString(2, g_sClientVIPGroup[client], maxlen);
    return true;
}

public int Native_GetClientExpires(Handle plugin, int numParams) {
    int client = GetNativeCell(1);
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client) || !g_bClientIsVIP[client]) {
        return -1;
    }
    return g_iClientVIPExpires[client];
}

// ============================================================================
// COMANDOS Y GESTIÓN DE ALTAS / EXTENSIONES / BAJAS (MySQL + Espejo Local)
// ============================================================================

public Action Command_AddVIP_Listener(int client, const char[] command, int args) {
    AdminId admin = GetUserAdmin(client);
    if (admin == INVALID_ADMIN_ID || !(GetAdminFlags(admin, Access_Effective) & ADMFLAG_ROOT)) {
        PrintToChat(client, "[VIP] Error: No tienes permisos ROOT para usar este comando.");
        return Plugin_Handled;
    }
    return Command_AddVIP(client, args);
}

public Action Command_AddVIP(int client, int args) {
    if (args < 3) {
        if (client == 0) {
            PrintToServer("[VIP] Uso: sm_addvip <steamid> <seconds> <group>");
        } else {
            PrintToChat(client, "[VIP] Uso: !addvip <steamid> <seconds> <group>");
        }
        return Plugin_Handled;
    }

    char steamid[64], seconds[16], groupName[32];
    GetCmdArg(1, steamid, sizeof(steamid));
    GetCmdArg(2, seconds, sizeof(seconds));
    GetCmdArg(3, groupName, sizeof(groupName));

    if (!IsValidSteamID(steamid)) {
        ReplyToCommand(client, "[VIP] Error: SteamID inválido (%s)", steamid);
        return Plugin_Handled;
    }

    int seconds_int;
    if (!StringToIntEx(seconds, seconds_int) || seconds_int < 0) {
        ReplyToCommand(client, "[VIP] Error: Segundos inválidos (%s)", seconds);
        return Plugin_Handled;
    }

    char normalizedGroup[32];
    strcopy(normalizedGroup, sizeof(normalizedGroup), groupName);
    ReplaceString(normalizedGroup, sizeof(normalizedGroup), "mitico", "Mítico", false);

    if (!StrEqual(normalizedGroup, "Elite", false) && !StrEqual(normalizedGroup, "Mítico", false)) {
        ReplyToCommand(client, "[VIP] Error: Grupo inválido (%s). Usa Elite o Mítico.", groupName);
        return Plugin_Handled;
    }
    // Estandarizar mayúsculas
    if (StrEqual(normalizedGroup, "Elite", false)) strcopy(normalizedGroup, sizeof(normalizedGroup), "Elite");
    if (StrEqual(normalizedGroup, "Mítico", false)) strcopy(normalizedGroup, sizeof(normalizedGroup), "Mítico");

    // Ajustar duraciones predefinidas (+1 día)
    if (seconds_int == 30 * 24 * 60 * 60 || seconds_int == 90 * 24 * 60 * 60 || seconds_int == 180 * 24 * 60 * 60) {
        seconds_int += 86400;
    }

    int expires = seconds_int == 0 ? 0 : GetTime() + seconds_int;
    
    char name[64], escapedName[129];
    int target = FindTargetBySteamID(steamid);
    if (target != -1) {
        GetClientName(target, name, sizeof(name));
    } else {
        strcopy(name, sizeof(name), "desconectado");
    }

    int account_id = GetAccountIDFromSteamID(steamid);
    if (account_id <= 0) {
        ReplyToCommand(client, "[VIP] Error: No se pudo calcular account_id desde SteamID %s", steamid);
        return Plugin_Handled;
    }

    if (g_hMySQL != null) {
        g_hMySQL.Escape(name, escapedName, sizeof(escapedName));
    } else if (g_hLocalDB != null) {
        g_hLocalDB.Escape(name, escapedName, sizeof(escapedName));
    } else {
        strcopy(escapedName, sizeof(escapedName), name);
    }

    char query[512];
    Format(query, sizeof(query), "REPLACE INTO vip_users (account_id, name, lastvisit, vip_group, expires) VALUES (%d, '%s', %d, '%s', %d)", 
           account_id, escapedName, GetTime(), normalizedGroup, expires);

    DataPack pack = new DataPack();
    pack.WriteCell(client == 0 ? 0 : GetClientUserId(client));
    DB_ExecuteSyncWrite(query, pack, SQL_Callback_AddVIP);

    // Actualizar caché RAM al instante si el jugador está conectado
    if (target != -1) {
        FinalizeClientVIPLoad(target, true, normalizedGroup, expires);
    }

    char durationText[64];
    FormatDurationText(seconds_int, durationText, sizeof(durationText));
    ReplyToCommand(client, "[VIP] %s añadido como VIP en grupo %s (%s).", name, normalizedGroup, durationText);
    return Plugin_Handled;
}

public Action Command_ExtendVIP(int client, int args) {
    if (args < 2) {
        ReplyToCommand(client, "[VIP] Uso: !extendvip <steamid> <seconds>");
        return Plugin_Handled;
    }

    char steamid[64], seconds[16];
    GetCmdArg(1, steamid, sizeof(steamid));
    GetCmdArg(2, seconds, sizeof(seconds));

    if (!IsValidSteamID(steamid)) {
        ReplyToCommand(client, "[VIP] Error: SteamID inválido (%s)", steamid);
        return Plugin_Handled;
    }

    int seconds_int;
    if (!StringToIntEx(seconds, seconds_int) || seconds_int <= 0) {
        ReplyToCommand(client, "[VIP] Error: Segundos inválidos (%s).", seconds);
        return Plugin_Handled;
    }

    int account_id = GetAccountIDFromSteamID(steamid);
    if (account_id <= 0) {
        ReplyToCommand(client, "[VIP] Error: No se pudo calcular account_id desde SteamID %s", steamid);
        return Plugin_Handled;
    }

    Database activeDB = (g_hMySQL != null) ? g_hMySQL : g_hLocalDB;
    if (activeDB == null) {
        ReplyToCommand(client, "[VIP] Error: No hay conexión a base de datos.");
        return Plugin_Handled;
    }

    char query[256];
    Format(query, sizeof(query), "SELECT expires, vip_group, name FROM vip_users WHERE account_id = %d", account_id);

    DataPack pack = new DataPack();
    pack.WriteCell(client == 0 ? 0 : GetClientUserId(client));
    pack.WriteCell(account_id);
    pack.WriteCell(seconds_int);
    pack.WriteString(steamid);
    pack.WriteString("");
    activeDB.Query(SQL_ExtendVIP, query, pack);

    return Plugin_Handled;
}

public void SQL_ExtendVIP(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int callerUserId = pack.ReadCell();
    int client = (callerUserId == 0) ? 0 : GetClientOfUserId(callerUserId);
    int account_id = pack.ReadCell();
    int seconds_to_add = pack.ReadCell();
    char steamid[64], new_group[32];
    pack.ReadString(steamid, sizeof(steamid));
    pack.ReadString(new_group, sizeof(new_group));
    delete pack;

    if (callerUserId != 0 && (!client || !IsClientInGame(client))) {
        return;
    }

    if (error[0]) {
        LogError("[VIP] Error al verificar VIP para extender: %s", error);
        ReplyToCommand(client, "[VIP] Error al verificar VIP: %s", error);
        return;
    }

    char normalizedGroup[32];
    strcopy(normalizedGroup, sizeof(normalizedGroup), new_group);
    if (new_group[0] != '\0') {
        ReplaceString(normalizedGroup, sizeof(normalizedGroup), "mitico", "Mítico", false);
    }

    char name[64], groupName[32];
    int target = FindTargetBySteamID(steamid);
    if (target != -1) {
        GetClientName(target, name, sizeof(name));
    } else {
        strcopy(name, sizeof(name), "desconectado");
    }

    int expires;
    if (results.FetchRow()) {
        expires = results.FetchInt(0);
        results.FetchString(1, groupName, sizeof(groupName));
        if (target == -1) {
            results.FetchString(2, name, sizeof(name));
        }

        if (normalizedGroup[0] != '\0') {
            strcopy(groupName, sizeof(groupName), normalizedGroup);
        }

        if (expires == 0) {
            ReplyToCommand(client, "[VIP] Error: %s tiene VIP permanente, no se pueden añadir más días.", name);
            return;
        }

        if (expires < GetTime()) {
            expires = GetTime() + seconds_to_add;
        } else {
            expires += seconds_to_add;
        }
    } else {
        strcopy(groupName, sizeof(groupName), "Elite");
        if (normalizedGroup[0] != '\0') {
            strcopy(groupName, sizeof(groupName), normalizedGroup);
        }
        expires = GetTime() + seconds_to_add;
    }

    char escapedName[129];
    if (g_hMySQL != null) {
        g_hMySQL.Escape(name, escapedName, sizeof(escapedName));
    } else if (g_hLocalDB != null) {
        g_hLocalDB.Escape(name, escapedName, sizeof(escapedName));
    } else {
        strcopy(escapedName, sizeof(escapedName), name);
    }

    char query[512];
    Format(query, sizeof(query), "REPLACE INTO vip_users (account_id, name, lastvisit, vip_group, expires) VALUES (%d, '%s', %d, '%s', %d)", 
           account_id, escapedName, GetTime(), groupName, expires);

    DataPack newPack = new DataPack();
    newPack.WriteCell(callerUserId);
    newPack.WriteString(name);
    newPack.WriteString(groupName);
    newPack.WriteCell(seconds_to_add);
    DB_ExecuteSyncWrite(query, newPack, SQL_Callback_ExtendVIP);

    // Actualizar caché RAM en vivo si está conectado
    if (target != -1) {
        FinalizeClientVIPLoad(target, true, groupName, expires);
    }
}

public void SQL_Callback_ExtendVIP(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int callerUserId = pack.ReadCell();
    int client = (callerUserId == 0) ? 0 : GetClientOfUserId(callerUserId);
    char name[64], groupName[32];
    pack.ReadString(name, sizeof(name));
    pack.ReadString(groupName, sizeof(groupName));
    int seconds_added = pack.ReadCell();
    delete pack;

    if (callerUserId != 0 && (!client || !IsClientInGame(client))) {
        return;
    }

    if (error[0]) {
        LogError("[VIP] Error al extender/añadir VIP: %s", error);
        ReplyToCommand(client, "[VIP] Error al extender/añadir VIP: %s", error);
    } else {
        char durationText[64];
        FormatDurationText(seconds_added, durationText, sizeof(durationText));
        ReplyToCommand(client, "[VIP] %s: VIP extendido/añadido en grupo %s por %s.", name, groupName, durationText);
    }
}

public void SQL_Callback_AddVIP(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int callerUserId = pack.ReadCell();
    int client = (callerUserId == 0) ? 0 : GetClientOfUserId(callerUserId);
    delete pack;

    if (callerUserId != 0 && (!client || !IsClientInGame(client))) {
        return;
    }
    if (error[0]) {
        ReplyToCommand(client, "[VIP] Error al añadir VIP en DB: %s", error);
    } else {
        ReplyToCommand(client, "[VIP] VIP guardado en MySQL y sincronizado localmente.");
    }
}

public void SQL_Callback_RemoveVIP(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int client = GetClientOfUserId(pack.ReadCell());
    delete pack;
    
    if (client && IsClientInGame(client)) {
        if (error[0]) {
            PrintToChat(client, "[VIP] Error al remover VIP: %s", error);
        } else {
            PrintToChat(client, "[VIP] VIP removido de MySQL y caché local.");
        }
    }
}

public void SQL_Callback_ErrorCheck(Database db, DBResultSet results, const char[] error, any data) {
    if (error[0]) {
        LogError("[VIP] Error en consulta SQL: %s", error);
    }
}

public Action Timer_CleanExpiredVIPs(Handle timer) {
    char query[256];
    Format(query, sizeof(query), "DELETE FROM vip_users WHERE expires > 0 AND expires < %d", GetTime());
    DB_ExecuteSyncWrite(query);
    return Plugin_Continue;
}

// ============================================================================
// MENÚS DE ADMINISTRACIÓN (!admin -> VIP)
// ============================================================================

public void OnLibraryAdded(const char[] name) {
    if (StrEqual(name, "adminmenu")) {
        g_hAdminMenu = GetAdminTopMenu();
        if (g_hAdminMenu != null) {
            OnAdminMenuReady(g_hAdminMenu);
        }
    }
}

public void OnAdminMenuReady(Handle topmenu) {
    if (topmenu == null) return;
    if (g_hAdminMenu == null) {
        g_hAdminMenu = view_as<TopMenu>(topmenu);
    } else if (g_hAdminMenu != view_as<TopMenu>(topmenu)) {
        return;
    }

    TopMenuObject existing_category = FindTopMenuCategory(g_hAdminMenu, "sm_vip_menu");
    if (existing_category != INVALID_TOPMENUOBJECT) {
        AddVIPMenuItems(g_hAdminMenu, existing_category);
        return;
    }

    TopMenuObject vip_category = AddToTopMenu(
        g_hAdminMenu,
        "sm_vip_menu",
        TopMenuObject_Category,
        AdminMenu_VIPCategory,
        INVALID_TOPMENUOBJECT,
        "sm_vip_menu",
        ADMFLAG_ROOT
    );
    if (vip_category != INVALID_TOPMENUOBJECT) {
        AddVIPMenuItems(g_hAdminMenu, vip_category);
    }
}

void AddVIPMenuItems(TopMenu topmenu, TopMenuObject vip_category) {
    AddToTopMenu(topmenu, "sm_vip_add", TopMenuObject_Item, AdminMenu_AddVIP, vip_category, "sm_vip_add", ADMFLAG_ROOT);
    AddToTopMenu(topmenu, "sm_vip_remove", TopMenuObject_Item, AdminMenu_RemoveVIP, vip_category, "sm_vip_remove", ADMFLAG_ROOT);
    AddToTopMenu(topmenu, "sm_vip_list_online", TopMenuObject_Item, AdminMenu_ListVIPOnline, vip_category, "sm_vip_list_online", ADMFLAG_ROOT);
    AddToTopMenu(topmenu, "sm_vip_list_offline", TopMenuObject_Item, AdminMenu_ListVIPOffline, vip_category, "sm_vip_list_offline", ADMFLAG_ROOT);
}

public void AdminMenu_VIPCategory(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayTitle) {
        Format(buffer, maxlength, "Gestión de VIP");
    } else if (action == TopMenuAction_DisplayOption) {
        Format(buffer, maxlength, "VIP");
    }
}

// 1. Añadir VIP (Lee directo de RAM, 0 delay!)
public void AdminMenu_AddVIP(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayOption) {
        Format(buffer, maxlength, "Añadir VIP");
    } else if (action == TopMenuAction_SelectOption) {
        Menu menu = new Menu(MenuHandler_AddVIP);
        menu.SetTitle("Añadir VIP - Jugadores Conectados");
        int playerCount = 0;
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i) && !g_bClientIsVIP[i]) {
                char name[32], steamid[32], info[64];
                GetClientName(i, name, sizeof(name));
                GetClientAuthId(i, AuthId_Steam2, steamid, sizeof(steamid));
                Format(info, sizeof(info), "%s|%s", steamid, name);
                menu.AddItem(info, name);
                playerCount++;
            }
        }
        if (playerCount == 0) {
            menu.AddItem("", "No hay jugadores conectados sin VIP", ITEMDRAW_DISABLED);
        }
        menu.Display(param, MENU_TIME_FOREVER);
    }
}

public int MenuHandler_AddVIP(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char info[64], parts[2][32];
        menu.GetItem(param2, info, sizeof(info));
        ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

        Menu groupMenu = new Menu(MenuHandler_GroupVIP);
        groupMenu.SetTitle("Añadir VIP - Grupo para %s", parts[1]);
        char infoGroup[128];
        Format(infoGroup, sizeof(infoGroup), "%s|%s", parts[0], parts[1]);
        groupMenu.AddItem(infoGroup, "Elite");
        groupMenu.AddItem(infoGroup, "Mítico");
        groupMenu.Display(param1, MENU_TIME_FOREVER);
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

public int MenuHandler_GroupVIP(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char info[128], parts[2][64], groupName[32];
        menu.GetItem(param2, info, sizeof(info), _, groupName, sizeof(groupName));
        ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

        Menu durationMenu = new Menu(MenuHandler_DurationVIP);
        durationMenu.SetTitle("Añadir VIP - Duración para %s (%s)", parts[1], groupName);
        char infoDuration[128];
        Format(infoDuration, sizeof(infoDuration), "%s|%s|%s|%d", parts[0], parts[1], groupName, 30 * 24 * 60 * 60);
        durationMenu.AddItem(infoDuration, "1 Mes");
        Format(infoDuration, sizeof(infoDuration), "%s|%s|%s|%d", parts[0], parts[1], groupName, 90 * 24 * 60 * 60);
        durationMenu.AddItem(infoDuration, "3 Meses");
        Format(infoDuration, sizeof(infoDuration), "%s|%s|%s|%d", parts[0], parts[1], groupName, 180 * 24 * 60 * 60);
        durationMenu.AddItem(infoDuration, "6 Meses");
        Format(infoDuration, sizeof(infoDuration), "%s|%s|%s|0", parts[0], parts[1], groupName);
        durationMenu.AddItem(infoDuration, "Permanente");
        durationMenu.Display(param1, MENU_TIME_FOREVER);
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

public int MenuHandler_DurationVIP(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char info[128], parts[4][64];
        menu.GetItem(param2, info, sizeof(info));
        ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));
        int seconds = StringToInt(parts[3]);
        
        if (seconds == 30 * 24 * 60 * 60 || seconds == 90 * 24 * 60 * 60 || seconds == 180 * 24 * 60 * 60) {
            seconds += 86400;
        }

        char durationText[64];
        FormatDurationText(seconds, durationText, sizeof(durationText));

        Menu confirmMenu = new Menu(MenuHandler_ConfirmAddVIP);
        confirmMenu.SetTitle("Confirmar Añadir VIP");
        
        char confirmInfo[256], displayItem[128];
        Format(confirmInfo, sizeof(confirmInfo), "%s|%s|%s|%d", parts[0], parts[1], parts[2], seconds);
        Format(displayItem, sizeof(displayItem), "Añadir %s (%s) por %s", parts[1], parts[2], durationText);
        confirmMenu.AddItem(confirmInfo, displayItem);
        confirmMenu.AddItem("", "Cancelar");
        confirmMenu.Display(param1, MENU_TIME_FOREVER);
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

public int MenuHandler_ConfirmAddVIP(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char info[256], parts[4][64];
        menu.GetItem(param2, info, sizeof(info));
        if (StrEqual(info, "")) {
            PrintToChat(param1, "[VIP] Acción de añadir VIP cancelada.");
            return 0;
        }

        ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));
        char steamid[32], name[64], groupName[32], escapedName[129];
        strcopy(steamid, sizeof(steamid), parts[0]);
        strcopy(name, sizeof(name), parts[1]);
        strcopy(groupName, sizeof(groupName), parts[2]);
        int seconds = StringToInt(parts[3]);
        int expires = seconds == 0 ? 0 : GetTime() + seconds;

        int target = FindTargetBySteamID(steamid);
        int account_id = (target != -1) ? GetSteamAccountID(target) : GetAccountIDFromSteamID(steamid);
        if (account_id <= 0) {
            PrintToChat(param1, "[VIP] Error: No se pudo calcular account_id desde SteamID %s", steamid);
            return 0;
        }

        if (g_hMySQL != null) {
            g_hMySQL.Escape(name, escapedName, sizeof(escapedName));
        } else if (g_hLocalDB != null) {
            g_hLocalDB.Escape(name, escapedName, sizeof(escapedName));
        } else {
            strcopy(escapedName, sizeof(escapedName), name);
        }

        char query[512];
        Format(query, sizeof(query), "REPLACE INTO vip_users (account_id, name, lastvisit, vip_group, expires) VALUES (%d, '%s', %d, '%s', %d)", 
               account_id, escapedName, GetTime(), groupName, expires);

        DataPack pack = new DataPack();
        pack.WriteCell(GetClientUserId(param1));
        DB_ExecuteSyncWrite(query, pack, SQL_Callback_AddVIP);

        if (target != -1) {
            FinalizeClientVIPLoad(target, true, groupName, expires);
        }

        char durationText[64];
        FormatDurationText(seconds, durationText, sizeof(durationText));
        PrintToChat(param1, "[VIP] %s añadido como VIP en grupo %s (%s).", name, groupName, durationText);
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

// 2. Remover VIP (Consulta MySQL asíncrona)
public void AdminMenu_RemoveVIP(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayOption) {
        Format(buffer, maxlength, "Remover VIP");
    } else if (action == TopMenuAction_SelectOption) {
        Database activeDB = (g_hMySQL != null) ? g_hMySQL : g_hLocalDB;
        if (activeDB == null) return;

        DataPack pack = new DataPack();
        pack.WriteCell(GetClientUserId(param));
        activeDB.Query(SQL_ListVIPsForRemove, "SELECT account_id, name FROM vip_users", pack);
    }
}

public void SQL_ListVIPsForRemove(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int client = GetClientOfUserId(pack.ReadCell());
    delete pack;

    if (error[0] || !client || !IsClientInGame(client)) return;
    
    Menu menu = new Menu(MenuHandler_RemoveVIP);
    menu.SetTitle("Remover VIP");
    bool found_vip = false;
    while (results.FetchRow()) {
        int account_id = results.FetchInt(0);
        char name[64], info[64];
        results.FetchString(1, name, sizeof(name));
        Format(info, sizeof(info), "%d|%s", account_id, name);
        menu.AddItem(info, name);
        found_vip = true;
    }
    if (!found_vip) {
        menu.AddItem("", "No hay VIPs para remover", ITEMDRAW_DISABLED);
    }
    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_RemoveVIP(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char info[64], parts[2][64];
        menu.GetItem(param2, info, sizeof(info));
        ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));
        int account_id = StringToInt(parts[0]);

        RemoveVIPByAccountID(param1, account_id, parts[1]);
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

void RemoveVIPByAccountID(int adminClient, int account_id, const char[] name) {
    char query[256];
    Format(query, sizeof(query), "DELETE FROM vip_users WHERE account_id = %d", account_id);
    
    DataPack pack = new DataPack();
    pack.WriteCell(GetClientUserId(adminClient));
    DB_ExecuteSyncWrite(query, pack, SQL_Callback_RemoveVIP);

    // Si el jugador está conectado, quitarle el VIP de la RAM al instante
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i) && GetSteamAccountID(i) == account_id) {
            FinalizeClientVIPLoad(i, false, "", -1);
            break;
        }
    }
    PrintToChat(adminClient, "[VIP] Removiendo VIP de %s...", name);
}

// 3. Lista de VIPs Conectados (Lee directo de RAM - 0 delay!)
public void AdminMenu_ListVIPOnline(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayOption) {
        Format(buffer, maxlength, "Lista de VIPs Conectados");
    } else if (action == TopMenuAction_SelectOption) {
        Menu menu = new Menu(MenuHandler_VIPDetails);
        menu.SetTitle("VIPs Conectados");
        bool found_vip = false;

        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i) && g_bClientIsVIP[i]) {
                int account_id = GetSteamAccountID(i);
                char client_name[32], display[128], info[128];
                GetClientName(i, client_name, sizeof(client_name));
                Format(display, sizeof(display), "%s (%s)", client_name, g_sClientVIPGroup[i]);
                Format(info, sizeof(info), "%d|%s|%d|%s", account_id, client_name, g_iClientVIPExpires[i], g_sClientVIPGroup[i]);
                menu.AddItem(info, display);
                found_vip = true;
            }
        }

        if (!found_vip) {
            menu.AddItem("", "No hay VIPs conectados", ITEMDRAW_DISABLED);
        }
        menu.Display(param, MENU_TIME_FOREVER);
    }
}

// 4. Lista de VIPs Desconectados (Consulta MySQL asíncrona)
public void AdminMenu_ListVIPOffline(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayOption) {
        Format(buffer, maxlength, "Lista de VIPs Desconectados");
    } else if (action == TopMenuAction_SelectOption) {
        Database activeDB = (g_hMySQL != null) ? g_hMySQL : g_hLocalDB;
        if (activeDB == null) return;

        char query[256];
        Format(query, sizeof(query), "SELECT account_id, name, vip_group, expires FROM vip_users WHERE expires = 0 OR expires > %d", GetTime());
        DataPack pack = new DataPack();
        pack.WriteCell(GetClientUserId(param));
        activeDB.Query(SQL_ListVIPsOffline, query, pack);
    }
}

public void SQL_ListVIPsOffline(Database db, DBResultSet results, const char[] error, any data) {
    DataPack pack = view_as<DataPack>(data);
    pack.Reset();
    int client = GetClientOfUserId(pack.ReadCell());
    delete pack;

    if (error[0] || !client || !IsClientInGame(client)) return;

    Menu menu = new Menu(MenuHandler_VIPDetails);
    menu.SetTitle("VIPs Desconectados");
    bool found_vip = false;
    while (results.FetchRow()) {
        int account_id = results.FetchInt(0);
        bool is_connected = false;
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i) && GetSteamAccountID(i) == account_id) {
                is_connected = true;
                break;
            }
        }
        if (!is_connected) {
            char name[64], group[64], display[128], info[128];
            int expires = results.FetchInt(3);
            results.FetchString(1, name, sizeof(name));
            results.FetchString(2, group, sizeof(group));
            Format(display, sizeof(display), "%s (%s)", name, group);
            Format(info, sizeof(info), "%d|%s|%d|%s", account_id, name, expires, group);
            menu.AddItem(info, display);
            found_vip = true;
        }
    }
    if (!found_vip) {
        menu.AddItem("", "No hay VIPs desconectados", ITEMDRAW_DISABLED);
    }
    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_VIPDetails(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char info[128], parts[4][64];
        menu.GetItem(param2, info, sizeof(info));
        ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));
        int account_id = StringToInt(parts[0]);
        char name[64], group[32];
        strcopy(name, sizeof(name), parts[1]);
        int expires = StringToInt(parts[2]);
        strcopy(group, sizeof(group), parts[3]);

        Menu actionsMenu = new Menu(MenuHandler_VIPActions);
        actionsMenu.SetTitle("Acciones para VIP de %s (%s)", name, group);

        char expiryText[128];
        if (expires == 0) {
            strcopy(expiryText, sizeof(expiryText), "Permanente");
        } else {
            int time_left = expires - GetTime();
            if (time_left <= 0) {
                strcopy(expiryText, sizeof(expiryText), "Expirado");
            } else {
                int days = time_left / 86400;
                int hours = (time_left % 86400) / 3600;
                int minutes = (time_left % 3600) / 60;
                Format(expiryText, sizeof(expiryText), "%d días, %d horas, %d min", days, hours, minutes);
            }
        }
        
        char display[128];
        Format(display, sizeof(display), "VIP hasta: %s", expiryText);
        actionsMenu.AddItem("", display, ITEMDRAW_DISABLED);
        
        char removeInfo[128], extendInfo[128];
        Format(removeInfo, sizeof(removeInfo), "%d|%s", account_id, name);
        actionsMenu.AddItem(removeInfo, "Remover VIP");

        Format(extendInfo, sizeof(extendInfo), "%d|%s|extend", account_id, name);
        actionsMenu.AddItem(extendInfo, "Extender VIP");

        if (StrEqual(group, "Elite", false)) {
            char upgradeInfo[128];
            Format(upgradeInfo, sizeof(upgradeInfo), "%d|%s|upgrade", account_id, name);
            actionsMenu.AddItem(upgradeInfo, "Upgrade a Mítico");
        }

        actionsMenu.Display(param1, MENU_TIME_FOREVER);
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

public int MenuHandler_VIPActions(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char info[128], parts[3][64];
        menu.GetItem(param2, info, sizeof(info));
        int partsCount = ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));
        int account_id = StringToInt(parts[0]);
        char name[64];
        strcopy(name, sizeof(name), parts[1]);
        
        if (partsCount == 2) {
            RemoveVIPByAccountID(param1, account_id, name);
        } else if (partsCount == 3 && StrEqual(parts[2], "extend")) {
            Menu durationMenu = new Menu(MenuHandler_ExtendDurationVIP);
            durationMenu.SetTitle("Extender VIP para %s", name);
            char infoDuration[128];
            Format(infoDuration, sizeof(infoDuration), "%d|%s|%d", account_id, name, 30 * 24 * 60 * 60);
            durationMenu.AddItem(infoDuration, "1 Mes");
            Format(infoDuration, sizeof(infoDuration), "%d|%s|%d", account_id, name, 90 * 24 * 60 * 60);
            durationMenu.AddItem(infoDuration, "3 Meses");
            Format(infoDuration, sizeof(infoDuration), "%d|%s|%d", account_id, name, 180 * 24 * 60 * 60);
            durationMenu.AddItem(infoDuration, "6 Meses");
            durationMenu.Display(param1, MENU_TIME_FOREVER);
        } else if (partsCount == 3 && StrEqual(parts[2], "upgrade")) {
            Menu durationMenu = new Menu(MenuHandler_UpgradeDurationVIP);
            durationMenu.SetTitle("Upgrade a Mítico para %s - Duración", name);
            char infoDuration[128];
            Format(infoDuration, sizeof(infoDuration), "%d|%s|%d", account_id, name, 30 * 24 * 60 * 60);
            durationMenu.AddItem(infoDuration, "1 Mes");
            Format(infoDuration, sizeof(infoDuration), "%d|%s|%d", account_id, name, 90 * 24 * 60 * 60);
            durationMenu.AddItem(infoDuration, "3 Meses");
            Format(infoDuration, sizeof(infoDuration), "%d|%s|%d", account_id, name, 180 * 24 * 60 * 60);
            durationMenu.AddItem(infoDuration, "6 Meses");
            durationMenu.Display(param1, MENU_TIME_FOREVER);
        }
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

public int MenuHandler_ExtendDurationVIP(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        HandleDurationSelection(menu, param1, param2, "");
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

public int MenuHandler_UpgradeDurationVIP(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        HandleDurationSelection(menu, param1, param2, "Mítico");
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

void HandleDurationSelection(Menu menu, int param1, int param2, const char[] targetGroup) {
    char info[128], parts[3][64];
    menu.GetItem(param2, info, sizeof(info));
    ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));
    int account_id = StringToInt(parts[0]);
    int seconds = StringToInt(parts[2]);

    if (seconds == 30 * 24 * 60 * 60 || seconds == 90 * 24 * 60 * 60 || seconds == 180 * 24 * 60 * 60) {
        seconds += 86400;
    }

    char steamid[32];
    GetSteamIDFromAccountID(account_id, steamid, sizeof(steamid));

    Database activeDB = (g_hMySQL != null) ? g_hMySQL : g_hLocalDB;
    if (activeDB == null) return;

    char query[256];
    Format(query, sizeof(query), "SELECT expires, vip_group, name FROM vip_users WHERE account_id = %d", account_id);

    DataPack pack = new DataPack();
    pack.WriteCell(GetClientUserId(param1));
    pack.WriteCell(account_id);
    pack.WriteCell(seconds);
    pack.WriteString(steamid);
    pack.WriteString(targetGroup);
    activeDB.Query(SQL_ExtendVIP, query, pack);
}

// ============================================================================
// MENÚ JUGADOR (!vip - 100% desde RAM, apertura instantánea)
// ============================================================================

public Action Command_VIP(int client, int args) {
    if (client == 0 || !IsClientInGame(client)) {
        return Plugin_Handled;
    }

    if (!g_bClientVIPLoaded[client]) {
        PrintToChat(client, "[VIP] Verificando tus permisos VIP, intenta en un segundo...");
        return Plugin_Handled;
    }

    if (!g_bClientIsVIP[client]) {
        PrintToChat(client, "[VIP] No tienes permisos VIP.");
        return Plugin_Handled;
    }

    // Verificar expiración en vivo
    if (g_iClientVIPExpires[client] > 0 && g_iClientVIPExpires[client] < GetTime()) {
        ResetClientVIPCache(client);
        PrintToChat(client, "[VIP] Tu membresía VIP ha expirado.");
        return Plugin_Handled;
    }

    int groupIndex = -1;
    if (StrEqual(g_sClientVIPGroup[client], "Elite", false)) {
        groupIndex = 0;
    } else if (StrEqual(g_sClientVIPGroup[client], "Mítico", false)) {
        groupIndex = 1;
    } else {
        PrintToChat(client, "[VIP] No tienes un grupo VIP válido asignado.");
        return Plugin_Handled;
    }

    char expiryText[64];
    if (g_iClientVIPExpires[client] == 0) {
        strcopy(expiryText, sizeof(expiryText), "Permanente");
    } else {
        int time_left = g_iClientVIPExpires[client] - GetTime();
        int days = time_left / 86400;
        int hours = (time_left % 86400) / 3600;
        Format(expiryText, sizeof(expiryText), "%d días, %d horas", days, hours);
    }

    Menu menu = new Menu(MenuHandler_VIPMenu);
    menu.SetTitle("Menú VIP (%s - %s)", g_sClientVIPGroup[client], expiryText);
    
    if (LibraryExists("vip_ccc")) {
        menu.AddItem("sm_ccc", "Configurar Colores");
    }

    KeyValues kv = new KeyValues("PluginsVIP");
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "configs/vip_plugins.cfg");
    bool hasKV = kv.ImportFromFile(path);

    for (int i = 0; i < GetArraySize(g_VIPPluginsByGroup[groupIndex]); i++) {
        char plugin[64], display[64];
        GetArrayString(g_VIPPluginsByGroup[groupIndex], i, plugin, sizeof(plugin));
        if (StrEqual(plugin, "sm_ccc")) {
            continue;
        }
        strcopy(display, sizeof(display), plugin);
        if (hasKV && kv.JumpToKey(g_sClientVIPGroup[client])) {
            kv.GetString(plugin, display, sizeof(display), plugin);
            kv.Rewind();
        }
        menu.AddItem(plugin, display);
    }
    delete kv;

    if (GetArraySize(g_VIPPluginsByGroup[groupIndex]) == 0 && !LibraryExists("vip_ccc")) {
        menu.AddItem("", "No hay plugins disponibles para este grupo", ITEMDRAW_DISABLED);
    }
    menu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int MenuHandler_VIPMenu(Menu menu, MenuAction action, int param1, int param2) {
    if (action == MenuAction_Select) {
        char plugin[64];
        menu.GetItem(param2, plugin, sizeof(plugin));
        if (StrEqual(plugin, "sm_ccc")) {
            if (LibraryExists("vip_ccc")) {
                VIP_CCC_DisplayMenu(param1);
            } else {
                PrintToChat(param1, "[VIP] Error: El plugin Custom Chat Colors no está cargado.");
            }
        } else {
            ClientCommand(param1, plugin);
        }
    } else if (action == MenuAction_End) {
        delete menu;
    }
    return 0;
}

// ============================================================================
// CONFIG Y DEBUG
// ============================================================================

void LoadVIPPluginsFromConfig() {
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "configs/vip_plugins.cfg");

    if (!FileExists(path)) {
        RegisterVIPPlugin("Elite", "electroeffects");
        RegisterVIPPlugin("Elite", "sm_gravity");
        RegisterVIPPlugin("Elite", "sm_extrahp");
        RegisterVIPPlugin("Elite", "sm_ccc");
        RegisterVIPPlugin("Mítico", "sm_ccc");
        RegisterVIPPlugin("Mítico", "sm_speed");
        return;
    }

    KeyValues kv = new KeyValues("PluginsVIP");
    if (!kv.ImportFromFile(path)) {
        delete kv;
        return;
    }

    if (kv.JumpToKey("Elite")) {
        if (kv.GotoFirstSubKey(false)) {
            do {
                char pluginName[64];
                kv.GetString(NULL_STRING, pluginName, sizeof(pluginName));
                if (pluginName[0]) RegisterVIPPlugin("Elite", pluginName);
            } while (kv.GotoNextKey(false));
            kv.GoBack();
        }
        kv.GoBack();
    }

    if (kv.JumpToKey("Mítico")) {
        if (kv.GotoFirstSubKey(false)) {
            do {
                char pluginName[64];
                kv.GetString(NULL_STRING, pluginName, sizeof(pluginName));
                if (pluginName[0]) RegisterVIPPlugin("Mítico", pluginName);
            } while (kv.GotoNextKey(false));
            kv.GoBack();
        }
        kv.GoBack();
    }

    delete kv;

    if (FindStringInArray(g_VIPPluginsByGroup[0], "sm_ccc") == -1) RegisterVIPPlugin("Elite", "sm_ccc");
    if (FindStringInArray(g_VIPPluginsByGroup[1], "sm_ccc") == -1) RegisterVIPPlugin("Mítico", "sm_ccc");
}

public Action Command_VIPDebug(int client, int args) {
    if (client == 0) return Plugin_Handled;

    PrintToChat(client, "[VIP] --- Depuración del sistema VIP Híbrido ---");
    PrintToChat(client, "[VIP] MySQL Remoto: %s | SQLite Local: %s", (g_hMySQL != null) ? "OK" : "CAÍDO", (g_hLocalDB != null) ? "OK" : "ERROR");
    PrintToChat(client, "[VIP] Tu estado en RAM: Loaded=%d | IsVIP=%d | Grupo=%s", g_bClientVIPLoaded[client], g_bClientIsVIP[client], g_sClientVIPGroup[client]);
    return Plugin_Handled;
}

// ============================================================================
// STOCKS AUXILIARES
// ============================================================================

void FormatDurationText(int seconds, char[] buffer, int maxlen) {
    if (seconds == 0) {
        strcopy(buffer, maxlen, "Permanente");
    } else if (seconds == 30 * 24 * 60 * 60 + 86400) {
        strcopy(buffer, maxlen, "1 Mes + 1 Día");
    } else if (seconds == 90 * 24 * 60 * 60 + 86400) {
        strcopy(buffer, maxlen, "3 Meses + 1 Día");
    } else if (seconds == 180 * 24 * 60 * 60 + 86400) {
        strcopy(buffer, maxlen, "6 Meses + 1 Día");
    } else {
        Format(buffer, maxlen, "%d días", seconds / 86400);
    }
}

stock bool IsValidSteamID(const char[] steamid) {
    if (strlen(steamid) < 15 || StrContains(steamid, "STEAM_0") != 0) return false;
    char parts[3][32];
    if (ExplodeString(steamid, ":", parts, sizeof(parts), sizeof(parts[])) != 3) return false;
    int x = StringToInt(parts[1]);
    int z = StringToInt(parts[2]);
    return (x >= 0 && x <= 1 && z > 0);
}

stock int GetAccountIDFromSteamID(const char[] steamid) {
    char parts[3][32];
    if (ExplodeString(steamid, ":", parts, sizeof(parts), sizeof(parts[])) != 3) return -1;
    int account_id = StringToInt(parts[2]);
    int part_1 = StringToInt(parts[1]);
    if (parts[0][6] == '0' || parts[0][6] == '1') {
        account_id = account_id * 2 + part_1;
    }
    return account_id;
}

stock void GetSteamIDFromAccountID(int account_id, char[] steamid, int length) {
    Format(steamid, length, "STEAM_0:%d:%d", account_id % 2, account_id / 2);
}

stock void RegisterVIPPlugin(const char[] groupName, const char[] pluginName) {
    if (StrEqual(groupName, "Elite", false)) {
        PushArrayString(g_VIPPluginsByGroup[0], pluginName);
    } else if (StrEqual(groupName, "Mítico", false)) {
        PushArrayString(g_VIPPluginsByGroup[1], pluginName);
    }
}

stock int FindTargetBySteamID(const char[] steamid) {
    char client_steamid[64];
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            GetClientAuthId(i, AuthId_Steam2, client_steamid, sizeof(client_steamid));
            if (StrEqual(steamid, client_steamid, false)) {
                return i;
            }
        }
    }
    return -1;
}