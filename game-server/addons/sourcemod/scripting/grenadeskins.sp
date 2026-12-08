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
    name = "[VIP] Grenade Skins",
    author = "Zephyrus, adaptado por Botsi para Nuke Nation",
    description = "Modelos de granadas personalizables para jugadores VIP Elite o Mítico con persistencia total",
    version = PLUGIN_VERSION,
    url = ""
};

char g_szGrenadeModels[MAXPLAYERS + 1][PLATFORM_MAX_PATH];
char g_sSavedModel[MAXPLAYERS + 1][64];
bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bSavedSkinsEnabled[MAXPLAYERS + 1];
bool g_bGrenadeSkinsEnabled[MAXPLAYERS + 1];
int g_iClientItem[MAXPLAYERS + 1];

Menu g_hGrenadeMenu = null;
Handle g_hCookie = null;
Handle g_hCookieEnabled = null;
KeyValues g_hKeyValues = null;

public void OnPluginStart() {
    g_hCookie = NNP_Reg("VIP_Grenade_Model", "Modelo de granada seleccionado para VIP", CookieAccess_Protected);
    g_hCookieEnabled = NNP_Reg("VIP_Grenade_Enabled", "Estado de las skins de granada (activo/inactivo)", CookieAccess_Protected);

    g_hGrenadeMenu = new Menu(Handler_GrenadeMenu, MenuAction_Select | MenuAction_Display | MenuAction_Cancel | MenuAction_DisplayItem);
    g_hGrenadeMenu.ExitBackButton = true;
    g_hGrenadeMenu.SetTitle("Menú de Skins de Granadas VIP");

    RegConsoleCmd("GrenadeSkins", Command_GrenadeSkins, "Abre el menú de skins de granadas (VIP Elite o Mítico)");

    LoadGrenadeModels();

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
    LoadGrenadeModels();
}

void LoadGrenadeModels() {
    if (g_hGrenadeMenu == null) {
        return;
    }

    g_hGrenadeMenu.RemoveAllItems();
    g_hGrenadeMenu.AddItem("toggle_grenadeskins", "Activar/Desactivar skins de granadas");

    if (g_hKeyValues != null) {
        delete g_hKeyValues;
    }

    g_hKeyValues = new KeyValues("Grenade_Skins");
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "data/vip/modules/grenade_skins.ini");

    if (!FileExists(path)) {
        SetFailState("[VIP GRENADE SKINS] Error: Archivo '%s' no encontrado", path);
    }
    if (!g_hKeyValues.ImportFromFile(path)) {
        delete g_hKeyValues;
        SetFailState("[VIP GRENADE SKINS] Error: No se pudo parsear el archivo '%s'", path);
    }

    g_hKeyValues.Rewind();
    if (g_hKeyValues.JumpToKey("Models") && g_hKeyValues.GotoFirstSubKey(false)) {
        char sModelName[64], sModelPath[PLATFORM_MAX_PATH];
        do {
            g_hKeyValues.GetSectionName(sModelName, sizeof(sModelName));
            g_hKeyValues.GetString("model", sModelPath, sizeof(sModelPath));
            g_hGrenadeMenu.AddItem(sModelName, sModelName);

            if (sModelPath[0] != '\0' && FileExists(sModelPath, true)) {
                PrecacheModel(sModelPath, true);
                AddFileToDownloadsTable(sModelPath);

                char sAuxPath[PLATFORM_MAX_PATH];
                strcopy(sAuxPath, sizeof(sAuxPath), sModelPath);
                ReplaceString(sAuxPath, sizeof(sAuxPath), ".mdl", ".vmt", false);
                if (FileExists(sAuxPath, true)) {
                    AddFileToDownloadsTable(sAuxPath);
                }

                strcopy(sAuxPath, sizeof(sAuxPath), sModelPath);
                ReplaceString(sAuxPath, sizeof(sAuxPath), ".mdl", ".vtf", false);
                if (FileExists(sAuxPath, true)) {
                    AddFileToDownloadsTable(sAuxPath);
                }
            } else {
                LogError("[VIP GRENADE SKINS] Advertencia: Archivo '%s' no existe", sModelPath);
            }
        } while (g_hKeyValues.GotoNextKey(false));
    } else {
        g_hGrenadeMenu.AddItem("", "No hay skins de granadas disponibles", ITEMDRAW_DISABLED);
    }

    g_hKeyValues.Rewind();
}

void ResetClientVars(int client) {
    g_bCookiesReady[client] = false;
    g_bSavedSkinsEnabled[client] = false;
    g_bGrenadeSkinsEnabled[client] = false;
    g_iClientItem[client] = -1;
    g_sSavedModel[client][0] = '\0';
    g_szGrenadeModels[client][0] = '\0';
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
        g_bGrenadeSkinsEnabled[client] = false;
        g_szGrenadeModels[client][0] = '\0';
        g_iClientItem[client] = -1;
        return;
    }

    g_bGrenadeSkinsEnabled[client] = g_bSavedSkinsEnabled[client];

    if (g_hGrenadeMenu.ItemCount <= 1) {
        return;
    }

    if (g_sSavedModel[client][0] != '\0') {
        int idx = UTIL_GetItemIndex(g_sSavedModel[client]);
        if (idx != -1) {
            char sExactName[64];
            g_hGrenadeMenu.GetItem(idx, sExactName, sizeof(sExactName));
            if (LoadClientGrenadeModel(client, sExactName)) {
                g_iClientItem[client] = idx;
                return;
            }
        }
    }

    AssignDefaultGrenadeModel(client);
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

    NNP_Get(client, g_hCookie, g_sSavedModel[client], sizeof(g_sSavedModel[]));

    char sEnabled[8];
    NNP_Get(client, g_hCookieEnabled, sEnabled, sizeof(sEnabled));
    g_bSavedSkinsEnabled[client] = (sEnabled[0] != '\0' && StringToInt(sEnabled) == 1);

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        ResetClientVars(client);
    }
}

void AssignDefaultGrenadeModel(int client) {
    if (g_hGrenadeMenu.ItemCount > 1) {
        char sModel[64], sModelName[128];
        g_hGrenadeMenu.GetItem(1, sModel, sizeof(sModel), _, sModelName, sizeof(sModelName));
        if (sModel[0] != '\0' && LoadClientGrenadeModel(client, sModel)) {
            g_iClientItem[client] = 1;
            strcopy(g_sSavedModel[client], sizeof(g_sSavedModel[]), sModel);
            NNP_Set(client, g_hCookie, sModel);
        }
    }
}

public Action Command_GrenadeSkins(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP] Necesitas ser VIP Elite o Mítico para usar este comando.");
        return Plugin_Handled;
    }

    if (g_hGrenadeMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP] No hay skins de granadas disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hGrenadeMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_GrenadeMenu(Menu menu, MenuAction action, int client, int item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Skins de Granadas VIP\nEstado: %s", g_bGrenadeSkinsEnabled[client] ? "Activo" : "Inactivo");
            menu.SetTitle(sBuffer);
        }
        case MenuAction_Cancel: {
            if (item == MenuCancel_ExitBack) {
                FakeClientCommand(client, "sm_vip");
            }
        }
        case MenuAction_Select: {
            char sInfo[64], sModelName[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sModelName, sizeof(sModelName));
            if (StrEqual(sInfo, "toggle_grenadeskins")) {
                g_bGrenadeSkinsEnabled[client] = !g_bGrenadeSkinsEnabled[client];
                g_bSavedSkinsEnabled[client] = g_bGrenadeSkinsEnabled[client];
                NNP_Set(client, g_hCookieEnabled, g_bGrenadeSkinsEnabled[client] ? "1" : "0");
                PrintToChat(client, "\x03Skins de granadas %s", g_bGrenadeSkinsEnabled[client] ? "activadas" : "desactivadas");
            } else if (sInfo[0] != '\0') {
                if (LoadClientGrenadeModel(client, sInfo)) {
                    g_iClientItem[client] = item;
                    strcopy(g_sSavedModel[client], sizeof(g_sSavedModel[]), sInfo);
                    NNP_Set(client, g_hCookie, sInfo);
                    PrintToChat(client, "\x03Has cambiado la skin de granada a \x04%s", sModelName);
                } else {
                    PrintToChat(client, "[VIP] Error al cargar la skin de granada '%s'.", sModelName);
                }
            }
            g_hGrenadeMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_grenadeskins")) {
                Format(sDisplay, sizeof(sDisplay), "%s skins de granadas", g_bGrenadeSkinsEnabled[client] ? "Desactivar" : "Activar");
                return RedrawMenuItem(sDisplay);
            } else if (g_iClientItem[client] == item) {
                Format(sDisplay, sizeof(sDisplay), "%s [✓]", sDisplay);
                return RedrawMenuItem(sDisplay);
            }
        }
    }
    return 0;
}

stock bool LoadClientGrenadeModel(int client, const char[] sModelName) {
    if (g_hKeyValues == null) {
        return false;
    }

    g_hKeyValues.Rewind();
    if (!g_hKeyValues.JumpToKey("Models")) {
        g_hKeyValues.Rewind();
        return false;
    }

    if (!g_hKeyValues.JumpToKey(sModelName, false)) {
        g_hKeyValues.Rewind();
        return false;
    }

    char sModelPath[PLATFORM_MAX_PATH];
    g_hKeyValues.GetString("model", sModelPath, sizeof(sModelPath));
    g_hKeyValues.Rewind();

    if (sModelPath[0] == '\0' || !FileExists(sModelPath, true)) {
        return false;
    }

    strcopy(g_szGrenadeModels[client], sizeof(g_szGrenadeModels[]), sModelPath);
    if (!IsModelPrecached(sModelPath)) {
        PrecacheModel(sModelPath, true);
    }
    return true;
}

stock int UTIL_GetItemIndex(const char[] sItemInfo) {
    char sModel[64];
    int iSize = g_hGrenadeMenu.ItemCount;
    for (int i = 1; i < iSize; i++) {
        g_hGrenadeMenu.GetItem(i, sModel, sizeof(sModel));
        if (StrEqual(sModel, sItemInfo, false)) {
            return i;
        }
    }
    return -1;
}

public void OnEntityCreated(int entity, const char[] classname) {
    if (StrContains(classname, "_projectile") != -1) {
        SDKHook(entity, SDKHook_SpawnPost, OnEntitySpawnedPost);
    }
}

public void OnEntitySpawnedPost(int entity) {
    if (entity <= MaxClients || !IsValidEntity(entity)) {
        return;
    }

    int client = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
    if ((client <= 0 || client > MaxClients) && HasEntProp(entity, Prop_Send, "m_hThrower")) {
        client = GetEntPropEnt(entity, Prop_Send, "m_hThrower");
    }

    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    if (!g_bCookiesReady[client] || !g_bGrenadeSkinsEnabled[client] || !IsAllowedVIP(client)) {
        return;
    }

    if (g_szGrenadeModels[client][0] == '\0') {
        return;
    }

    SetEntityModel(entity, g_szGrenadeModels[client]);
}