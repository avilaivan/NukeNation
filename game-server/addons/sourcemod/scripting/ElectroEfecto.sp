#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

#define PLUGIN_VERSION "1.1.0"

public Plugin myinfo = {
    name = "[VIP] Electro Effects",
    author = "R1KO, adaptado por Botsi para Nuke Nation",
    description = "Efectos eléctricos para jugadores VIP en los grupos Elite o Mítico con persistencia total",
    version = PLUGIN_VERSION,
    url = ""
};

bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bSavedElectroState[MAXPLAYERS + 1];
bool g_bElectroEnabled[MAXPLAYERS + 1];

Handle g_hCookie = null;
Menu g_hElectroMenu = null;

public void OnPluginStart() {
    g_hCookie = NNP_Reg("VIP_Electro_Enabled", "Estado de los efectos eléctricos VIP", CookieAccess_Protected);

    g_hElectroMenu = new Menu(Handler_ElectroMenu, MenuAction_Select | MenuAction_Cancel | MenuAction_Display | MenuAction_DisplayItem);
    g_hElectroMenu.ExitBackButton = true;
    g_hElectroMenu.SetTitle("Menú de Efectos Eléctricos VIP");
    g_hElectroMenu.AddItem("toggle_electro", "Activar/Desactivar efectos eléctricos");

    HookEvent("player_death", Event_OnPlayerDeath);
    HookEvent("bullet_impact", Event_OnBulletImpact);
    RegConsoleCmd("electroeffects", Command_ElectroEffects, "Abre el menú de efectos eléctricos para VIPs de los grupos Elite o Mítico");

    // Soporte para recarga en caliente (sm plugins reload)
    for (int i = 1; i <= MaxClients; i++) {
        ResetClientVars(i);
        if (IsClientInGame(i) && !IsFakeClient(i) && NNP_IsReady(i)) {
            NNP_OnClientLoaded(i);
        }
    }
}

public void OnMapStart() {
    PrecacheModel("sprites/physbeam.vmt");
}

public void OnPluginEnd() {
    for (int i = 1; i <= MaxClients; i++) {
        ResetClientVars(i);
    }
}

void ResetClientVars(int client) {
    g_bCookiesReady[client] = false;
    g_bSavedElectroState[client] = false;
    g_bElectroEnabled[client] = false;
}

bool HasElectroAccess(int client) {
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

    if (!HasElectroAccess(client)) {
        g_bElectroEnabled[client] = false;
        return;
    }

    g_bElectroEnabled[client] = g_bSavedElectroState[client];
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
    NNP_Get(client, g_hCookie, sEnabled, sizeof(sEnabled));
    g_bSavedElectroState[client] = (sEnabled[0] != '\0' && StringToInt(sEnabled) == 1);

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        ResetClientVars(client);
    }
}

public Action Command_ElectroEffects(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!VIP_IsClientVIP(client)) {
        PrintToChat(client, "[ElectroEffects] No estás registrado como VIP.");
        return Plugin_Handled;
    }

    if (!HasElectroAccess(client)) {
        PrintToChat(client, "[ElectroEffects] Este comando solo está disponible para los grupos Elite o Mítico.");
        return Plugin_Handled;
    }

    g_hElectroMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ElectroMenu(Menu menu, MenuAction action, int client, int item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Efectos Eléctricos VIP\nEstado: %s", g_bElectroEnabled[client] ? "Activo" : "Inactivo");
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
            if (StrEqual(sInfo, "toggle_electro")) {
                g_bElectroEnabled[client] = !g_bElectroEnabled[client];
                g_bSavedElectroState[client] = g_bElectroEnabled[client];
                NNP_Set(client, g_hCookie, g_bElectroEnabled[client] ? "1" : "0");
                PrintToChat(client, "\x03Efectos eléctricos %s", g_bElectroEnabled[client] ? "activados" : "desactivados");
                g_hElectroMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
            }
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_electro")) {
                Format(sDisplay, sizeof(sDisplay), "%s efectos eléctricos", g_bElectroEnabled[client] ? "Desactivar" : "Activar");
                return RedrawMenuItem(sDisplay);
            }
        }
    }
    return 0;
}

public void Event_OnBulletImpact(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && client <= MaxClients && IsClientInGame(client) && g_bCookiesReady[client] && g_bElectroEnabled[client] && HasElectroAccess(client)) {
        float pos[3];
        pos[0] = event.GetFloat("x");
        pos[1] = event.GetFloat("y");
        pos[2] = event.GetFloat("z");
        Func_EnergySplash(pos);
    }
}

public void Event_OnPlayerDeath(Event event, const char[] name, bool dontBroadcast) {
    int attacker = GetClientOfUserId(event.GetInt("attacker"));
    int victim = GetClientOfUserId(event.GetInt("userid"));

    if (attacker > 0 && attacker <= MaxClients && victim > 0 && victim <= MaxClients && attacker != victim && IsClientInGame(attacker) && IsClientInGame(victim) && g_bCookiesReady[attacker] && g_bElectroEnabled[attacker] && HasElectroAccess(attacker)) {
        float pos[3];
        GetClientAbsOrigin(victim, pos);
        Func_Tesla(pos);
    }
}

void Func_EnergySplash(float fPos[3]) {
    float fEndPos[3];
    fEndPos[0] = fPos[0] + 20.0;
    fEndPos[1] = fPos[1] + 20.0;
    fEndPos[2] = fPos[2] + 20.0;

    TE_SetupEnergySplash(fPos, fEndPos, true);
    TE_SendToAll();
}

void Func_Tesla(const float fPos[3]) {
    int iEntity = CreateEntityByName("point_tesla");
    if (iEntity == -1) {
        return;
    }

    DispatchKeyValue(iEntity, "beamcount_min", "5");
    DispatchKeyValue(iEntity, "beamcount_max", "10");
    DispatchKeyValue(iEntity, "lifetime_min", "0.2");
    DispatchKeyValue(iEntity, "lifetime_max", "0.5");
    DispatchKeyValue(iEntity, "m_flRadius", "100.0");
    DispatchKeyValue(iEntity, "m_SoundName", "DoSpark");
    DispatchKeyValue(iEntity, "texture", "sprites/physbeam.vmt");
    DispatchKeyValue(iEntity, "m_Color", "255 255 255");
    DispatchKeyValue(iEntity, "thick_min", "1.0");
    DispatchKeyValue(iEntity, "thick_max", "10.0");
    DispatchKeyValue(iEntity, "interval_min", "0.1");
    DispatchKeyValue(iEntity, "interval_max", "0.2");

    DispatchSpawn(iEntity);
    TeleportEntity(iEntity, fPos, NULL_VECTOR, NULL_VECTOR);
    AcceptEntityInput(iEntity, "TurnOn");
    AcceptEntityInput(iEntity, "DoSpark");

    SetVariantString("OnUser1 !self:kill::2.0:-1");
    AcceptEntityInput(iEntity, "AddOutput");
    AcceptEntityInput(iEntity, "FireUser1");
}