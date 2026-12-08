#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

#define PLUGIN_VERSION "1.4.0"

public Plugin myinfo = {
    name = "[VIP] NEON",
    author = "R1KO & Pheonix, adaptado por Botsi para Nuke Nation",
    description = "Aplica un efecto de neón personalizable a jugadores VIP Elite o Mítico con persistencia",
    version = PLUGIN_VERSION,
    url = ""
};

int g_iClientColor[MAXPLAYERS + 1][4];
char g_sClientColor[MAXPLAYERS + 1][64];
int g_iNeonRef[MAXPLAYERS + 1];
int g_iClientItem[MAXPLAYERS + 1];
bool g_bHide;
bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bNeonEnabled[MAXPLAYERS + 1];
bool g_bSavedNeonEnabled[MAXPLAYERS + 1];   // lo guardado (no se pierde si el VIP carga después)

KeyValues g_hKeyValues = null;
Menu g_hColorsMenu = null;
Handle g_hCookie = null;
Handle g_hCookieEnabled = null;

public void OnPluginStart() {
    g_hCookie = NNP_Reg("VIP_Neon_Color", "Color del neón VIP", CookieAccess_Protected);
    g_hCookieEnabled = NNP_Reg("VIP_Neon_Enabled", "Estado del neón VIP (activo/inactivo)", CookieAccess_Protected);

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MenuAction_Select | MenuAction_Display | MenuAction_Cancel | MenuAction_DisplayItem);
    g_hColorsMenu.ExitBackButton = true;
    g_hColorsMenu.SetTitle("Menú de Neón VIP");

    HookEvent("player_death", Event_PlayerDeath);
    HookEvent("player_team", Event_PlayerDeath);
    HookEvent("player_spawn", Event_PlayerSpawn);
    HookEvent("round_start", Event_RoundStart);

    RegConsoleCmd("Neon", Command_Neon, "Abre el menú de colores de neón (VIP Elite o Mítico)");

    LoadNeonConfig();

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
        if (IsClientInGame(i)) {
            RemoveNeon(i);
        }
    }
}

public void OnMapStart() {
    LoadNeonConfig();
}

void LoadNeonConfig() {
    if (g_hColorsMenu == null) {
        return;
    }

    g_hColorsMenu.RemoveAllItems();
    g_hColorsMenu.AddItem("toggle_neon", "Activar/Desactivar neón");

    if (g_hKeyValues != null) {
        delete g_hKeyValues;
    }

    g_hKeyValues = new KeyValues("Neon_Colors");
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "data/vip/modules/neon_colors.ini");

    if (!FileExists(path)) {
        SetFailState("[VIP NEON] Error: Archivo '%s' no encontrado", path);
    }
    if (!g_hKeyValues.ImportFromFile(path)) {
        delete g_hKeyValues;
        SetFailState("[VIP NEON] Error: No se pudo parsear el archivo '%s'", path);
    }

    g_bHide = (g_hKeyValues.GetNum("Hide_Opposite_Team", 1) != 0);
    g_hKeyValues.Rewind();

    if (g_hKeyValues.JumpToKey("Colors") && g_hKeyValues.GotoFirstSubKey(false)) {
        char sColor[64];
        do {
            g_hKeyValues.GetSectionName(sColor, sizeof(sColor));
            g_hColorsMenu.AddItem(sColor, sColor);
        } while (g_hKeyValues.GotoNextKey(false));
    } else {
        g_hColorsMenu.AddItem("", "No hay colores disponibles", ITEMDRAW_DISABLED);
    }

    g_hKeyValues.Rewind();
}

void ResetClientVars(int client) {
    g_iNeonRef[client] = INVALID_ENT_REFERENCE;
    g_iClientItem[client] = -1;
    g_bCookiesReady[client] = false;
    g_bNeonEnabled[client] = false;
    g_bSavedNeonEnabled[client] = false;
    g_sClientColor[client][0] = '\0';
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
        g_bNeonEnabled[client] = false;
        RemoveNeon(client);
        return;
    }

    g_bNeonEnabled[client] = g_bSavedNeonEnabled[client];

    if (g_sClientColor[client][0] != '\0' && g_hColorsMenu.ItemCount > 1) {
        g_iClientItem[client] = UTIL_GetItemIndex(g_sClientColor[client]);
        if (g_iClientItem[client] == -1 || !LoadClientColor(client, g_sClientColor[client])) {
            AssignDefaultColor(client);
        }
    } else if (g_hColorsMenu.ItemCount > 1) {
        AssignDefaultColor(client);
    }

    if (g_bNeonEnabled[client] && IsPlayerAlive(client) && GetClientTeam(client) > 1) {
        SetClientNeon(client);
    } else {
        RemoveNeon(client);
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

    NNP_Get(client, g_hCookie, g_sClientColor[client], sizeof(g_sClientColor[]));

    char sEnabled[8];
    NNP_Get(client, g_hCookieEnabled, sEnabled, sizeof(sEnabled));
    g_bSavedNeonEnabled[client] = (sEnabled[0] != '\0' && StringToInt(sEnabled) == 1);
    g_bNeonEnabled[client] = g_bSavedNeonEnabled[client];

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        RemoveNeon(client);
        ResetClientVars(client);
    }
}

void AssignDefaultColor(int client) {
    if (g_hColorsMenu.ItemCount > 1) {
        char sColor[64], sColorName[128];
        g_iClientItem[client] = 1;
        g_hColorsMenu.GetItem(1, sColor, sizeof(sColor), _, sColorName, sizeof(sColorName));
        if (LoadClientColor(client, sColor)) {
            strcopy(g_sClientColor[client], sizeof(g_sClientColor[]), sColor);
        }
    }
}

public Action Command_Neon(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP] No tienes permisos VIP Elite ni Mítico para usar este comando.");
        return Plugin_Handled;
    }

    if (g_hColorsMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP] No hay colores de neón disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hColorsMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ColorsMenu(Menu menu, MenuAction action, int client, int item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Neón VIP\nEstado: %s", g_bNeonEnabled[client] ? "Activo" : "Inactivo");
            menu.SetTitle(sBuffer);
        }
        case MenuAction_Cancel: {
            if (item == MenuCancel_ExitBack) {
                FakeClientCommand(client, "sm_vip");
            }
        }
        case MenuAction_Select: {
            char sInfo[64];
            menu.GetItem(item, sInfo, sizeof(sInfo));
            if (StrEqual(sInfo, "toggle_neon")) {
                g_bNeonEnabled[client] = !g_bNeonEnabled[client];
                g_bSavedNeonEnabled[client] = g_bNeonEnabled[client];
                NNP_Set(client, g_hCookieEnabled, g_bNeonEnabled[client] ? "1" : "0");
                PrintToChat(client, "\x03Efecto de neón %s", g_bNeonEnabled[client] ? "activado" : "desactivado");

                if (g_bNeonEnabled[client] && IsPlayerAlive(client) && GetClientTeam(client) > 1) {
                    SetClientNeon(client);
                } else {
                    RemoveNeon(client);
                }
            } else {
                char sColorName[128];
                menu.GetItem(item, sInfo, sizeof(sInfo), _, sColorName, sizeof(sColorName));
                if (LoadClientColor(client, sInfo)) {
                    g_iClientItem[client] = item;
                    strcopy(g_sClientColor[client], sizeof(g_sClientColor[]), sInfo);
                    NNP_Set(client, g_hCookie, sInfo);
                    PrintToChat(client, "\x03Has cambiado el color de neón a \x04%s", sColorName);

                    if (g_bNeonEnabled[client] && IsPlayerAlive(client) && GetClientTeam(client) > 1) {
                        SetClientNeon(client);
                    } else {
                        RemoveNeon(client);
                    }
                } else {
                    PrintToChat(client, "[VIP] Error al cargar el color '%s'.", sColorName);
                }
            }
            g_hColorsMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_neon")) {
                Format(sDisplay, sizeof(sDisplay), "%s neón", g_bNeonEnabled[client] ? "Desactivar" : "Activar");
                return RedrawMenuItem(sDisplay);
            } else if (g_iClientItem[client] == item) {
                Format(sDisplay, sizeof(sDisplay), "%s [✓]", sDisplay);
                return RedrawMenuItem(sDisplay);
            }
        }
    }
    return 0;
}

stock bool LoadClientColor(int client, const char[] sColor) {
    if (g_hKeyValues == null) {
        return false;
    }

    g_hKeyValues.Rewind();
    if (g_hKeyValues.JumpToKey("Colors")) {
        char sBuffer[64];
        g_hKeyValues.GetString(sColor, sBuffer, sizeof(sBuffer));
        if (StrEqual(sBuffer, "randomcolor", false)) {
            g_iClientColor[client][0] = 0;
            g_iClientColor[client][1] = 0;
            g_iClientColor[client][2] = -1;
            g_iClientColor[client][3] = GetRandomInt(120, 200);
        } else if (StrEqual(sBuffer, "teamcolor", false)) {
            g_iClientColor[client][0] = 0;
            g_iClientColor[client][1] = 0;
            g_iClientColor[client][2] = -2;
            g_iClientColor[client][3] = 150;
        } else {
            g_hKeyValues.GetColor(sColor, g_iClientColor[client][0], g_iClientColor[client][1], g_iClientColor[client][2], g_iClientColor[client][3]);
            if (g_iClientColor[client][0] == 0 && g_iClientColor[client][1] == 0 && g_iClientColor[client][2] == 0 && g_iClientColor[client][3] == 0) {
                g_hKeyValues.Rewind();
                return false;
            }
        }
        g_hKeyValues.Rewind();
        return true;
    }
    g_hKeyValues.Rewind();
    return false;
}

stock int UTIL_GetItemIndex(const char[] sItemInfo) {
    char sColor[64];
    int iSize = g_hColorsMenu.ItemCount;
    for (int i = 0; i < iSize; i++) {
        g_hColorsMenu.GetItem(i, sColor, sizeof(sColor));
        if (StrEqual(sColor, sItemInfo, false)) {
            return i;
        }
    }
    return -1;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && client <= MaxClients) {
        RemoveNeon(client);
    }
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    if (IsAllowedVIP(client) && g_bCookiesReady[client] && g_bNeonEnabled[client] && IsPlayerAlive(client) && GetClientTeam(client) > 1) {
        SetClientNeon(client);
    } else {
        RemoveNeon(client);
    }
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast) {
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            if (IsAllowedVIP(i) && g_bCookiesReady[i] && g_bNeonEnabled[i] && IsPlayerAlive(i) && GetClientTeam(i) > 1) {
                CreateTimer(0.5, Timer_ApplyNeon, GetClientUserId(i), TIMER_FLAG_NO_MAPCHANGE);
            } else {
                RemoveNeon(i);
            }
        }
    }
}

public Action Timer_ApplyNeon(Handle timer, int userid) {
    int client = GetClientOfUserId(userid);
    if (client <= 0 || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Stop;
    }

    if (IsAllowedVIP(client) && g_bCookiesReady[client] && g_bNeonEnabled[client] && IsPlayerAlive(client) && GetClientTeam(client) > 1) {
        SetClientNeon(client);
    } else {
        RemoveNeon(client);
    }
    return Plugin_Stop;
}

stock void RemoveNeon(int client) {
    int ent = EntRefToEntIndex(g_iNeonRef[client]);
    if (ent > MaxClients && IsValidEdict(ent)) {
        AcceptEntityInput(ent, "TurnOff");
        AcceptEntityInput(ent, "Kill");
    }
    g_iNeonRef[client] = INVALID_ENT_REFERENCE;
}

stock void SetClientNeon(int client) {
    if (!g_bNeonEnabled[client] || !IsPlayerAlive(client) || GetClientTeam(client) <= 1) {
        return;
    }

    RemoveNeon(client);

    int ent = CreateEntityByName("light_dynamic");
    if (ent == -1) {
        return;
    }

    DispatchKeyValue(ent, "brightness", "5");
    float fOrigin[3];
    char sBuffer[32];
    GetClientAbsOrigin(client, fOrigin);

    switch (g_iClientColor[client][2]) {
        case -1: {
            FormatEx(sBuffer, sizeof(sBuffer), "%d %d %d %d", GetRandomInt(0, 255), GetRandomInt(0, 255), GetRandomInt(0, 255), g_iClientColor[client][3]);
        }
        case -2: {
            switch (GetClientTeam(client)) {
                case 2: strcopy(sBuffer, sizeof(sBuffer), "200 25 25 150");
                case 3: strcopy(sBuffer, sizeof(sBuffer), "25 25 200 150");
            }
        }
        default: {
            FormatEx(sBuffer, sizeof(sBuffer), "%d %d %d %d", g_iClientColor[client][0], g_iClientColor[client][1], g_iClientColor[client][2], g_iClientColor[client][3]);
        }
    }

    DispatchKeyValue(ent, "_light", sBuffer);
    DispatchKeyValue(ent, "spotlight_radius", "50");
    DispatchKeyValue(ent, "distance", "150");
    DispatchKeyValue(ent, "style", "0");
    SetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity", client);

    if (DispatchSpawn(ent)) {
        AcceptEntityInput(ent, "TurnOn");
        TeleportEntity(ent, fOrigin, NULL_VECTOR, NULL_VECTOR);
        SetVariantString("!activator");
        AcceptEntityInput(ent, "SetParent", client, ent, 0);
        if (g_bHide) {
            SDKHook(ent, SDKHook_SetTransmit, OnTransmit);
        }
        g_iNeonRef[client] = EntIndexToEntRef(ent);
    } else {
        g_iNeonRef[client] = INVALID_ENT_REFERENCE;
    }
}

public Action OnTransmit(int entity, int client) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client)) {
        return Plugin_Continue;
    }

    if (EntRefToEntIndex(g_iNeonRef[client]) == entity) {
        return Plugin_Continue;
    }

    int iOwner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
    int iTeam = GetClientTeam(client);
    if (iOwner > 0 && iOwner <= MaxClients && iTeam > 1 && GetClientTeam(iOwner) != iTeam) {
        return Plugin_Handled;
    }
    return Plugin_Continue;
}