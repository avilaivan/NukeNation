#pragma semicolon 1
#pragma newdecls required
#pragma dynamic 32768

#include <sourcemod>
#include <sdktools>

#define PLUGIN_VERSION "1.1.0"

// Nombre exacto de tu conexion en addons/sourcemod/configs/databases.cfg
#define DB_CONFIG_NAME "topweapon"   // [WEB] conexion MySQL propia (ver databases.cfg)

#define MENU_MODE_NONE         0
#define MENU_MODE_ONLINE       1
#define MENU_MODE_OFFLINE      2
#define MENU_MODE_MY_WEAPONS   3

Database g_hDB = null;
bool g_bDBReady = false;

ConVar g_cvCheats = null;
ConVar g_cvAceMode = null;
ConVar g_cvMinPlayers = null;

// Estado de rachas / ACEs por jugador
int g_iKillStreak[MAXPLAYERS + 1];
bool g_bAceScoredThisRound[MAXPLAYERS + 1];

// Estado de navegacion de menus por jugador
int g_iMenuMode[MAXPLAYERS + 1];
char g_sSelectedWeapon[MAXPLAYERS + 1][32];

public Plugin myinfo = 
{
    name = "Nuke Nation - Top Weapon & ACE (MySQL)",
    author = "Botsi / Nuke Nation",
    description = "Ranking MySQL de kills por arma (conectados, desconectados, personal) y contador de ACEs",
    version = PLUGIN_VERSION,
    url = ""
};

public void OnPluginStart()
{
    g_cvCheats = FindConVar("sv_cheats");
    g_cvAceMode = CreateConVar("sm_topweapon_ace_mode", "0", "0 = 5 bajas en una misma ronda | 1 = 5 bajas seguidas sin morir (entre rondas)", _, true, 0.0, true, 1.0);
    g_cvMinPlayers = CreateConVar("sm_topweapon_minplayers", "2", "Minimo de jugadores reales conectados para registrar kills/ACEs", _, true, 1.0, true, 64.0);

    // Solo admins (flag 'b' / Generic) para testeo.
    // Para hacerlo publico luego: cambiar RegAdminCmd por RegConsoleCmd y quitar ADMFLAG_GENERIC.
    RegAdminCmd("sm_topweapon", Command_TopWeapon, ADMFLAG_GENERIC, "Menu de Top Armas (Conectados, Desconectados, Mis Armas) y ACEs");

    HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
    HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);

    if (!SQL_CheckConfig(DB_CONFIG_NAME))
    {
        SetFailState("[TopWeapon] No existe la configuracion '%s' en databases.cfg", DB_CONFIG_NAME);
        return;
    }

    Database.Connect(SQL_OnConnect, DB_CONFIG_NAME);
}

// ============================================================================
// CONEXION Y CREACION ATOMICA DE TABLAS
// ============================================================================

public void SQL_OnConnect(Database db, const char[] error, any data)
{
    if (db == null)
    {
        SetFailState("[TopWeapon] Fallo conexion a MySQL (%s): %s", DB_CONFIG_NAME, error);
        return;
    }

    g_hDB = db;
    g_hDB.SetCharset("utf8mb4");

    Transaction txn = new Transaction();

    txn.AddQuery(
        "CREATE TABLE IF NOT EXISTS `nn_topweapon_kills` (" ...
        "`steamid` VARCHAR(32) NOT NULL," ...
        "`name` VARCHAR(64) NOT NULL," ...
        "`weapon` VARCHAR(32) NOT NULL," ...
        "`kills` INT(11) UNSIGNED NOT NULL DEFAULT 0," ...
        "`last_updated` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP," ...
        "PRIMARY KEY (`steamid`, `weapon`)," ...
        "INDEX `idx_weapon_kills` (`weapon`, `kills` DESC)" ...
        ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;"
    );

    txn.AddQuery(
        "CREATE TABLE IF NOT EXISTS `nn_topweapon_aces` (" ...
        "`steamid` VARCHAR(32) NOT NULL," ...
        "`name` VARCHAR(64) NOT NULL," ...
        "`aces` INT(11) UNSIGNED NOT NULL DEFAULT 0," ...
        "`last_updated` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP," ...
        "PRIMARY KEY (`steamid`)," ...
        "INDEX `idx_aces` (`aces` DESC)" ...
        ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;"
    );

    g_hDB.Execute(txn, SQLTxn_OnInitSuccess, SQLTxn_OnInitError);
}

public void SQLTxn_OnInitSuccess(Database db, any data, int numQueries, DBResultSet[] results, any[] queryData)
{
    g_bDBReady = true;
    PrintToServer("[TopWeapon] Conectado a MySQL y tablas verificadas correctamente.");
}

public void SQLTxn_OnInitError(Database db, any data, int numQueries, const char[] error, int failIndex, any[] queryData)
{
    SetFailState("[TopWeapon] Error creando tablas MySQL (Query #%d): %s", failIndex, error);
}

public void SQL_CheckError(Database db, DBResultSet results, const char[] error, any data)
{
    if (results == null)
    {
        LogError("[TopWeapon] Error ejecutando consulta SQL: %s", error);
    }
}

// ============================================================================
// EVENTOS DE JUEGO Y REGISTRO DE KILLS / ACES
// ============================================================================

public void OnClientPutInServer(int client)
{
    g_iKillStreak[client] = 0;
    g_bAceScoredThisRound[client] = false;
    g_iMenuMode[client] = MENU_MODE_NONE;
    g_sSelectedWeapon[client][0] = '\0';
}

public void OnClientDisconnect(int client)
{
    g_iKillStreak[client] = 0;
    g_bAceScoredThisRound[client] = false;
    g_iMenuMode[client] = MENU_MODE_NONE;
    g_sSelectedWeapon[client][0] = '\0';
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
    bool resetEachRound = (g_cvAceMode.IntValue == 0);

    for (int i = 1; i <= MaxClients; i++)
    {
        g_bAceScoredThisRound[i] = false;
        if (resetEachRound)
        {
            g_iKillStreak[i] = 0;
        }
    }
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int victim = GetClientOfUserId(event.GetInt("userid"));
    int attacker = GetClientOfUserId(event.GetInt("attacker"));

    // Siempre reiniciar la racha de la victima al morir
    if (victim > 0 && victim <= MaxClients)
    {
        g_iKillStreak[victim] = 0;
    }

    if (!g_bDBReady || g_hDB == null)
        return;

    // No registrar con sv_cheats 1
    if (g_cvCheats != null && g_cvCheats.BoolValue)
        return;

    // Validar jugadores reales
    if (attacker <= 0 || attacker > MaxClients || !IsClientInGame(attacker) || IsFakeClient(attacker) || !IsClientAuthorized(attacker))
        return;

    if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim) || IsFakeClient(victim))
        return;

    if (attacker == victim || GetClientTeam(attacker) == GetClientTeam(victim))
        return;

    // Verificar minimo de jugadores reales conectados
    if (GetRealPlayerCount() < g_cvMinPlayers.IntValue)
        return;

    char sWeapon[32];
    event.GetString("weapon", sWeapon, sizeof(sWeapon));
    if (sWeapon[0] == '\0')
        return;

    ReplaceString(sWeapon, sizeof(sWeapon), "weapon_", "", false);
    TrimString(sWeapon);

    // Filtrar muertes ambientales que no son armas reales
    if (!IsValidTrackableWeapon(sWeapon))
        return;

    char sSteamID[32];
    if (!GetClientAuthId(attacker, AuthId_Steam2, sSteamID, sizeof(sSteamID)))
        return;

    char sName[64], sEscapedName[129], sEscapedWeapon[65];
    GetClientName(attacker, sName, sizeof(sName));
    g_hDB.Escape(sName, sEscapedName, sizeof(sEscapedName));
    g_hDB.Escape(sWeapon, sEscapedWeapon, sizeof(sEscapedWeapon));

    // 1. Registrar Kill por arma
    char sQuery[512];
    Format(sQuery, sizeof(sQuery),
        "INSERT INTO `nn_topweapon_kills` (`steamid`, `name`, `weapon`, `kills`) " ...
        "VALUES ('%s', '%s', '%s', 1) " ...
        "ON DUPLICATE KEY UPDATE `kills` = `kills` + 1, `name` = '%s';",
        sSteamID, sEscapedName, sEscapedWeapon, sEscapedName
    );
    g_hDB.Query(SQL_CheckError, sQuery);

    // 2. Logica de ACE (5 bajas seguidas)
    g_iKillStreak[attacker]++;

    if (g_iKillStreak[attacker] >= 5)
    {
        int aceMode = g_cvAceMode.IntValue;

        // Modo 0: 1 ACE por ronda | Modo 1: Cada 5 kills seguidas sin morir
        if ((aceMode == 0 && !g_bAceScoredThisRound[attacker]) || aceMode == 1)
        {
            g_bAceScoredThisRound[attacker] = true;
            if (aceMode == 1)
            {
                g_iKillStreak[attacker] = 0;
            }

            char sAceQuery[512];
            Format(sAceQuery, sizeof(sAceQuery),
                "INSERT INTO `nn_topweapon_aces` (`steamid`, `name`, `aces`) " ...
                "VALUES ('%s', '%s', 1) " ...
                "ON DUPLICATE KEY UPDATE `aces` = `aces` + 1, `name` = '%s';",
                sSteamID, sEscapedName, sEscapedName
            );
            g_hDB.Query(SQL_CheckError, sAceQuery);

            PrintToChatAll(" \x04[Nuke Nation]\x01 \x03%s\x01 metio un \x04ACE\x01 (5 bajas seguidas)!", sName);
        }
    }
}

// ============================================================================
// COMANDO Y MENU PRINCIPAL
// ============================================================================

public Action Command_TopWeapon(int client, int args)
{
    if (client == 0 || !IsClientInGame(client))
        return Plugin_Handled;

    if (!g_bDBReady || g_hDB == null)
    {
        PrintToChat(client, " \x04[TopWeapon]\x01 La base de datos todavia no esta lista.");
        return Plugin_Handled;
    }

    OpenMainMenu(client);
    return Plugin_Handled;
}

void OpenMainMenu(int client)
{
    g_iMenuMode[client] = MENU_MODE_NONE;
    g_sSelectedWeapon[client][0] = '\0';

    Menu menu = new Menu(MenuHandler_Main);
    menu.SetTitle("Nuke Nation - Top Armas & ACE");
    menu.AddItem("online", "Top de arma de jugadores conectados");
    menu.AddItem("offline", "Top de arma de jugadores desconectados");
    menu.AddItem("my_weapons", "Top de mis armas");
    menu.AddItem("aces", "Top de ACEs (5 bajas seguidas)");
    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_Main(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[32];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        if (StrEqual(sInfo, "online"))
        {
            g_iMenuMode[param1] = MENU_MODE_ONLINE;
            QueryWeaponList(param1, MENU_MODE_ONLINE);
        }
        else if (StrEqual(sInfo, "offline"))
        {
            g_iMenuMode[param1] = MENU_MODE_OFFLINE;
            QueryWeaponList(param1, MENU_MODE_OFFLINE);
        }
        else if (StrEqual(sInfo, "my_weapons"))
        {
            g_iMenuMode[param1] = MENU_MODE_MY_WEAPONS;
            QueryMyWeapons(param1);
        }
        else if (StrEqual(sInfo, "aces"))
        {
            QueryTopAces(param1);
        }
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }
    return 0;
}

// ============================================================================
// 1 y 2. LISTA DE ARMAS (CONECTADOS vs DESCONECTADOS)
// ============================================================================

void QueryWeaponList(int client, int mode)
{
    char sInClause[MAXPLAYERS * 40];
    bool hasOnline = BuildOnlineSteamIDsClause(sInClause, sizeof(sInClause));

    char sQuery[6144];

    if (mode == MENU_MODE_ONLINE)
    {
        if (!hasOnline)
        {
            PrintToChat(client, " \x04[TopWeapon]\x01 No hay jugadores validados conectados.");
            OpenMainMenu(client);
            return;
        }

        Format(sQuery, sizeof(sQuery),
            "SELECT w.`weapon`, SUM(w.`kills`) AS total_kills, " ...
            "(SELECT w2.`name` FROM `nn_topweapon_kills` w2 WHERE w2.`weapon` = w.`weapon` AND w2.`steamid` IN (%s) ORDER BY w2.`kills` DESC, w2.`last_updated` ASC LIMIT 1) AS leader_name, " ...
            "MAX(w.`kills`) AS leader_kills " ...
            "FROM `nn_topweapon_kills` w " ...
            "WHERE w.`steamid` IN (%s) " ...
            "GROUP BY w.`weapon` " ...
            "ORDER BY total_kills DESC;",
            sInClause, sInClause
        );
    }
    else // MENU_MODE_OFFLINE (estrictamente jugadores desconectados)
    {
        if (hasOnline)
        {
            Format(sQuery, sizeof(sQuery),
                "SELECT w.`weapon`, SUM(w.`kills`) AS total_kills, " ...
                "(SELECT w2.`name` FROM `nn_topweapon_kills` w2 WHERE w2.`weapon` = w.`weapon` AND w2.`steamid` NOT IN (%s) ORDER BY w2.`kills` DESC, w2.`last_updated` ASC LIMIT 1) AS leader_name, " ...
                "MAX(w.`kills`) AS leader_kills " ...
                "FROM `nn_topweapon_kills` w " ...
                "WHERE w.`steamid` NOT IN (%s) " ...
                "GROUP BY w.`weapon` " ...
                "ORDER BY total_kills DESC;",
                sInClause, sInClause
            );
        }
        else
        {
            Format(sQuery, sizeof(sQuery),
                "SELECT w.`weapon`, SUM(w.`kills`) AS total_kills, " ...
                "(SELECT w2.`name` FROM `nn_topweapon_kills` w2 WHERE w2.`weapon` = w.`weapon` ORDER BY w2.`kills` DESC, w2.`last_updated` ASC LIMIT 1) AS leader_name, " ...
                "MAX(w.`kills`) AS leader_kills " ...
                "FROM `nn_topweapon_kills` w " ...
                "GROUP BY w.`weapon` " ...
                "ORDER BY total_kills DESC;"
            );
        }
    }

    g_hDB.Query(SQL_OnWeaponListLoaded, sQuery, GetClientUserId(client));
}

public void SQL_OnWeaponListLoaded(Database db, DBResultSet results, const char[] error, int userid)
{
    int client = GetClientOfUserId(userid);
    if (client == 0 || !IsClientInGame(client))
        return;

    if (results == null)
    {
        LogError("[TopWeapon] Error en SQL_OnWeaponListLoaded: %s", error);
        PrintToChat(client, " \x04[TopWeapon]\x01 Error al consultar la base de datos.");
        return;
    }

    int mode = g_iMenuMode[client];

    if (results.RowCount == 0)
    {
        PrintToChat(client, " \x04[TopWeapon]\x01 No hay registros de armas para esta categoria todavia.");
        OpenMainMenu(client);
        return;
    }

    Menu menu = new Menu(MenuHandler_WeaponSelect);
    menu.SetTitle(mode == MENU_MODE_ONLINE ? "Armas - Jugadores Conectados" : "Armas - Jugadores Desconectados");
    menu.ExitBackButton = true;

    char sWeapon[32], sPrettyName[48], sLeader[64], sDisplay[128];
    while (results.FetchRow())
    {
        results.FetchString(0, sWeapon, sizeof(sWeapon));
        int totalKills = results.FetchInt(1);
        results.FetchString(2, sLeader, sizeof(sLeader));
        int leaderKills = results.FetchInt(3);

        FormatWeaponName(sWeapon, sPrettyName, sizeof(sPrettyName));
        Format(sDisplay, sizeof(sDisplay), "%s (%d) | Top: %s (%d)", sPrettyName, totalKills, sLeader, leaderKills);

        menu.AddItem(sWeapon, sDisplay);
    }

    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_WeaponSelect(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sWeapon[32];
        menu.GetItem(param2, sWeapon, sizeof(sWeapon));
        strcopy(g_sSelectedWeapon[param1], sizeof(g_sSelectedWeapon[]), sWeapon);

        QueryTopPlayersForWeapon(param1, sWeapon, g_iMenuMode[param1]);
    }
    else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
    {
        OpenMainMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }
    return 0;
}

void QueryTopPlayersForWeapon(int client, const char[] weapon, int mode)
{
    char sEscapedWeapon[65];
    g_hDB.Escape(weapon, sEscapedWeapon, sizeof(sEscapedWeapon));

    char sInClause[MAXPLAYERS * 40];
    bool hasOnline = BuildOnlineSteamIDsClause(sInClause, sizeof(sInClause));

    char sQuery[4096];

    if (mode == MENU_MODE_ONLINE)
    {
        if (!hasOnline)
        {
            OpenMainMenu(client);
            return;
        }

        Format(sQuery, sizeof(sQuery),
            "SELECT `name`, `kills` FROM `nn_topweapon_kills` " ...
            "WHERE `weapon` = '%s' AND `steamid` IN (%s) " ...
            "ORDER BY `kills` DESC, `last_updated` ASC LIMIT 20;",
            sEscapedWeapon, sInClause
        );
    }
    else if (mode == MENU_MODE_OFFLINE && hasOnline)
    {
        Format(sQuery, sizeof(sQuery),
            "SELECT `name`, `kills` FROM `nn_topweapon_kills` " ...
            "WHERE `weapon` = '%s' AND `steamid` NOT IN (%s) " ...
            "ORDER BY `kills` DESC, `last_updated` ASC LIMIT 20;",
            sEscapedWeapon, sInClause
        );
    }
    else
    {
        // Global (usado si entras desde "Mis armas" o si no hay nadie mas online)
        Format(sQuery, sizeof(sQuery),
            "SELECT `name`, `kills` FROM `nn_topweapon_kills` " ...
            "WHERE `weapon` = '%s' " ...
            "ORDER BY `kills` DESC, `last_updated` ASC LIMIT 20;",
            sEscapedWeapon
        );
    }

    g_hDB.Query(SQL_OnTopPlayersLoaded, sQuery, GetClientUserId(client));
}

public void SQL_OnTopPlayersLoaded(Database db, DBResultSet results, const char[] error, int userid)
{
    int client = GetClientOfUserId(userid);
    if (client == 0 || !IsClientInGame(client))
        return;

    if (results == null)
    {
        LogError("[TopWeapon] Error en SQL_OnTopPlayersLoaded: %s", error);
        return;
    }

    int mode = g_iMenuMode[client];
    char sPrettyName[48], sTitle[96];
    FormatWeaponName(g_sSelectedWeapon[client], sPrettyName, sizeof(sPrettyName));

    if (mode == MENU_MODE_ONLINE)
        Format(sTitle, sizeof(sTitle), "Top %s (Conectados)", sPrettyName);
    else if (mode == MENU_MODE_OFFLINE)
        Format(sTitle, sizeof(sTitle), "Top %s (Desconectados)", sPrettyName);
    else
        Format(sTitle, sizeof(sTitle), "Top %s (Global)", sPrettyName);

    Menu menu = new Menu(MenuHandler_WeaponRanking);
    menu.SetTitle(sTitle);
    menu.ExitBackButton = true;

    int pos = 1;
    char sName[64], sLine[128];
    while (results.FetchRow())
    {
        results.FetchString(0, sName, sizeof(sName));
        int kills = results.FetchInt(1);

        Format(sLine, sizeof(sLine), "#%d %s - %d kills", pos, sName, kills);
        menu.AddItem("", sLine, ITEMDRAW_DISABLED);
        pos++;
    }

    if (pos == 1)
    {
        menu.AddItem("", "Sin registros para esta arma", ITEMDRAW_DISABLED);
    }

    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_WeaponRanking(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
    {
        int mode = g_iMenuMode[param1];
        if (mode == MENU_MODE_ONLINE || mode == MENU_MODE_OFFLINE)
        {
            QueryWeaponList(param1, mode);
        }
        else if (mode == MENU_MODE_MY_WEAPONS)
        {
            QueryMyWeapons(param1);
        }
        else
        {
            OpenMainMenu(param1);
        }
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }
    return 0;
}

// ============================================================================
// 3. TOP DE MIS ARMAS
// ============================================================================

void QueryMyWeapons(int client)
{
    char sSteamID[32];
    if (!GetClientAuthId(client, AuthId_Steam2, sSteamID, sizeof(sSteamID)))
        return;

    char sQuery[512];
    Format(sQuery, sizeof(sQuery),
        "SELECT `weapon`, `kills`, " ...
        "IFNULL((SELECT `aces` FROM `nn_topweapon_aces` WHERE `steamid` = '%s'), 0) AS my_aces " ...
        "FROM `nn_topweapon_kills` " ...
        "WHERE `steamid` = '%s' " ...
        "ORDER BY `kills` DESC;",
        sSteamID, sSteamID
    );

    g_hDB.Query(SQL_OnMyWeaponsLoaded, sQuery, GetClientUserId(client));
}

public void SQL_OnMyWeaponsLoaded(Database db, DBResultSet results, const char[] error, int userid)
{
    int client = GetClientOfUserId(userid);
    if (client == 0 || !IsClientInGame(client))
        return;

    if (results == null)
    {
        LogError("[TopWeapon] Error en SQL_OnMyWeaponsLoaded: %s", error);
        return;
    }

    if (results.RowCount == 0)
    {
        PrintToChat(client, " \x04[TopWeapon]\x01 Todavia no tenes bajas registradas.");
        OpenMainMenu(client);
        return;
    }

    Menu menu = new Menu(MenuHandler_MyWeaponsSelect);
    menu.ExitBackButton = true;

    int myAces = 0;
    int totalKills = 0;
    char sWeapon[32], sPrettyName[48], sLine[96];

    while (results.FetchRow())
    {
        results.FetchString(0, sWeapon, sizeof(sWeapon));
        int kills = results.FetchInt(1);
        myAces = results.FetchInt(2);
        totalKills += kills;

        FormatWeaponName(sWeapon, sPrettyName, sizeof(sPrettyName));
        Format(sLine, sizeof(sLine), "%s: %d kills", sPrettyName, kills);
        menu.AddItem(sWeapon, sLine);
    }

    char sTitle[128];
    Format(sTitle, sizeof(sTitle), "Mis Armas | Kills: %d | ACEs: %d\n(Selecciona para ver Top Global)", totalKills, myAces);
    menu.SetTitle(sTitle);

    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_MyWeaponsSelect(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sWeapon[32];
        menu.GetItem(param2, sWeapon, sizeof(sWeapon));
        strcopy(g_sSelectedWeapon[param1], sizeof(g_sSelectedWeapon[]), sWeapon);

        QueryTopPlayersForWeapon(param1, sWeapon, MENU_MODE_MY_WEAPONS);
    }
    else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
    {
        OpenMainMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }
    return 0;
}

// ============================================================================
// 4. TOP DE ACES
// ============================================================================

void QueryTopAces(int client)
{
    char sQuery[256];
    Format(sQuery, sizeof(sQuery),
        "SELECT `name`, `aces` FROM `nn_topweapon_aces` WHERE `aces` > 0 ORDER BY `aces` DESC LIMIT 20;"
    );

    g_hDB.Query(SQL_OnTopAcesLoaded, sQuery, GetClientUserId(client));
}

public void SQL_OnTopAcesLoaded(Database db, DBResultSet results, const char[] error, int userid)
{
    int client = GetClientOfUserId(userid);
    if (client == 0 || !IsClientInGame(client))
        return;

    if (results == null)
    {
        LogError("[TopWeapon] Error en SQL_OnTopAcesLoaded: %s", error);
        return;
    }

    Menu menu = new Menu(MenuHandler_SimpleBack);
    menu.SetTitle("Top ACEs (5 bajas seguidas)");
    menu.ExitBackButton = true;

    int pos = 1;
    char sName[64], sLine[128];
    while (results.FetchRow())
    {
        results.FetchString(0, sName, sizeof(sName));
        int aces = results.FetchInt(1);

        Format(sLine, sizeof(sLine), "#%d %s - %d ACE%s", pos, sName, aces, (aces == 1) ? "" : "s");
        menu.AddItem("", sLine, ITEMDRAW_DISABLED);
        pos++;
    }

    if (pos == 1)
    {
        menu.AddItem("", "Nadie hizo un ACE todavia", ITEMDRAW_DISABLED);
    }

    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_SimpleBack(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
    {
        OpenMainMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }
    return 0;
}

// ============================================================================
// UTILIDADES
// ============================================================================

int GetRealPlayerCount()
{
    int count = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i))
        {
            count++;
        }
    }
    return count;
}

bool BuildOnlineSteamIDsClause(char[] buffer, int maxlen)
{
    buffer[0] = '\0';
    char sSteamID[32], sQuoted[40];
    int count = 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i) && IsClientAuthorized(i))
        {
            if (GetClientAuthId(i, AuthId_Steam2, sSteamID, sizeof(sSteamID)))
            {
                Format(sQuoted, sizeof(sQuoted), "%s'%s'", (count > 0) ? "," : "", sSteamID);
                StrCat(buffer, maxlen, sQuoted);
                count++;
            }
        }
    }
    return (count > 0);
}

bool IsValidTrackableWeapon(const char[] weapon)
{
    if (StrEqual(weapon, "world", false) ||
        StrEqual(weapon, "worldspawn", false) ||
        StrEqual(weapon, "trigger_hurt", false) ||
        StrEqual(weapon, "env_explosion", false) ||
        StrEqual(weapon, "prop_physics", false) ||
        StrEqual(weapon, "player", false))
    {
        return false;
    }
    return true;
}

void FormatWeaponName(const char[] raw, char[] out, int maxlen)
{
    // Rifles
    if (StrEqual(raw, "ak47", false)) strcopy(out, maxlen, "AK-47");
    else if (StrEqual(raw, "m4a1", false)) strcopy(out, maxlen, "M4A1");
    else if (StrEqual(raw, "galil", false)) strcopy(out, maxlen, "Galil");
    else if (StrEqual(raw, "famas", false)) strcopy(out, maxlen, "FAMAS");
    else if (StrEqual(raw, "sg552", false)) strcopy(out, maxlen, "SG 552");
    else if (StrEqual(raw, "aug", false)) strcopy(out, maxlen, "AUG");

    // Francotiradores
    else if (StrEqual(raw, "awp", false)) strcopy(out, maxlen, "AWP");
    else if (StrEqual(raw, "scout", false)) strcopy(out, maxlen, "Scout");
    else if (StrEqual(raw, "g3sg1", false)) strcopy(out, maxlen, "G3SG1");
    else if (StrEqual(raw, "sg550", false)) strcopy(out, maxlen, "SG 550");

    // Pistolas
    else if (StrEqual(raw, "deagle", false)) strcopy(out, maxlen, "Desert Eagle");
    else if (StrEqual(raw, "usp", false)) strcopy(out, maxlen, "USP");
    else if (StrEqual(raw, "glock", false)) strcopy(out, maxlen, "Glock-18");
    else if (StrEqual(raw, "p228", false)) strcopy(out, maxlen, "P228");
    else if (StrEqual(raw, "elite", false)) strcopy(out, maxlen, "Dual Berettas");
    else if (StrEqual(raw, "fiveseven", false)) strcopy(out, maxlen, "Five-SeveN");

    // Subfusiles (SMG)
    else if (StrEqual(raw, "mp5navy", false)) strcopy(out, maxlen, "MP5");
    else if (StrEqual(raw, "p90", false)) strcopy(out, maxlen, "P90");
    else if (StrEqual(raw, "ump45", false)) strcopy(out, maxlen, "UMP-45");
    else if (StrEqual(raw, "mac10", false)) strcopy(out, maxlen, "MAC-10");
    else if (StrEqual(raw, "tmp", false)) strcopy(out, maxlen, "TMP");

    // Pesadas
    else if (StrEqual(raw, "m3", false)) strcopy(out, maxlen, "Escopeta M3");
    else if (StrEqual(raw, "xm1014", false)) strcopy(out, maxlen, "XM1014");
    else if (StrEqual(raw, "m249", false)) strcopy(out, maxlen, "M249");

    // Cuchillo y Granadas
    else if (StrEqual(raw, "knife", false)) strcopy(out, maxlen, "Cuchillo");
    else if (StrEqual(raw, "hegrenade", false)) strcopy(out, maxlen, "Granada HE");
    else if (StrEqual(raw, "flashbang", false)) strcopy(out, maxlen, "Flashbang (Impacto)");
    else if (StrEqual(raw, "smokegrenade", false)) strcopy(out, maxlen, "Humo (Impacto)");

    else
    {
        strcopy(out, maxlen, raw);
        out[0] = CharToUpper(out[0]);
    }
}