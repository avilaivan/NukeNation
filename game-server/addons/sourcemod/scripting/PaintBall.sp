#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

#define PLUGIN_VERSION "1.1.0"

public Plugin myinfo = {
    name = "[VIP] Paintball",
    author = "Zephyrus, adaptado por Botsi para Nuke Nation",
    description = "Decals de impacto personalizables para jugadores VIP Elite o Mítico con persistencia total",
    version = PLUGIN_VERSION,
    url = ""
};

char g_szPaintballDecals[MAXPLAYERS + 1][PLATFORM_MAX_PATH];
char g_sSavedDecal[MAXPLAYERS + 1][64];
int g_iPaintballDecalIDs[MAXPLAYERS + 1];

bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bSavedPaintballEnabled[MAXPLAYERS + 1];
bool g_bPaintballEnabled[MAXPLAYERS + 1];
int g_iClientItem[MAXPLAYERS + 1];

Menu g_hColorsMenu = null;
Handle g_hCookie = null;
Handle g_hCookieEnabled = null;
KeyValues g_hKeyValues = null;
bool g_bHide = true;

public void OnPluginStart() {
    g_hCookie = NNP_Reg("VIP_Paintball_Decal", "Decal seleccionado para VIP", CookieAccess_Protected);
    g_hCookieEnabled = NNP_Reg("VIP_Paintball_Enabled", "Estado del paintball VIP (activo/inactivo)", CookieAccess_Protected);

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MenuAction_Select | MenuAction_Display | MenuAction_Cancel | MenuAction_DisplayItem);
    g_hColorsMenu.ExitBackButton = true;
    g_hColorsMenu.SetTitle("Menú de Paintball VIP");

    HookEvent("bullet_impact", Paintball_BulletImpact);

    RegConsoleCmd("Paintball", Command_Paintball, "Abre el menú de decals de paintball (VIP Elite o Mítico)");

    LoadPaintballConfig();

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
        ResetClientVars(i);
    }
}

public void OnMapStart() {
    LoadPaintballConfig();

    // Actualizar índices de precache de decals tras cambio de mapa
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i) && g_bCookiesReady[i]) {
            AplicarEstadoVIP(i);
        }
    }
}

void LoadPaintballConfig() {
    if (g_hColorsMenu == null) {
        return;
    }

    g_hColorsMenu.RemoveAllItems();
    g_hColorsMenu.AddItem("toggle_paintball", "Activar/Desactivar paintball");

    if (g_hKeyValues != null) {
        delete g_hKeyValues;
    }

    g_hKeyValues = new KeyValues("Paintball_Decals");
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "data/vip/modules/paintball_decals.ini");

    if (!FileExists(path)) {
        SetFailState("[VIP PAINTBALL] Error: Archivo '%s' no encontrado", path);
    }
    if (!g_hKeyValues.ImportFromFile(path)) {
        delete g_hKeyValues;
        SetFailState("[VIP PAINTBALL] Error: No se pudo parsear el archivo '%s'", path);
    }

    g_bHide = (g_hKeyValues.GetNum("Hide_Opposite_Team", 1) != 0);
    g_hKeyValues.Rewind();

    if (g_hKeyValues.JumpToKey("Decals") && g_hKeyValues.GotoFirstSubKey(false)) {
        char sDecal[64], sMaterial[PLATFORM_MAX_PATH];
        do {
            g_hKeyValues.GetSectionName(sDecal, sizeof(sDecal));
            g_hKeyValues.GetString("material", sMaterial, sizeof(sMaterial));
            g_hColorsMenu.AddItem(sDecal, sDecal);

            if (sMaterial[0] != '\0') {
                char sFullPath[PLATFORM_MAX_PATH];
                FormatEx(sFullPath, sizeof(sFullPath), "materials/%s", sMaterial);
                if (FileExists(sFullPath, true)) {
                    PrecacheDecal(sMaterial, true);
                    AddFileToDownloadsTable(sFullPath);

                    ReplaceString(sFullPath, sizeof(sFullPath), ".vmt", ".vtf", false);
                    if (FileExists(sFullPath, true)) {
                        AddFileToDownloadsTable(sFullPath);
                    }
                } else {
                    LogError("[VIP PAINTBALL] Advertencia: Archivo '%s' no existe", sFullPath);
                }
            }
        } while (g_hKeyValues.GotoNextKey(false));
    } else {
        g_hColorsMenu.AddItem("", "No hay decals disponibles", ITEMDRAW_DISABLED);
    }

    g_hKeyValues.Rewind();
}

void ResetClientVars(int client) {
    g_bCookiesReady[client] = false;
    g_bSavedPaintballEnabled[client] = false;
    g_bPaintballEnabled[client] = false;
    g_iClientItem[client] = -1;
    g_sSavedDecal[client][0] = '\0';
    g_szPaintballDecals[client][0] = '\0';
    g_iPaintballDecalIDs[client] = 0;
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
        g_bPaintballEnabled[client] = false;
        g_iClientItem[client] = -1;
        g_szPaintballDecals[client][0] = '\0';
        g_iPaintballDecalIDs[client] = 0;
        return;
    }

    g_bPaintballEnabled[client] = g_bSavedPaintballEnabled[client];

    if (g_hColorsMenu.ItemCount <= 1) {
        return;
    }

    if (g_sSavedDecal[client][0] != '\0') {
        int idx = UTIL_GetItemIndex(g_sSavedDecal[client]);
        if (idx != -1) {
            char sExactName[64];
            g_hColorsMenu.GetItem(idx, sExactName, sizeof(sExactName));
            if (LoadClientDecal(client, sExactName)) {
                g_iClientItem[client] = idx;
                return;
            }
        }
    }

    AssignDefaultDecal(client);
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

    NNP_Get(client, g_hCookie, g_sSavedDecal[client], sizeof(g_sSavedDecal[]));

    char sEnabled[8];
    NNP_Get(client, g_hCookieEnabled, sEnabled, sizeof(sEnabled));
    g_bSavedPaintballEnabled[client] = (sEnabled[0] != '\0' && StringToInt(sEnabled) == 1);

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        ResetClientVars(client);
    }
}

void AssignDefaultDecal(int client) {
    if (g_hColorsMenu.ItemCount > 1) {
        char sDecal[64], sDecalName[128];
        g_hColorsMenu.GetItem(1, sDecal, sizeof(sDecal), _, sDecalName, sizeof(sDecalName));
        if (sDecal[0] != '\0' && LoadClientDecal(client, sDecal)) {
            g_iClientItem[client] = 1;
            strcopy(g_sSavedDecal[client], sizeof(g_sSavedDecal[]), sDecal);
            NNP_Set(client, g_hCookie, sDecal);
        }
    }
}

public Action Command_Paintball(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP] Necesitas ser VIP Elite o Mítico para usar este comando.");
        return Plugin_Handled;
    }

    if (g_hColorsMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP] No hay decals de paintball disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hColorsMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ColorsMenu(Menu menu, MenuAction action, int client, int item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Paintball VIP\nEstado: %s", g_bPaintballEnabled[client] ? "Activo" : "Inactivo");
            menu.SetTitle(sBuffer);
        }
        case MenuAction_Cancel: {
            if (item == MenuCancel_ExitBack) {
                FakeClientCommand(client, "sm_vip");
            }
        }
        case MenuAction_Select: {
            char sInfo[64], sDecalName[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDecalName, sizeof(sDecalName));

            if (StrEqual(sInfo, "toggle_paintball")) {
                g_bPaintballEnabled[client] = !g_bPaintballEnabled[client];
                g_bSavedPaintballEnabled[client] = g_bPaintballEnabled[client];
                NNP_Set(client, g_hCookieEnabled, g_bPaintballEnabled[client] ? "1" : "0");
                PrintToChat(client, "\x03Efecto de paintball %s", g_bPaintballEnabled[client] ? "activado" : "desactivado");
            } else if (sInfo[0] != '\0') {
                if (LoadClientDecal(client, sInfo)) {
                    g_iClientItem[client] = item;
                    strcopy(g_sSavedDecal[client], sizeof(g_sSavedDecal[]), sInfo);
                    NNP_Set(client, g_hCookie, sInfo);
                    PrintToChat(client, "\x03Has cambiado el decal de paintball a \x04%s", sDecalName);
                } else {
                    PrintToChat(client, "[VIP] Error al cargar el decal '%s'.", sDecalName);
                }
            }
            g_hColorsMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_paintball")) {
                Format(sDisplay, sizeof(sDisplay), "%s paintball", g_bPaintballEnabled[client] ? "Desactivar" : "Activar");
                return RedrawMenuItem(sDisplay);
            } else if (g_iClientItem[client] == item) {
                Format(sDisplay, sizeof(sDisplay), "%s [✓]", sDisplay);
                return RedrawMenuItem(sDisplay);
            }
        }
    }
    return 0;
}

stock bool LoadClientDecal(int client, const char[] sDecal) {
    if (g_hKeyValues == null) {
        return false;
    }

    g_hKeyValues.Rewind();
    if (!g_hKeyValues.JumpToKey("Decals")) {
        g_hKeyValues.Rewind();
        return false;
    }

    if (!g_hKeyValues.JumpToKey(sDecal, false)) {
        g_hKeyValues.Rewind();
        return false;
    }

    char sMaterial[PLATFORM_MAX_PATH];
    g_hKeyValues.GetString("material", sMaterial, sizeof(sMaterial));
    g_hKeyValues.Rewind();

    if (sMaterial[0] == '\0') {
        return false;
    }

    char sFullPath[PLATFORM_MAX_PATH];
    FormatEx(sFullPath, sizeof(sFullPath), "materials/%s", sMaterial);
    if (!FileExists(sFullPath, true)) {
        return false;
    }

    int decalID = PrecacheDecal(sMaterial, true);
    if (decalID <= 0) {
        return false;
    }

    strcopy(g_szPaintballDecals[client], sizeof(g_szPaintballDecals[]), sMaterial);
    g_iPaintballDecalIDs[client] = decalID;
    return true;
}

stock int UTIL_GetItemIndex(const char[] sItemInfo) {
    char sDecal[64];
    int iSize = g_hColorsMenu.ItemCount;
    for (int i = 1; i < iSize; i++) {
        g_hColorsMenu.GetItem(i, sDecal, sizeof(sDecal));
        if (StrEqual(sDecal, sItemInfo, false)) {
            return i;
        }
    }
    return -1;
}

public Action Paintball_BulletImpact(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients || !g_bCookiesReady[client] || !g_bPaintballEnabled[client]) {
        return Plugin_Continue;
    }

    if (!IsClientInGame(client) || IsFakeClient(client) || GetClientTeam(client) <= 1 || !IsAllowedVIP(client)) {
        return Plugin_Continue;
    }

    if (g_iPaintballDecalIDs[client] <= 0 || g_szPaintballDecals[client][0] == '\0') {
        return Plugin_Continue;
    }

    float m_fImpact[3];
    m_fImpact[0] = event.GetFloat("x");
    m_fImpact[1] = event.GetFloat("y");
    m_fImpact[2] = event.GetFloat("z");

    TE_Start("World Decal");
    TE_WriteVector("m_vecOrigin", m_fImpact);
    TE_WriteNum("m_nIndex", g_iPaintballDecalIDs[client]);

    int clients[MAXPLAYERS + 1];
    int clientCount = 0;

    if (g_bHide) {
        int clientTeam = GetClientTeam(client);
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) > 1 && GetClientTeam(i) == clientTeam) {
                clients[clientCount++] = i;
            }
        }
    } else {
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                clients[clientCount++] = i;
            }
        }
    }

    if (clientCount > 0) {
        TE_Send(clients, clientCount);
    }

    return Plugin_Continue;
}