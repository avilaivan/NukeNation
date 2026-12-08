#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

public Plugin myinfo = {
    name = "[VIP] GrenadeTrails",
    author = "R1KO, SLAYER, adaptado por Botsi para Nuke Nation",
    version = "1.2.0",
    description = "Aplica estelas personalizables a granadas de jugadores VIP Elite o Mítico con persistencia total",
    url = ""
};

int g_iClientColor[MAXPLAYERS + 1][4];
char g_sClientColor[MAXPLAYERS + 1][64];
int g_iClientItem[MAXPLAYERS + 1];
bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bTrailsEnabled[MAXPLAYERS + 1];
bool g_bSavedTrailsEnabled[MAXPLAYERS + 1];   // lo guardado (no se pierde si el VIP carga después)

int g_iBeamSprite;
float g_fLife;
float g_fStartWidth;
float g_fEndWidth;
int g_iFadeLength;
bool g_bHide;

Menu g_hColorsMenu = null;
Handle g_hCookie = null;
Handle g_hCookieEnabled = null;

public void OnPluginStart() {
    if (FindSendPropInfo("CBaseGrenade", "m_hThrower") == -1) {
        SetFailState("[VIP GrenadeTrails] No se encontró m_hThrower en CBaseGrenade");
    }

    HookEvent("player_team", Event_PlayerTeam);

    g_hCookieEnabled = NNP_Reg("grenadetrails_enabled", "Estado de las estelas de granada", CookieAccess_Protected);
    g_hCookie = NNP_Reg("grenadetrails_color", "Color de las estelas de granada", CookieAccess_Protected);

    RegConsoleCmd("GrenadeTrails", Command_Trails, "Abre el menú de estelas de granadas (VIP Elite o Mítico)");

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MENU_ACTIONS_ALL);
    g_hColorsMenu.ExitBackButton = true;

    LoadColorsMenu();

    // Soporte para recarga en caliente (sm plugins reload)
    for (int i = 1; i <= MaxClients; i++) {
        ResetClientVars(i);
        if (IsClientInGame(i) && !IsFakeClient(i) && NNP_IsReady(i)) {
            NNP_OnClientLoaded(i);
        }
    }
}

public void OnMapStart() {
    LoadColorsMenu();
}

void LoadColorsMenu() {
    char sBuffer[256];
    BuildPath(Path_SM, sBuffer, sizeof(sBuffer), "data/vip/modules/grenade_trails.ini");
    if (!FileExists(sBuffer)) {
        SetFailState("[VIP GrenadeTrails] Archivo '%s' no encontrado", sBuffer);
    }

    KeyValues hKeyValues = new KeyValues("GrenadeTrails");
    if (!hKeyValues.ImportFromFile(sBuffer)) {
        delete hKeyValues;
        SetFailState("[VIP GrenadeTrails] No se pudo parsear el archivo '%s'", sBuffer);
    }

    g_bHide = (hKeyValues.GetNum("Hide_Opposite_Team", 0) != 0);
    g_fLife = hKeyValues.GetFloat("Life", 3.0);
    g_fStartWidth = hKeyValues.GetFloat("StartWidth", 2.0);
    g_fEndWidth = hKeyValues.GetFloat("EndWidth", 2.0);
    g_iFadeLength = hKeyValues.GetNum("FadeLength", 5);

    hKeyValues.GetString("Material", sBuffer, sizeof(sBuffer), "materials/sprites/laserbeam.vmt");
    if (FileExists(sBuffer, true)) {
        g_iBeamSprite = PrecacheModel(sBuffer);
        AddFileToDownloadsTable(sBuffer);

        char sVtf[PLATFORM_MAX_PATH];
        strcopy(sVtf, sizeof(sVtf), sBuffer);
        ReplaceString(sVtf, sizeof(sVtf), ".vmt", ".vtf", false);
        if (FileExists(sVtf, true)) {
            AddFileToDownloadsTable(sVtf);
        }
    } else {
        delete hKeyValues;
        SetFailState("[VIP GrenadeTrails] Material '%s' no encontrado", sBuffer);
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
    for (int i = 0; i < 4; i++) {
        g_iClientColor[client][i] = 0;
    }
    g_sClientColor[client][0] = '\0';
    g_iClientItem[client] = -1;
    g_bCookiesReady[client] = false;
    g_bTrailsEnabled[client] = false;
    g_bSavedTrailsEnabled[client] = false;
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
        return;
    }

    g_bTrailsEnabled[client] = g_bSavedTrailsEnabled[client];

    if (g_sClientColor[client][0] != '\0' && g_hColorsMenu.ItemCount > 1) {
        g_iClientItem[client] = UTIL_GetItemIndex(g_sClientColor[client]);
        if (g_iClientItem[client] != -1) {
            UTIL_LoadColor(client, g_sClientColor[client]);
        } else {
            AssignDefaultColor(client);
        }
    } else if (g_hColorsMenu.ItemCount > 1) {
        AssignDefaultColor(client);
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
    g_bTrailsEnabled[client] = g_bSavedTrailsEnabled[client];

    NNP_Get(client, g_hCookie, g_sClientColor[client], sizeof(g_sClientColor[]));

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        ResetClientVars(client);
    }
}

void AssignDefaultColor(int client) {
    if (g_hColorsMenu.ItemCount > 1) {
        char sInfo[64];
        g_iClientItem[client] = 1;
        g_hColorsMenu.GetItem(1, sInfo, sizeof(sInfo));
        if (sInfo[0] != '\0') {
            strcopy(g_sClientColor[client], sizeof(g_sClientColor[]), sInfo);
            UTIL_LoadColor(client, sInfo);
        }
    }
}

public Action Command_Trails(int client, int args) {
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

public int Handler_ColorsMenu(Menu hMenu, MenuAction action, int iClient, int Item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Estelas de Granada\nEstado: %s", g_bTrailsEnabled[iClient] ? "Activo" : "Inactivo");
            hMenu.SetTitle(sBuffer);
        }
        case MenuAction_Cancel: {
            if (Item == MenuCancel_ExitBack) {
                FakeClientCommand(iClient, "sm_vip");
            }
        }
        case MenuAction_Select: {
            char sInfo[64], sColorName[128];
            hMenu.GetItem(Item, sInfo, sizeof(sInfo), _, sColorName, sizeof(sColorName));

            if (StrEqual(sInfo, "toggle_trails")) {
                g_bTrailsEnabled[iClient] = !g_bTrailsEnabled[iClient];
                g_bSavedTrailsEnabled[iClient] = g_bTrailsEnabled[iClient];
                NNP_Set(iClient, g_hCookieEnabled, g_bTrailsEnabled[iClient] ? "1" : "0");
                PrintToChat(iClient, "\x03Estelas de granada %s", g_bTrailsEnabled[iClient] ? "activadas" : "desactivadas");
                g_hColorsMenu.DisplayAt(iClient, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
            } else if (sInfo[0] != '\0') {
                strcopy(g_sClientColor[iClient], sizeof(g_sClientColor[]), sInfo);
                UTIL_LoadColor(iClient, sInfo);
                NNP_Set(iClient, g_hCookie, sInfo);
                g_iClientItem[iClient] = Item;
                PrintToChat(iClient, "\x03Has cambiado el color de las estelas de granada a \x04%s", sColorName);
                g_hColorsMenu.DisplayAt(iClient, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
            } else {
                PrintToChat(iClient, "[VIP] Error: Clave de color vacía.");
            }
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            hMenu.GetItem(Item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_trails")) {
                Format(sDisplay, sizeof(sDisplay), "%s estelas", g_bTrailsEnabled[iClient] ? "Desactivar" : "Activar");
                return RedrawMenuItem(sDisplay);
            } else if (g_iClientItem[iClient] == Item) {
                Format(sDisplay, sizeof(sDisplay), "%s [✔]", sDisplay);
                return RedrawMenuItem(sDisplay);
            }
        }
    }

    return 0;
}

void UTIL_LoadColor(int iClient, const char[] sInfo) {
    if (StrEqual(sInfo, "randomcolor", false)) {
        g_iClientColor[iClient][3] = -2;
    } else if (StrEqual(sInfo, "teamcolor", false)) {
        g_iClientColor[iClient][3] = -1;
        GetClientTeamColor(iClient, GetClientTeam(iClient));
    } else {
        UTIL_GetRGBAFromString(sInfo, g_iClientColor[iClient]);
    }
}

void UTIL_GetRGBAFromString(const char[] sBuffer, int iColor[4]) {
    char sBuffers[4][8];
    int count = ExplodeString(sBuffer, " ", sBuffers, sizeof(sBuffers), sizeof(sBuffers[]));
    for (int i = 0; i < 4; i++) {
        iColor[i] = (i < count) ? StringToInt(sBuffers[i]) : (i == 3 ? 255 : 0);
    }
}

int UTIL_GetItemIndex(const char[] sInfo) {
    char sItemInfo[64];
    int iSize = g_hColorsMenu.ItemCount;
    for (int i = 0; i < iSize; i++) {
        g_hColorsMenu.GetItem(i, sItemInfo, sizeof(sItemInfo));
        if (StrEqual(sInfo, sItemInfo, false)) {
            return i;
        }
    }
    return -1;
}

public void Event_PlayerTeam(Event hEvent, const char[] name, bool dontBroadcast) {
    int iClient = GetClientOfUserId(hEvent.GetInt("userid"));
    if (iClient > 0 && iClient <= MaxClients && g_iClientColor[iClient][3] == -1) {
        GetClientTeamColor(iClient, hEvent.GetInt("team"));
    }
}

void GetClientTeamColor(int iClient, int iTeam) {
    if (iTeam > 1) {
        g_iClientColor[iClient][1] = 25;
        g_iClientColor[iClient][3] = 150;
        switch (iTeam) {
            case 2: {
                g_iClientColor[iClient][0] = 200;
                g_iClientColor[iClient][2] = 25;
            }
            case 3: {
                g_iClientColor[iClient][0] = 25;
                g_iClientColor[iClient][2] = 200;
            }
        }
    } else {
        g_iClientColor[iClient][0] = 255;
        g_iClientColor[iClient][1] = 255;
        g_iClientColor[iClient][2] = 255;
        g_iClientColor[iClient][3] = 255;
    }
}

public void OnEntityCreated(int iEntity, const char[] sClassName) {
    if (StrContains(sClassName, "_projectile") != -1) {
        CreateTimer(0.0, Timer_OnSpawnProjectile, EntIndexToEntRef(iEntity), TIMER_FLAG_NO_MAPCHANGE);
    }
}

public Action Timer_OnSpawnProjectile(Handle hTimer, any iEntRef) {
    int iEntity = EntRefToEntIndex(iEntRef);
    if (iEntity == INVALID_ENT_REFERENCE || iEntity <= MaxClients || !IsValidEntity(iEntity)) {
        return Plugin_Stop;
    }

    int iClient = GetEntPropEnt(iEntity, Prop_Data, "m_hThrower");
    if (iClient <= 0 || iClient > MaxClients || !IsClientInGame(iClient)) {
        return Plugin_Stop;
    }

    if (IsAllowedVIP(iClient) && g_bCookiesReady[iClient] && g_bTrailsEnabled[iClient]) {
        if (g_iClientColor[iClient][3] == 0 && g_hColorsMenu.ItemCount > 1) {
            AssignDefaultColor(iClient);
        }

        int clients[MAXPLAYERS], totalClients = 0, iColor[4];
        int iTeam = GetClientTeam(iClient);

        if (g_iClientColor[iClient][3] == -2) {
            for (int i = 0; i < 3; i++) {
                iColor[i] = GetRandomInt(0, 255);
            }
            iColor[3] = GetRandomInt(120, 200);
        } else if (g_iClientColor[iClient][3] == -1) {
            iColor[1] = 25;
            iColor[3] = 150;
            switch (iTeam) {
                case 2: {
                    iColor[0] = 200;
                    iColor[2] = 25;
                }
                case 3: {
                    iColor[0] = 25;
                    iColor[2] = 200;
                }
            }
        } else {
            for (int i = 0; i < 4; i++) {
                iColor[i] = g_iClientColor[iClient][i];
            }
        }

        TE_SetupBeamFollow(iEntity, g_iBeamSprite, 0, g_fLife, g_fStartWidth, g_fEndWidth, g_iFadeLength, iColor);

        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                if (g_bHide && GetClientTeam(i) != iTeam) {
                    continue;
                }
                clients[totalClients++] = i;
            }
        }

        if (totalClients > 0) {
            TE_Send(clients, totalClients);
        }
    }

    return Plugin_Stop;
}