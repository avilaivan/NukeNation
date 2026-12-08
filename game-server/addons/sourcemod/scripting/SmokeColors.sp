#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

#define PLUGIN_VERSION "1.1.0"

public Plugin myinfo = {
    name = "[VIP] SmokeColors",
    author = "R1KO, adaptado por Botsi para Nuke Nation",
    description = "Permite a los jugadores VIP Elite o Mítico personalizar el color de las granadas de humo, con persistencia total",
    version = PLUGIN_VERSION,
    url = ""
};

int g_iClientItem[MAXPLAYERS + 1];
char g_sSavedColor[MAXPLAYERS + 1][64];
bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bSavedSmokeEnabled[MAXPLAYERS + 1];
bool g_bSmokeEnabled[MAXPLAYERS + 1];

Menu g_hColorsMenu = null;
Handle g_hCookie = null;
Handle g_hCookieEnabled = null;

public void OnPluginStart() {
    HookEvent("smokegrenade_detonate", Event_SmokeGrenadeDetonate);

    g_hCookieEnabled = NNP_Reg("smokecolors_enabled", "Estado de los colores de granada de humo", CookieAccess_Protected);
    g_hCookie = NNP_Reg("VIP_SmokeColors", "Color de granadas de humo VIP", CookieAccess_Public);

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MENU_ACTIONS_ALL);
    g_hColorsMenu.ExitBackButton = true;

    RegConsoleCmd("SmokeColors", Command_SmokeColors, "Abre el menú de colores para granadas de humo (VIP Elite o Mítico)");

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
        ResetClientVars(i);
    }
}

public void OnMapStart() {
    LoadColorsMenu();
}

void LoadColorsMenu() {
    char sBuffer[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, sBuffer, sizeof(sBuffer), "data/vip/modules/SmokeColors.ini");
    if (!FileExists(sBuffer)) {
        SetFailState("[VIP SmokeColors] Archivo '%s' no encontrado", sBuffer);
    }

    KeyValues hKeyValues = new KeyValues("SmokeColors");
    if (!hKeyValues.ImportFromFile(sBuffer)) {
        delete hKeyValues;
        SetFailState("[VIP SmokeColors] No se pudo parsear el archivo '%s'", sBuffer);
    }

    hKeyValues.Rewind();
    int itemCount = 0;
    g_hColorsMenu.RemoveAllItems();
    g_hColorsMenu.AddItem("toggle_smoke", "Activar/Desactivar efecto");
    itemCount++;

    if (hKeyValues.GotoFirstSubKey(false)) {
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
    g_bSavedSmokeEnabled[client] = false;
    g_bSmokeEnabled[client] = false;
    g_iClientItem[client] = -1;
    g_sSavedColor[client][0] = '\0';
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
        g_bSmokeEnabled[client] = false;
        g_iClientItem[client] = -1;
        return;
    }

    g_bSmokeEnabled[client] = g_bSavedSmokeEnabled[client];

    if (g_sSavedColor[client][0] != '\0' && g_hColorsMenu.ItemCount > 1) {
        g_iClientItem[client] = UTIL_GetItemIndex(g_sSavedColor[client]);
        if (g_iClientItem[client] == -1) {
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
    g_bSavedSmokeEnabled[client] = (sEnabled[0] != '\0' && StringToInt(sEnabled) == 1);

    NNP_Get(client, g_hCookie, g_sSavedColor[client], sizeof(g_sSavedColor[]));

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
        g_hColorsMenu.GetItem(1, sInfo, sizeof(sInfo));
        if (sInfo[0] != '\0') {
            g_iClientItem[client] = 1;
            strcopy(g_sSavedColor[client], sizeof(g_sSavedColor[]), sInfo);
            NNP_Set(client, g_hCookie, sInfo);
        }
    }
}

public Action Command_SmokeColors(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP] No tienes permisos VIP Elite ni Mítico para usar este comando.");
        return Plugin_Handled;
    }

    if (g_hColorsMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP] No hay colores de granadas de humo disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hColorsMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ColorsMenu(Menu menu, MenuAction action, int client, int item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Colores de Granada de Humo\nEstado: %s", g_bSmokeEnabled[client] ? "Activo" : "Inactivo");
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

            if (StrEqual(sInfo, "toggle_smoke")) {
                g_bSmokeEnabled[client] = !g_bSmokeEnabled[client];
                g_bSavedSmokeEnabled[client] = g_bSmokeEnabled[client];
                NNP_Set(client, g_hCookieEnabled, g_bSmokeEnabled[client] ? "1" : "0");
                PrintToChat(client, "\x03Efecto de color de granada de humo %s", g_bSmokeEnabled[client] ? "activado" : "desactivado");
                g_hColorsMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
            } else if (sInfo[0] != '\0') {
                g_iClientItem[client] = item;
                strcopy(g_sSavedColor[client], sizeof(g_sSavedColor[]), sInfo);
                NNP_Set(client, g_hCookie, sInfo);
                PrintToChat(client, "\x03Has cambiado el color de la granada de humo a \x04%s", sColorName);
                g_hColorsMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
            } else {
                PrintToChat(client, "[VIP SmokeColors] Error: Clave de color vacía.");
            }
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_smoke")) {
                Format(sDisplay, sizeof(sDisplay), "%s efecto", g_bSmokeEnabled[client] ? "Desactivar" : "Activar");
                return RedrawMenuItem(sDisplay);
            } else if (g_iClientItem[client] == item) {
                Format(sDisplay, sizeof(sDisplay), "%s [✔]", sDisplay);
                return RedrawMenuItem(sDisplay);
            }
        }
    }
    return 0;
}

stock int UTIL_GetItemIndex(const char[] sItemInfo) {
    char sInfo[64];
    int iSize = g_hColorsMenu.ItemCount;
    for (int i = 1; i < iSize; i++) {
        g_hColorsMenu.GetItem(i, sInfo, sizeof(sInfo));
        if (StrEqual(sInfo, sItemInfo, false)) {
            return i;
        }
    }
    return -1;
}

public void Event_SmokeGrenadeDetonate(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    if (!g_bCookiesReady[client] || !g_bSmokeEnabled[client] || !IsAllowedVIP(client)) {
        return;
    }

    if (g_hColorsMenu.ItemCount <= 1) {
        return;
    }

    if (g_iClientItem[client] < 1 || g_iClientItem[client] >= g_hColorsMenu.ItemCount) {
        AssignDefaultColor(client);
    }

    if (g_iClientItem[client] < 1 || g_iClientItem[client] >= g_hColorsMenu.ItemCount) {
        return;
    }

    char sBuffer[64];
    g_hColorsMenu.GetItem(g_iClientItem[client], sBuffer, sizeof(sBuffer));
    if (sBuffer[0] == '\0') {
        return;
    }

    int iEntity = CreateEntityByName("light_dynamic");
    if (iEntity != -1) {
        if (StrEqual(sBuffer, "teamcolor", false)) {
            switch (GetClientTeam(client)) {
                case 2: {
                    FormatEx(sBuffer, sizeof(sBuffer), "200 25 25 255");
                }
                case 3: {
                    FormatEx(sBuffer, sizeof(sBuffer), "25 25 200 255");
                }
                default: {
                    FormatEx(sBuffer, sizeof(sBuffer), "255 255 255 255");
                }
            }
        } else if (StrEqual(sBuffer, "random", false) || StrEqual(sBuffer, "randomcolor", false)) {
            FormatEx(sBuffer, sizeof(sBuffer), "%d %d %d 255", GetRandomInt(0, 255), GetRandomInt(0, 255), GetRandomInt(0, 255));
        }

        DispatchKeyValue(iEntity, "_light", sBuffer);
        FormatEx(sBuffer, sizeof(sBuffer), "smokelight_%d", iEntity);
        DispatchKeyValue(iEntity, "targetname", sBuffer);
        FormatEx(sBuffer, sizeof(sBuffer), "%f %f %f", event.GetFloat("x"), event.GetFloat("y"), event.GetFloat("z"));
        DispatchKeyValue(iEntity, "origin", sBuffer);
        DispatchKeyValue(iEntity, "angles", "-90 0 0");
        DispatchKeyValue(iEntity, "pitch", "-90");
        DispatchKeyValue(iEntity, "distance", "256");
        DispatchKeyValue(iEntity, "spotlight_radius", "96");
        DispatchKeyValue(iEntity, "brightness", "3");
        DispatchKeyValue(iEntity, "style", "6");
        DispatchKeyValue(iEntity, "spawnflags", "1");

        DispatchSpawn(iEntity);
        AcceptEntityInput(iEntity, "DisableShadow");
        AcceptEntityInput(iEntity, "TurnOn");

        CreateTimer(20.0, Timer_RemoveLight, EntIndexToEntRef(iEntity), TIMER_FLAG_NO_MAPCHANGE);
    }
}

public Action Timer_RemoveLight(Handle timer, any iRef) {
    int iEntity = EntRefToEntIndex(iRef);
    if (iEntity != INVALID_ENT_REFERENCE && IsValidEdict(iEntity)) {
        AcceptEntityInput(iEntity, "TurnOff");
        AcceptEntityInput(iEntity, "Kill");
    }
    return Plugin_Stop;
}