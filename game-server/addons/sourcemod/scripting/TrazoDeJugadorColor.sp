#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

#define PLUGIN_VERSION "1.1.0"

public Plugin myinfo = {
    name = "[VIP] PlayerTrails",
    author = "R1KO, adaptado por Botsi para Nuke Nation",
    description = "Aplica estelas personalizables a jugadores VIP (Elite y Mítico) mientras corren, con persistencia total",
    version = PLUGIN_VERSION,
    url = ""
};

int g_iClientColor[MAXPLAYERS + 1][4];
char g_sSavedColor[MAXPLAYERS + 1][64];
int g_iClientItem[MAXPLAYERS + 1];

bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bSavedTrailsEnabled[MAXPLAYERS + 1];
bool g_bTrailsEnabled[MAXPLAYERS + 1];
int g_iClientTrail[MAXPLAYERS + 1];

float g_fLife;
int g_iStartWidth;
int g_iEndWidth;
bool g_bHide;
float g_fPosition[3];
char g_sMaterial[PLATFORM_MAX_PATH];

Menu g_hColorsMenu = null;
Handle g_hCookie = null;
Handle g_hCookieEnabled = null;

public void OnPluginStart() {
    g_hCookieEnabled = NNP_Reg("playertrails_enabled", "Estado de las estelas de jugador", CookieAccess_Protected);
    g_hCookie = NNP_Reg("playertrails_color", "Color de las estelas de jugador", CookieAccess_Protected);

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MENU_ACTIONS_ALL);
    g_hColorsMenu.ExitBackButton = true;

    RegConsoleCmd("EstelaDeColores", Command_PlayerTrails, "Abre el menú de estelas de jugador (VIP Elite o Mítico)");

    HookEvent("player_team", Event_PlayerTeam);
    HookEvent("player_death", Event_PlayerDeath);
    HookEvent("player_spawn", Event_PlayerSpawn);

    LoadColorsMenu();

    // Soporte para recarga en caliente (sm plugins reload)
    for (int i = 1; i <= MaxClients; i++) {
        ResetClientVars(i);
        if (IsClientInGame(i) && !IsFakeClient(i) && NNP_IsReady(i)) {
            NNP_OnClientLoaded(i);
        }
    }
}

public void OnPluginEnd() {
    for (int i = 1; i <= MaxClients; i++) {
        UTIL_KillTrail(i);
        ResetClientVars(i);
    }
}

public void OnMapStart() {
    for (int i = 1; i <= MaxClients; i++) {
        g_iClientTrail[i] = -1;
    }

    LoadColorsMenu();
}

void LoadColorsMenu() {
    char sBuffer[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, sBuffer, sizeof(sBuffer), "data/vip/modules/player_trails.ini");
    if (!FileExists(sBuffer)) {
        SetFailState("[VIP PlayerTrails] Archivo '%s' no encontrado", sBuffer);
    }

    KeyValues hKeyValues = new KeyValues("PlayerTrails");
    if (!hKeyValues.ImportFromFile(sBuffer)) {
        delete hKeyValues;
        SetFailState("[VIP PlayerTrails] No se pudo parsear el archivo '%s'", sBuffer);
    }

    g_bHide = (hKeyValues.GetNum("Hide_Opposite_Team", 0) != 0);
    g_fLife = hKeyValues.GetFloat("Life", 1.5);
    g_iStartWidth = hKeyValues.GetNum("StartWidth", 6);
    g_iEndWidth = hKeyValues.GetNum("EndWidth", 2);

    float defaultPosition[3] = {0.0, 0.0, 5.0};
    hKeyValues.GetVector("Position", g_fPosition, defaultPosition);

    hKeyValues.GetString("Material", g_sMaterial, sizeof(g_sMaterial), "materials/sprites/glow.vmt");
    if (FileExists(g_sMaterial, true)) {
        PrecacheModel(g_sMaterial, true);
        AddFileToDownloadsTable(g_sMaterial);

        char sVtf[PLATFORM_MAX_PATH];
        strcopy(sVtf, sizeof(sVtf), g_sMaterial);
        ReplaceString(sVtf, sizeof(sVtf), ".vmt", ".vtf", false);
        if (FileExists(sVtf, true)) {
            AddFileToDownloadsTable(sVtf);
        }
    } else {
        delete hKeyValues;
        SetFailState("[VIP PlayerTrails] Material '%s' no encontrado", g_sMaterial);
    }

    hKeyValues.Rewind();
    int itemCount = 0;
    g_hColorsMenu.RemoveAllItems();
    g_hColorsMenu.AddItem("toggle_trails", "Activar/Desactivar estelas");
    itemCount++;

    if (hKeyValues.JumpToKey("Colors", false) && hKeyValues.GotoFirstSubKey(false)) {
        char sColor[64], sName[64];
        do {
            hKeyValues.GetSectionName(sName, sizeof(sName));
            hKeyValues.GetString(NULL_STRING, sColor, sizeof(sColor));
            g_hColorsMenu.AddItem(sColor, sName);
            itemCount++;
        } while (hKeyValues.GotoNextKey(false));
    }

    if (itemCount <= 1) {
        g_hColorsMenu.AddItem("", "No hay colores disponibles", ITEMDRAW_DISABLED);
    }

    delete hKeyValues;
}

void ResetClientVars(int client) {
    g_bCookiesReady[client] = false;
    g_bSavedTrailsEnabled[client] = false;
    g_bTrailsEnabled[client] = false;
    g_iClientItem[client] = -1;
    g_iClientTrail[client] = -1;
    g_sSavedColor[client][0] = '\0';
    for (int i = 0; i < 4; i++) {
        g_iClientColor[client][i] = 0;
    }
}

bool IsAllowedVIP(int client) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return false;
    }

    if (!VIP_IsClientVIP(client)) {
        return false;
    }

    char group[64];
    VIP_GetClientGroup(client, group, sizeof(group));

    return (StrEqual(group, "Elite", false) || StrEqual(group, "Mítico", false) || StrEqual(group, "Mitico", false));
}

void AplicarEstadoVIP(int client) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    if (!g_bCookiesReady[client]) {
        return;
    }

    if (!IsAllowedVIP(client)) {
        g_bTrailsEnabled[client] = false;
        g_iClientItem[client] = -1;
        UTIL_KillTrail(client);
        return;
    }

    g_bTrailsEnabled[client] = g_bSavedTrailsEnabled[client];

    if (g_sSavedColor[client][0] != '\0' && g_hColorsMenu.ItemCount > 1) {
        g_iClientItem[client] = UTIL_GetItemIndex(g_sSavedColor[client]);
        if (g_iClientItem[client] != -1) {
            UTIL_LoadColor(client, g_sSavedColor[client]);
        } else {
            AssignDefaultColor(client);
        }
    } else if (g_hColorsMenu.ItemCount > 1) {
        AssignDefaultColor(client);
    }

    if (g_bTrailsEnabled[client]) {
        if (GetClientTeam(client) >= 2 && IsPlayerAlive(client)) {
            UTIL_CreateTrail(client);
        }
    } else {
        UTIL_KillTrail(client);
    }
}

public void VIP_OnClientLoaded(int client, bool isVIP, const char[] group) {
    if (client <= 0 || client > MaxClients || IsFakeClient(client)) {
        return;
    }

    AplicarEstadoVIP(client);
}

public void OnClientPutInServer(int client) {
    if (client <= 0 || client > MaxClients || IsFakeClient(client)) {
        return;
    }

    ResetClientVars(client);

    if (NNP_IsReady(client)) {
        NNP_OnClientLoaded(client);
    }
}

public void NNP_OnClientLoaded(int client) {
    if (client <= 0 || client > MaxClients || IsFakeClient(client)) {
        return;
    }

    char sEnabled[8];
    NNP_Get(client, g_hCookieEnabled, sEnabled, sizeof(sEnabled));
    g_bSavedTrailsEnabled[client] = (sEnabled[0] != '\0' && StringToInt(sEnabled) == 1);

    NNP_Get(client, g_hCookie, g_sSavedColor[client], sizeof(g_sSavedColor[]));

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        UTIL_KillTrail(client);
        ResetClientVars(client);
    }
}

void AssignDefaultColor(int client) {
    if (g_hColorsMenu.ItemCount > 1) {
        char sInfo[64];
        g_hColorsMenu.GetItem(1, sInfo, sizeof(sInfo));
        if (sInfo[0] != '\0') {
            g_iClientItem[client] = 1;
            strcopy(g_sSavedColor[client], sizeof(g_sSavedColor[]), sInfo);
            UTIL_LoadColor(client, sInfo);
            NNP_Set(client, g_hCookie, sInfo);
        }
    }
}

public Action Command_PlayerTrails(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP] No tienes permisos VIP Elite ni Mítico para usar este comando.");
        return Plugin_Handled;
    }

    if (g_hColorsMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP] No hay colores de estelas disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hColorsMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ColorsMenu(Menu menu, MenuAction action, int client, int item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Estelas de Jugador\nEstado: %s", g_bTrailsEnabled[client] ? "Activo" : "Inactivo");
            menu.SetTitle(sBuffer);
        }
        case MenuAction_Cancel: {
            if (item == MenuCancel_ExitBack) {
                FakeClientCommand(client, "sm_vip");
            }
        }
        case MenuAction_Select: {
            char sInfo[64], sColorName[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sColorName, sizeof(sColorName));

            if (StrEqual(sInfo, "toggle_trails")) {
                g_bTrailsEnabled[client] = !g_bTrailsEnabled[client];
                g_bSavedTrailsEnabled[client] = g_bTrailsEnabled[client];
                NNP_Set(client, g_hCookieEnabled, g_bTrailsEnabled[client] ? "1" : "0");
                PrintToChat(client, "\x03Estelas de jugador %s", g_bTrailsEnabled[client] ? "activadas" : "desactivadas");

                if (g_bTrailsEnabled[client] && GetClientTeam(client) >= 2 && IsPlayerAlive(client)) {
                    UTIL_CreateTrail(client);
                } else {
                    UTIL_KillTrail(client);
                }
                g_hColorsMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
            } else if (sInfo[0] != '\0') {
                g_iClientItem[client] = item;
                strcopy(g_sSavedColor[client], sizeof(g_sSavedColor[]), sInfo);
                for (int i = 0; i < 4; i++) {
                    g_iClientColor[client][i] = 0;
                }
                UTIL_LoadColor(client, sInfo);
                NNP_Set(client, g_hCookie, sInfo);
                PrintToChat(client, "\x03Has cambiado el color de la estela a \x04%s", sColorName);

                if (g_bTrailsEnabled[client] && GetClientTeam(client) >= 2 && IsPlayerAlive(client)) {
                    UTIL_CreateTrail(client);
                }
                g_hColorsMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
            } else {
                PrintToChat(client, "[VIP] Error: Clave de color vacía.");
            }
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_trails")) {
                Format(sDisplay, sizeof(sDisplay), "%s estelas", g_bTrailsEnabled[client] ? "Desactivar" : "Activar");
                return RedrawMenuItem(sDisplay);
            } else if (g_iClientItem[client] == item) {
                Format(sDisplay, sizeof(sDisplay), "%s [✔]", sDisplay);
                return RedrawMenuItem(sDisplay);
            }
        }
    }
    return 0;
}

void UTIL_KillTrail(int client) {
    if (client <= 0 || client > MaxClients) {
        return;
    }

    if (g_iClientTrail[client] > MaxClients && IsValidEdict(g_iClientTrail[client])) {
        if (g_bHide) {
            SDKUnhook(g_iClientTrail[client], SDKHook_SetTransmit, Hook_TrailSetTransmit);
        }
        AcceptEntityInput(g_iClientTrail[client], "Kill");
    }
    g_iClientTrail[client] = -1;
}

void UTIL_LoadColor(int client, const char[] sInfo) {
    if (StrEqual(sInfo, "randomcolor", false)) {
        g_iClientColor[client][3] = -2;
    } else if (StrEqual(sInfo, "teamcolor", false)) {
        g_iClientColor[client][3] = -1;
        GetClientTeamColor(client, GetClientTeam(client));
    } else {
        UTIL_GetRGBAFromString(sInfo, g_iClientColor[client]);
        if (g_iClientColor[client][3] > 150) {
            g_iClientColor[client][3] = 150;
        }
    }
}

void UTIL_GetRGBAFromString(const char[] sBuffer, int iColor[4]) {
    char sBuffers[4][8];
    int count = ExplodeString(sBuffer, " ", sBuffers, sizeof(sBuffers), sizeof(sBuffers[]));
    for (int i = 0; i < 4; i++) {
        iColor[i] = (i < count) ? StringToInt(sBuffers[i]) : (i == 3 ? 150 : 0);
    }
}

int UTIL_GetItemIndex(const char[] sInfo) {
    char sItemInfo[64];
    int iSize = g_hColorsMenu.ItemCount;
    for (int i = 1; i < iSize; i++) {
        g_hColorsMenu.GetItem(i, sItemInfo, sizeof(sItemInfo));
        if (StrEqual(sInfo, sItemInfo, false)) {
            return i;
        }
    }
    return -1;
}

public void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    int team = event.GetInt("team");
    if (team < 2) {
        UTIL_KillTrail(client);
        return;
    }

    if (g_iClientColor[client][3] == -1) {
        GetClientTeamColor(client, team);
        if (g_bCookiesReady[client] && g_bTrailsEnabled[client] && IsAllowedVIP(client) && IsPlayerAlive(client)) {
            UTIL_CreateTrail(client);
        }
    }
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && client <= MaxClients) {
        UTIL_KillTrail(client);
    }
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast) {
    int userid = event.GetInt("userid");
    int client = GetClientOfUserId(userid);
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    UTIL_KillTrail(client);

    if (!g_bCookiesReady[client] || !g_bTrailsEnabled[client] || !IsAllowedVIP(client)) {
        return;
    }

    RequestFrame(Frame_CreateTrailOnSpawn, userid);
}

public void Frame_CreateTrailOnSpawn(int userid) {
    int client = GetClientOfUserId(userid);
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    if (!g_bCookiesReady[client] || !g_bTrailsEnabled[client] || !IsAllowedVIP(client)) {
        return;
    }

    if (GetClientTeam(client) < 2 || !IsPlayerAlive(client)) {
        return;
    }

    if (g_iClientItem[client] == -1 && g_hColorsMenu.ItemCount > 1) {
        AssignDefaultColor(client);
    }

    UTIL_CreateTrail(client);
}

void GetClientTeamColor(int client, int team) {
    if (team > 1) {
        g_iClientColor[client][1] = 25;
        g_iClientColor[client][3] = 100;
        switch (team) {
            case 2: {
                g_iClientColor[client][0] = 200;
                g_iClientColor[client][2] = 25;
            }
            case 3: {
                g_iClientColor[client][0] = 25;
                g_iClientColor[client][2] = 200;
            }
        }
    } else {
        g_iClientColor[client][0] = 255;
        g_iClientColor[client][1] = 255;
        g_iClientColor[client][2] = 255;
        g_iClientColor[client][3] = 100;
    }
}

void UTIL_CreateTrail(int client) {
    UTIL_KillTrail(client);

    int trail = CreateEntityByName("env_spritetrail");
    if (trail == -1) {
        g_iClientTrail[client] = -1;
        return;
    }

    char sBuffer[64];
    float fOrigin[3], fAngles[3], fForward[3], fRight[3], fUp[3];
    GetClientAbsOrigin(client, fOrigin);
    GetClientAbsAngles(client, fAngles);
    GetAngleVectors(fAngles, fForward, fRight, fUp);

    fOrigin[0] += fRight[0] * g_fPosition[0] + fForward[0] * g_fPosition[1] + fUp[0] * g_fPosition[2];
    fOrigin[1] += fRight[1] * g_fPosition[0] + fForward[1] * g_fPosition[1] + fUp[1] * g_fPosition[2];
    fOrigin[2] += fRight[2] * g_fPosition[0] + fForward[2] * g_fPosition[1] + fUp[2] * g_fPosition[2];

    DispatchKeyValue(trail, "spritename", g_sMaterial);
    IntToString(g_iStartWidth, sBuffer, sizeof(sBuffer));
    DispatchKeyValue(trail, "startwidth", sBuffer);
    IntToString(g_iEndWidth, sBuffer, sizeof(sBuffer));
    DispatchKeyValue(trail, "endwidth", sBuffer);
    DispatchKeyValueFloat(trail, "lifetime", g_fLife);
    DispatchKeyValue(trail, "renderamt", "255");

    if (g_iClientColor[client][3] == -2) {
        FormatEx(sBuffer, sizeof(sBuffer), "%d %d %d", GetRandomInt(0, 255), GetRandomInt(0, 255), GetRandomInt(0, 255));
    } else {
        FormatEx(sBuffer, sizeof(sBuffer), "%d %d %d", g_iClientColor[client][0], g_iClientColor[client][1], g_iClientColor[client][2]);
    }
    DispatchKeyValue(trail, "rendercolor", sBuffer);
    DispatchKeyValue(trail, "rendermode", "1");

    FormatEx(sBuffer, sizeof(sBuffer), "vip_trails_%d", trail);
    DispatchKeyValue(trail, "targetname", sBuffer);

    if (!DispatchSpawn(trail)) {
        g_iClientTrail[client] = -1;
        return;
    }

    TeleportEntity(trail, fOrigin, NULL_VECTOR, NULL_VECTOR);
    SetVariantString("!activator");
    if (!AcceptEntityInput(trail, "SetParent", client)) {
        AcceptEntityInput(trail, "Kill");
        g_iClientTrail[client] = -1;
        return;
    }

    SetEntPropFloat(trail, Prop_Send, "m_flTextureRes", 0.05);
    SetEntPropEnt(trail, Prop_Send, "m_hOwnerEntity", client);

    g_iClientTrail[client] = trail;

    if (g_bHide) {
        SDKHook(trail, SDKHook_SetTransmit, Hook_TrailSetTransmit);
    }
}

public Action Hook_TrailSetTransmit(int entity, int client) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client)) {
        return Plugin_Handled;
    }

    if (g_iClientTrail[client] == entity) {
        return Plugin_Continue;
    }

    int iOwner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
    if (iOwner <= 0 || iOwner > MaxClients || !IsClientInGame(iOwner)) {
        return Plugin_Handled;
    }

    int ownerTeam = GetClientTeam(iOwner);
    int clientTeam = GetClientTeam(client);

    if (clientTeam == ownerTeam && ownerTeam >= 2) {
        return Plugin_Continue;
    }

    return Plugin_Handled;
}