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
    name = "[VIP] Aura",
    author = "R1KO & Pheonix, adaptado por Botsi para Nuke Nation",
    description = "Aplica un efecto de aura personalizable a jugadores VIP Elite o Mítico con persistencia",
    version = PLUGIN_VERSION,
    url = ""
};

int g_iClientColor[MAXPLAYERS + 1][4];
char g_sClientColor[MAXPLAYERS + 1][64];
char g_sClientEffect[MAXPLAYERS + 1][64];
int g_iAura[MAXPLAYERS + 1][3];
int g_iClientItem[MAXPLAYERS + 1];
bool g_bHide;
bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bAuraEnabled[MAXPLAYERS + 1];
bool g_bSavedAuraEnabled[MAXPLAYERS + 1];   // lo guardado (no se pierde si el VIP carga después)
int g_iKillsThisRound[MAXPLAYERS + 1];
bool g_bAuraActiveByKills[MAXPLAYERS + 1];

KeyValues g_hKeyValues = null;
Menu g_hColorsMenu = null;
Handle g_hCookie = null;
Handle g_hCookieEnabled = null;

public void OnPluginStart() {
    g_hCookie = NNP_Reg("VIP_Aura_Color", "Color del aura VIP", CookieAccess_Protected);
    g_hCookieEnabled = NNP_Reg("VIP_Aura_Enabled", "Estado del aura VIP (activo/inactivo)", CookieAccess_Protected);

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MenuAction_Select | MenuAction_Display | MenuAction_Cancel | MenuAction_DisplayItem);
    g_hColorsMenu.ExitBackButton = true;
    g_hColorsMenu.SetTitle("Menú de Aura VIP");

    HookEvent("player_death", Event_PlayerDeath);
    HookEvent("player_team", Event_PlayerDeath);
    HookEvent("player_spawn", Event_PlayerSpawn);
    HookEvent("round_start", Event_RoundStart);
    HookEvent("player_death", Event_PlayerKill);

    RegConsoleCmd("AuraSpawn", Command_Aura, "Abre el menú de colores de aura (VIP Elite o Mítico)");

    LoadAuraConfig();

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
            RemoveAura(i);
        }
    }
}

public void OnMapStart() {
    LoadAuraConfig();
}

void LoadAuraConfig() {
    if (g_hColorsMenu == null) {
        return;
    }

    g_hColorsMenu.RemoveAllItems();
    g_hColorsMenu.AddItem("toggle_aura", "Activar/Desactivar aura");

    if (g_hKeyValues != null) {
        delete g_hKeyValues;
    }

    g_hKeyValues = new KeyValues("Aura_Colors");
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "data/vip/modules/aura_colors.ini");

    if (!FileExists(path)) {
        SetFailState("[VIP AURA] Error: Archivo '%s' no encontrado", path);
    }
    if (!g_hKeyValues.ImportFromFile(path)) {
        delete g_hKeyValues;
        SetFailState("[VIP AURA] Error: No se pudo parsear el archivo '%s'", path);
    }

    g_bHide = (g_hKeyValues.GetNum("Hide_Opposite_Team", 1) != 0);
    g_hKeyValues.Rewind();

    if (g_hKeyValues.JumpToKey("Colors") && g_hKeyValues.GotoFirstSubKey(false)) {
        char sColor[64];
        do {
            g_hKeyValues.GetSectionName(sColor, sizeof(sColor));
            g_hColorsMenu.AddItem(sColor, sColor);

            char type[16];
            g_hKeyValues.GetString("type", type, sizeof(type), "sprite");
            if (StrEqual(type, "particle", false)) {
                char effect[64];
                g_hKeyValues.GetString("effect", effect, sizeof(effect));
                if (effect[0] != '\0') {
                    PrecacheEffect("ParticleEffect");
                    PrecacheModel(effect);
                }
            }
        } while (g_hKeyValues.GotoNextKey(false));
    } else {
        g_hColorsMenu.AddItem("", "No hay colores disponibles", ITEMDRAW_DISABLED);
    }

    g_hKeyValues.Rewind();
    PrecacheModel("sprites/glow01.vmt");
}

stock void PrecacheEffect(const char[] effectName) {
    int table = FindStringTable("EffectDispatch");
    if (table != INVALID_STRING_TABLE) {
        bool save = LockStringTables(false);
        AddToStringTable(table, effectName);
        LockStringTables(save);
    }
}

void ResetClientVars(int client) {
    for (int i = 0; i < 3; i++) {
        g_iAura[client][i] = 0;
    }
    for (int i = 0; i < 4; i++) {
        g_iClientColor[client][i] = 0;
    }
    g_sClientColor[client][0] = '\0';
    g_sClientEffect[client][0] = '\0';
    g_iClientItem[client] = -1;
    g_bCookiesReady[client] = false;
    g_bAuraEnabled[client] = false;
    g_bSavedAuraEnabled[client] = false;
    g_iKillsThisRound[client] = 0;
    g_bAuraActiveByKills[client] = false;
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
        g_bAuraEnabled[client] = false;
        RemoveAura(client);
        return;
    }

    g_bAuraEnabled[client] = g_bSavedAuraEnabled[client];

    if (g_sClientColor[client][0] != '\0' && g_hColorsMenu.ItemCount > 1) {
        g_iClientItem[client] = UTIL_GetItemIndex(g_sClientColor[client]);
        if (g_iClientItem[client] == -1 || !LoadClientColor(client, g_sClientColor[client])) {
            AssignDefaultColor(client);
        }
    } else if (g_hColorsMenu.ItemCount > 1) {
        AssignDefaultColor(client);
    }

    RemoveAura(client);

    if (g_bAuraEnabled[client] && IsPlayerAlive(client) && GetClientTeam(client) > 1) {
        SetClientAura(client);
        DataPack pack = new DataPack();
        pack.WriteCell(GetClientUserId(client));
        CreateTimer(7.0, Timer_DisableAura, pack, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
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
    g_bSavedAuraEnabled[client] = (sEnabled[0] != '\0' && StringToInt(sEnabled) == 1);
    g_bAuraEnabled[client] = g_bSavedAuraEnabled[client];

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        RemoveAura(client);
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

public Action Command_Aura(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP] No tienes permisos VIP Elite ni Mítico para usar este comando.");
        return Plugin_Handled;
    }

    if (g_hColorsMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP] No hay colores de aura disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hColorsMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ColorsMenu(Menu menu, MenuAction action, int client, int item) {
    switch (action) {
        case MenuAction_Display: {
            char sBuffer[255];
            FormatEx(sBuffer, sizeof(sBuffer), "Menú de Aura VIP\nEstado: %s", g_bAuraEnabled[client] ? "Activo" : "Inactivo");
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
            if (StrEqual(sInfo, "toggle_aura")) {
                g_bAuraEnabled[client] = !g_bAuraEnabled[client];
                g_bSavedAuraEnabled[client] = g_bAuraEnabled[client];
                NNP_Set(client, g_hCookieEnabled, g_bAuraEnabled[client] ? "1" : "0");
                PrintToChat(client, "\x03Efecto de aura %s (se aplicará al spawnear o al lograr kills)", g_bAuraEnabled[client] ? "activado" : "desactivado");
                RemoveAura(client);
            } else {
                char sColorName[128];
                menu.GetItem(item, sInfo, sizeof(sInfo), _, sColorName, sizeof(sColorName));
                if (LoadClientColor(client, sInfo)) {
                    g_iClientItem[client] = item;
                    strcopy(g_sClientColor[client], sizeof(g_sClientColor[]), sInfo);
                    NNP_Set(client, g_hCookie, sInfo);
                    PrintToChat(client, "\x03Has cambiado el color del aura a \x04%s (se aplicará al spawnear o al lograr kills)", sColorName);
                    RemoveAura(client);
                } else {
                    PrintToChat(client, "[VIP] Error al cargar el color '%s'.", sColorName);
                }
            }
            g_hColorsMenu.DisplayAt(client, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
        }
        case MenuAction_DisplayItem: {
            char sInfo[64], sDisplay[128];
            menu.GetItem(item, sInfo, sizeof(sInfo), _, sDisplay, sizeof(sDisplay));
            if (StrEqual(sInfo, "toggle_aura")) {
                Format(sDisplay, sizeof(sDisplay), "%s aura", g_bAuraEnabled[client] ? "Desactivar" : "Activar");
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
        if (g_hKeyValues.JumpToKey(sColor)) {
            char type[16];
            g_hKeyValues.GetString("type", type, sizeof(type), "sprite");
            if (StrEqual(type, "particle", false)) {
                g_iClientColor[client][0] = -3;
                g_hKeyValues.GetString("effect", g_sClientEffect[client], sizeof(g_sClientEffect[]), "aura1");
                g_iClientColor[client][3] = 255;
                g_hKeyValues.Rewind();
                return true;
            } else {
                g_iClientColor[client][0] = g_hKeyValues.GetNum("r", 0);
                g_iClientColor[client][1] = g_hKeyValues.GetNum("g", 0);
                g_iClientColor[client][2] = g_hKeyValues.GetNum("b", 0);
                g_iClientColor[client][3] = g_hKeyValues.GetNum("alpha", 255);

                if (StrEqual(sColor, "randomcolor", false)) {
                    g_iClientColor[client][2] = -1;
                    g_iClientColor[client][3] = GetRandomInt(120, 200);
                } else if (StrEqual(sColor, "teamcolor", false)) {
                    g_iClientColor[client][2] = -2;
                    g_iClientColor[client][3] = 150;
                }

                g_hKeyValues.Rewind();

                if (g_iClientColor[client][0] == 0 && g_iClientColor[client][1] == 0 && g_iClientColor[client][2] == 0) {
                    return false;
                }

                return true;
            }
        }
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

public void Event_PlayerKill(Event event, const char[] name, bool dontBroadcast) {
    int attacker = GetClientOfUserId(event.GetInt("attacker"));
    int victim = GetClientOfUserId(event.GetInt("userid"));

    if (attacker <= 0 || attacker > MaxClients || !IsClientInGame(attacker) || IsFakeClient(attacker) || attacker == victim) {
        return;
    }

    if (!IsAllowedVIP(attacker) || !g_bAuraEnabled[attacker] || !IsPlayerAlive(attacker) || GetClientTeam(attacker) <= 1) {
        return;
    }

    g_iKillsThisRound[attacker]++;

    if (g_iKillsThisRound[attacker] == 3) {
        g_bAuraActiveByKills[attacker] = true;
        SetClientAura(attacker);

        DataPack pack = new DataPack();
        pack.WriteCell(GetClientUserId(attacker));
        CreateTimer(3.0, Timer_DisableAuraByKills, pack, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
        PrintToChat(attacker, "\x03¡Aura activada por 3 kills!");
    }
}

public Action Timer_DisableAuraByKills(Handle timer, DataPack pack) {
    pack.Reset();
    int client = GetClientOfUserId(pack.ReadCell());

    if (client > 0 && IsClientInGame(client)) {
        g_bAuraActiveByKills[client] = false;
        RemoveAura(client);
    }
    return Plugin_Stop;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && client <= MaxClients) {
        RemoveAura(client);
    }
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return;
    }

    g_iKillsThisRound[client] = 0;
    g_bAuraActiveByKills[client] = false;

    if (IsAllowedVIP(client) && g_bAuraEnabled[client] && IsPlayerAlive(client) && GetClientTeam(client) > 1) {
        SetClientAura(client);
        DataPack pack = new DataPack();
        pack.WriteCell(GetClientUserId(client));
        CreateTimer(7.0, Timer_DisableAura, pack, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
    } else {
        RemoveAura(client);
    }
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast) {
    for (int i = 1; i <= MaxClients; i++) {
        g_iKillsThisRound[i] = 0;
        g_bAuraActiveByKills[i] = false;
    }
}

stock void RemoveAura(int client) {
    for (int i = 0; i < 3; i++) {
        if (g_iAura[client][i] > MaxClients && IsValidEdict(g_iAura[client][i])) {
            AcceptEntityInput(g_iAura[client][i], "Kill");
        }
        g_iAura[client][i] = 0;
    }
}

stock void SetClientAura(int client) {
    if (!g_bAuraEnabled[client] || !IsPlayerAlive(client) || GetClientTeam(client) <= 1) {
        return;
    }

    RemoveAura(client);

    char targetname[64];
    FormatEx(targetname, sizeof(targetname), "aura_target_%d", GetClientUserId(client));
    DispatchKeyValue(client, "targetname", targetname);

    if (g_iClientColor[client][0] == -3) {
        g_iAura[client][0] = CreateEntityByName("info_particle_system");
        if (g_iAura[client][0] == -1) {
            g_iAura[client][0] = 0;
            return;
        }

        DispatchKeyValue(g_iAura[client][0], "effect_name", g_sClientEffect[client]);
        DispatchKeyValue(g_iAura[client][0], "start_active", "1");

        if (!DispatchSpawn(g_iAura[client][0])) {
            g_iAura[client][0] = 0;
            return;
        }

        DispatchKeyValue(g_iAura[client][0], "parentname", targetname);
        AcceptEntityInput(g_iAura[client][0], "SetParent");

        if (g_bHide) {
            SDKHook(g_iAura[client][0], SDKHook_SetTransmit, OnTransmit);
        }

        float pos[3];
        GetClientAbsOrigin(client, pos);
        pos[2] += 20.0;
        TeleportEntity(g_iAura[client][0], pos, NULL_VECTOR, NULL_VECTOR);

        DataPack pack = new DataPack();
        pack.WriteCell(GetClientUserId(client));
        pack.WriteCell(EntIndexToEntRef(g_iAura[client][0]));
        pack.WriteFloat(20.0);
        CreateTimer(0.1, Timer_UpdateAuraPosition, pack, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
    } else {
        if (!IsModelPrecached("sprites/glow01.vmt")) {
            PrecacheModel("sprites/glow01.vmt");
        }

        for (int i = 0; i < 3; i++) {
            g_iAura[client][i] = CreateEntityByName("env_sprite");
            if (g_iAura[client][i] == -1) {
                g_iAura[client][i] = 0;
                continue;
            }

            DispatchKeyValue(g_iAura[client][i], "model", "sprites/glow01.vmt");
            DispatchKeyValue(g_iAura[client][i], "scale", "3.0");
            DispatchKeyValue(g_iAura[client][i], "rendermode", "5");
            DispatchKeyValue(g_iAura[client][i], "renderamt", "255");

            int r = 255, g = 255, b = 0;
            int alpha = g_iClientColor[client][3];
            int team = GetClientTeam(client);
            int colorCode = g_iClientColor[client][2];

            if (colorCode == -1) {
                r = GetRandomInt(0, 255);
                g = GetRandomInt(0, 255);
                b = GetRandomInt(0, 255);
            } else if (colorCode == -2) {
                if (team == 2) {
                    r = 25;
                    g = 25;
                    b = 200;
                } else if (team == 3) {
                    r = 200;
                    g = 25;
                    b = 25;
                }
            } else {
                r = g_iClientColor[client][0];
                g = g_iClientColor[client][1];
                b = g_iClientColor[client][2];
            }

            if (alpha < 0 || alpha > 255) {
                alpha = 120;
            }

            SetEntityRenderColor(g_iAura[client][i], r, g, b, alpha);

            if (!DispatchSpawn(g_iAura[client][i])) {
                g_iAura[client][i] = 0;
                continue;
            }

            DispatchKeyValue(g_iAura[client][i], "parentname", targetname);
            AcceptEntityInput(g_iAura[client][i], "SetParent");

            if (g_bHide) {
                SDKHook(g_iAura[client][i], SDKHook_SetTransmit, OnTransmit);
            }

            float pos[3];
            GetClientAbsOrigin(client, pos);
            float offset = (i == 0 ? 0.0 : (i == 1 ? 30.0 : 60.0));
            pos[2] += offset;
            TeleportEntity(g_iAura[client][i], pos, NULL_VECTOR, NULL_VECTOR);

            DataPack pack = new DataPack();
            pack.WriteCell(GetClientUserId(client));
            pack.WriteCell(EntIndexToEntRef(g_iAura[client][i]));
            pack.WriteFloat(offset);
            CreateTimer(0.1, Timer_UpdateAuraPosition, pack, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
        }
    }
}

public Action OnTransmit(int entity, int client) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client)) {
        return Plugin_Continue;
    }

    int iOwner = GetEntPropEnt(entity, Prop_Send, "m_hParent");
    int iTeam = GetClientTeam(client);
    if (iOwner > 0 && iOwner <= MaxClients && iTeam > 1 && GetClientTeam(iOwner) != iTeam) {
        return Plugin_Handled;
    }
    return Plugin_Continue;
}

public Action Timer_UpdateAuraPosition(Handle timer, DataPack pack) {
    pack.Reset();
    int client = GetClientOfUserId(pack.ReadCell());
    int aura = EntRefToEntIndex(pack.ReadCell());
    float offset = pack.ReadFloat();

    if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client) || !g_bAuraEnabled[client] || aura <= MaxClients || !IsValidEdict(aura)) {
        if (aura > MaxClients && IsValidEdict(aura)) {
            AcceptEntityInput(aura, "Kill");
        }
        return Plugin_Stop;
    }

    float pos[3];
    GetClientAbsOrigin(client, pos);
    pos[2] += offset;
    TeleportEntity(aura, pos, NULL_VECTOR, NULL_VECTOR);

    return Plugin_Continue;
}

public Action Timer_DisableAura(Handle timer, DataPack pack) {
    pack.Reset();
    int client = GetClientOfUserId(pack.ReadCell());

    if (client > 0 && IsClientInGame(client) && !g_bAuraActiveByKills[client]) {
        RemoveAura(client);
    }
    return Plugin_Stop;
}