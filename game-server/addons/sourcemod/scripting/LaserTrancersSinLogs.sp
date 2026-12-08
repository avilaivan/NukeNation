#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

#define VERSION "1.3.0"
#define TERRORIST_TEAM 2
#define COUNTER_TERRORIST_TEAM 3

Handle g_hCookie = null;
Handle g_hCookieEnabled = null;
Menu g_hColorsMenu = null;
KeyValues g_hKeyValues = null;

bool g_bHide = true;
int g_iBeam = -1;

bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bSavedTracerEnabled[MAXPLAYERS + 1];
char g_sSavedColor[MAXPLAYERS + 1][32];

bool g_bIsVIP[MAXPLAYERS + 1];
bool g_bTracerEnabled[MAXPLAYERS + 1];
int g_iClientColor[MAXPLAYERS + 1][4];
int g_iClientItem[MAXPLAYERS + 1];

ConVar g_cvarTracerMaterial = null;
ConVar g_cvarTracerLife = null;
ConVar g_cvarTracerWidth = null;

float g_fLastTracerTime[MAXPLAYERS + 1];
bool g_bProcessingTracer[MAXPLAYERS + 1];

public Plugin myinfo = {
    name = "VIP Tracers",
    author = "Chocolate and Cheese, Zephyrus, adaptado por Botsi para Nuke Nation",
    description = "Trazadores de balas personalizables para jugadores VIP Elite o Mítico con persistencia total",
    version = VERSION,
    url = ""
};

public void OnPluginStart() {
    g_hCookie = NNP_Reg("VIP_Tracer_Color", "Color of the VIP tracer", CookieAccess_Protected);
    g_hCookieEnabled = NNP_Reg("VIP_Tracer_Enabled", "State of the VIP tracer (on/off)", CookieAccess_Protected);

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MenuAction_Select | MenuAction_Display | MenuAction_Cancel | MenuAction_DisplayItem);
    g_hColorsMenu.ExitBackButton = true;
    g_hColorsMenu.SetTitle("Menú de Tracers VIP");

    HookEvent("bullet_impact", Tracers_BulletImpact);

    RegConsoleCmd("DisparoLaser", Command_Tracer, "Abre el menú de colores de tracers VIP (Elite o Mítico)");

    g_cvarTracerMaterial = CreateConVar("sm_vip_tracer_material", "materials/effects/laser1.vmt", "Material para los tracers VIP");
    g_cvarTracerLife = CreateConVar("sm_vip_tracer_life", "0.5", "Duración del tracer en segundos", _, true, 0.1, true, 2.0);
    g_cvarTracerWidth = CreateConVar("sm_vip_tracer_width", "2.0", "Grosor del tracer", _, true, 0.5, true, 5.0);

    LoadTracerConfig();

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
    LoadTracerConfig();
}

void LoadTracerConfig() {
    if (g_hColorsMenu == null) {
        return;
    }

    g_hColorsMenu.RemoveAllItems();
    g_hColorsMenu.AddItem("toggle_tracer", "Activar/Desactivar tracer");

    if (g_hKeyValues != null) {
        delete g_hKeyValues;
    }

    g_hKeyValues = new KeyValues("Tracer_Colors");
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "data/vip/modules/tracer_colors.ini");

    if (!FileExists(path)) {
        SetFailState("[VIP TRACERS] Error: File '%s' not found", path);
    }
    if (!g_hKeyValues.ImportFromFile(path)) {
        delete g_hKeyValues;
        SetFailState("[VIP TRACERS] Error: Could not parse file '%s'", path);
    }

    g_bHide = (g_hKeyValues.GetNum("Hide_Opposite_Team", 1) != 0);
    g_hKeyValues.Rewind();

    if (g_hKeyValues.JumpToKey("Colors") && g_hKeyValues.GotoFirstSubKey(false)) {
        char colorName[64];
        do {
            g_hKeyValues.GetSectionName(colorName, sizeof(colorName));
            g_hColorsMenu.AddItem(colorName, colorName);
        } while (g_hKeyValues.GotoNextKey(false));
    } else {
        g_hColorsMenu.AddItem("", "No colors available", ITEMDRAW_DISABLED);
        LogError("[VIP TRACERS] No colors found in tracer_colors.ini");
    }
    g_hKeyValues.Rewind();

    char material[PLATFORM_MAX_PATH];
    g_cvarTracerMaterial.GetString(material, sizeof(material));
    g_iBeam = PrecacheModel(material, true);
    if (g_iBeam <= 0) {
        LogError("[VIP TRACERS] Failed to precache material '%s' (g_iBeam: %d)", material, g_iBeam);
        g_iBeam = -1;
    } else {
        char vtfPath[PLATFORM_MAX_PATH];
        strcopy(vtfPath, sizeof(vtfPath), material);
        ReplaceString(vtfPath, sizeof(vtfPath), ".vmt", ".vtf", false);
        if (FileExists(vtfPath, true)) {
            AddFileToDownloadsTable(vtfPath);
        }
    }
}

void ResetClientVars(int client) {
    g_bCookiesReady[client] = false;
    g_bSavedTracerEnabled[client] = true;
    g_sSavedColor[client][0] = '\0';
    g_bIsVIP[client] = false;
    g_bTracerEnabled[client] = false;
    g_iClientItem[client] = -1;
    g_fLastTracerTime[client] = 0.0;
    g_bProcessingTracer[client] = false;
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
        g_bIsVIP[client] = false;
        g_bTracerEnabled[client] = false;
        g_iClientItem[client] = -1;
        return;
    }

    g_bIsVIP[client] = true;
    g_bTracerEnabled[client] = g_bSavedTracerEnabled[client];

    if (g_sSavedColor[client][0] != '\0') {
        if (ParseSavedTracerColor(client, g_sSavedColor[client])) {
            g_iClientItem[client] = FindMenuItemByColor(g_iClientColor[client]);
            return;
        }
    }

    AssignDefaultColor(client);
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
    g_bSavedTracerEnabled[client] = (sEnabled[0] != '\0') ? (StringToInt(sEnabled) != 0) : true;

    NNP_Get(client, g_hCookie, g_sSavedColor[client], sizeof(g_sSavedColor[]));

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        ResetClientVars(client);
    }
}

bool ParseSavedTracerColor(int client, const char[] sSaved) {
    char sColors[4][8];
    int parts = ExplodeString(sSaved, " ", sColors, sizeof(sColors), sizeof(sColors[]));
    if (parts >= 3) {
        g_iClientColor[client][0] = StringToInt(sColors[0]);
        g_iClientColor[client][1] = StringToInt(sColors[1]);
        g_iClientColor[client][2] = StringToInt(sColors[2]);
        g_iClientColor[client][3] = (parts >= 4) ? StringToInt(sColors[3]) : 255;

        if (g_iClientColor[client][3] <= 0) {
            g_iClientColor[client][3] = 255;
        }
        return (g_iClientColor[client][0] != 0 || g_iClientColor[client][1] != 0 || g_iClientColor[client][2] != 0);
    }

    return LoadColorFromConfig(client, sSaved);
}

bool LoadColorFromConfig(int client, const char[] colorName) {
    if (g_hKeyValues == null) {
        return false;
    }

    g_hKeyValues.Rewind();
    if (g_hKeyValues.JumpToKey("Colors") && g_hKeyValues.JumpToKey(colorName, false)) {
        char colorString[64];
        g_hKeyValues.GetString("color", colorString, sizeof(colorString));

        if (StrEqual(colorString, "randomcolor", false)) {
            g_iClientColor[client][0] = 0;
            g_iClientColor[client][1] = 0;
            g_iClientColor[client][2] = -1;
            g_iClientColor[client][3] = 255;
        } else if (StrEqual(colorString, "teamcolor", false)) {
            g_iClientColor[client][0] = 0;
            g_iClientColor[client][1] = 0;
            g_iClientColor[client][2] = -2;
            g_iClientColor[client][3] = 150;
        } else {
            int color[4];
            g_hKeyValues.GetColor("color", color[0], color[1], color[2], color[3]);
            if (color[3] <= 0) {
                color[3] = 255;
            }
            if (color[0] == 0 && color[1] == 0 && color[2] == 0) {
                g_hKeyValues.Rewind();
                return false;
            }
            g_iClientColor[client] = color;
        }

        g_hKeyValues.Rewind();
        return true;
    }

    g_hKeyValues.Rewind();
    return false;
}

int FindMenuItemByColor(const int targetColor[4]) {
    if (g_hKeyValues == null || g_hColorsMenu == null) {
        return -1;
    }

    char sName[64], colorString[64];
    int itemCount = g_hColorsMenu.ItemCount;

    for (int i = 1; i < itemCount; i++) {
        g_hColorsMenu.GetItem(i, sName, sizeof(sName));
        g_hKeyValues.Rewind();
        if (g_hKeyValues.JumpToKey("Colors") && g_hKeyValues.JumpToKey(sName, false)) {
            g_hKeyValues.GetString("color", colorString, sizeof(colorString));
            if (StrEqual(colorString, "randomcolor", false) && targetColor[2] == -1) {
                g_hKeyValues.Rewind();
                return i;
            } else if (StrEqual(colorString, "teamcolor", false) && targetColor[2] == -2) {
                g_hKeyValues.Rewind();
                return i;
            } else {
                int color[4];
                g_hKeyValues.GetColor("color", color[0], color[1], color[2], color[3]);
                if (color[0] == targetColor[0] && color[1] == targetColor[1] && color[2] == targetColor[2]) {
                    g_hKeyValues.Rewind();
                    return i;
                }
            }
        }
    }

    g_hKeyValues.Rewind();
    return -1;
}

void AssignDefaultColor(int client) {
    if (g_hColorsMenu.ItemCount > 1) {
        char sName[64];
        g_hColorsMenu.GetItem(1, sName, sizeof(sName));
        if (sName[0] != '\0' && LoadColorFromConfig(client, sName)) {
            g_iClientItem[client] = 1;
            FormatEx(g_sSavedColor[client], sizeof(g_sSavedColor[]), "%d %d %d %d",
                g_iClientColor[client][0], g_iClientColor[client][1], g_iClientColor[client][2], g_iClientColor[client][3]);
            NNP_Set(client, g_hCookie, g_sSavedColor[client]);
            return;
        }
    }

    g_iClientColor[client] = {255, 255, 255, 255};
    strcopy(g_sSavedColor[client], sizeof(g_sSavedColor[]), "255 255 255 255");
    NNP_Set(client, g_hCookie, g_sSavedColor[client]);
}

public Action Tracers_BulletImpact(Event event, const char[] name, bool dontBroadcast) {
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients || !g_bIsVIP[client] || !g_bTracerEnabled[client] || g_iBeam <= 0) {
        return Plugin_Continue;
    }

    if (!IsClientInGame(client) || IsFakeClient(client) || GetClientTeam(client) <= 1 || !IsPlayerAlive(client)) {
        return Plugin_Continue;
    }

    if (g_bProcessingTracer[client]) {
        return Plugin_Continue;
    }

    float currentTime = GetGameTime();
    if (currentTime - g_fLastTracerTime[client] < 0.05) {
        return Plugin_Continue;
    }

    g_bProcessingTracer[client] = true;
    g_fLastTracerTime[client] = currentTime;

    float bulletOrigin[3];
    GetClientEyePosition(client, bulletOrigin);

    float bulletDestination[3];
    bulletDestination[0] = event.GetFloat("x");
    bulletDestination[1] = event.GetFloat("y");
    bulletDestination[2] = event.GetFloat("z");

    if ((bulletOrigin[0] == 0.0 && bulletOrigin[1] == 0.0 && bulletOrigin[2] == 0.0) ||
        (bulletDestination[0] == 0.0 && bulletDestination[1] == 0.0 && bulletDestination[2] == 0.0) ||
        FloatAbs(bulletOrigin[0]) > 20000.0 || FloatAbs(bulletOrigin[1]) > 20000.0 || FloatAbs(bulletOrigin[2]) > 20000.0 ||
        FloatAbs(bulletDestination[0]) > 20000.0 || FloatAbs(bulletDestination[1]) > 20000.0 || FloatAbs(bulletDestination[2]) > 20000.0) {
        g_bProcessingTracer[client] = false;
        return Plugin_Continue;
    }

    float distance = GetVectorDistance(bulletOrigin, bulletDestination);
    if (distance <= 0.0) {
        g_bProcessingTracer[client] = false;
        return Plugin_Continue;
    }

    float percentage = 0.4 / (distance / 100.0);
    float newBulletOrigin[3];
    newBulletOrigin[0] = bulletOrigin[0] + ((bulletDestination[0] - bulletOrigin[0]) * percentage);
    newBulletOrigin[1] = bulletOrigin[1] + ((bulletDestination[1] - bulletOrigin[1]) * percentage) - 0.08;
    newBulletOrigin[2] = bulletOrigin[2] + ((bulletDestination[2] - bulletOrigin[2]) * percentage);

    int color[4];
    if (g_iClientColor[client][2] == -1) {
        color[0] = GetRandomInt(0, 255);
        color[1] = GetRandomInt(0, 255);
        color[2] = GetRandomInt(0, 255);
        color[3] = g_iClientColor[client][3];
    } else if (g_iClientColor[client][2] == -2) {
        switch (GetClientTeam(client)) {
            case TERRORIST_TEAM: {
                color[0] = 200;
                color[1] = 25;
                color[2] = 25;
                color[3] = 150;
            }
            case COUNTER_TERRORIST_TEAM: {
                color[0] = 25;
                color[1] = 25;
                color[2] = 200;
                color[3] = 150;
            }
        }
    } else {
        color = g_iClientColor[client];
    }

    if (color[3] <= 0) {
        g_bProcessingTracer[client] = false;
        return Plugin_Continue;
    }

    float life = g_cvarTracerLife.FloatValue;
    float width = g_cvarTracerWidth.FloatValue;

    TE_Start("BeamPoints");
    TE_WriteVector("m_vecStartPoint", newBulletOrigin);
    TE_WriteVector("m_vecEndPoint", bulletDestination);
    TE_WriteNum("m_nModelIndex", g_iBeam);
    TE_WriteNum("m_nHaloIndex", 0);
    TE_WriteNum("m_nStartFrame", 0);
    TE_WriteNum("m_nFrameRate", 0);
    TE_WriteFloat("m_fLife", life);
    TE_WriteFloat("m_fWidth", width);
    TE_WriteFloat("m_fEndWidth", width);
    TE_WriteNum("m_nFadeLength", 0);
    TE_WriteFloat("m_fAmplitude", 0.0);
    TE_WriteNum("r", color[0]);
    TE_WriteNum("g", color[1]);
    TE_WriteNum("b", color[2]);
    TE_WriteNum("a", color[3]);
    TE_WriteNum("m_nSpeed", 0);

    int recipients[MAXPLAYERS + 1];
    int recipientCount = 0;
    if (g_bHide) {
        int clientTeam = GetClientTeam(client);
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) == clientTeam) {
                recipients[recipientCount++] = i;
            }
        }
    } else {
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                recipients[recipientCount++] = i;
            }
        }
    }

    if (recipientCount > 0) {
        TE_Send(recipients, recipientCount);
    }

    g_bProcessingTracer[client] = false;
    return Plugin_Continue;
}

public Action Command_Tracer(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP TRACERS] Este comando es solo para VIP Elite o Mítico.");
        return Plugin_Handled;
    }

    g_bIsVIP[client] = true;

    if (g_hColorsMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP TRACERS] No hay colores de tracers disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hColorsMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ColorsMenu(Menu menu, MenuAction action, int param1, int param2) {
    switch (action) {
        case MenuAction_Display: {
            char title[128];
            FormatEx(title, sizeof(title), "Menú de Tracers VIP\nEstado: %s", g_bTracerEnabled[param1] ? "Activo" : "Inactivo");
            menu.SetTitle(title);
        }
        case MenuAction_Cancel: {
            if (param2 == MenuCancel_ExitBack) {
                FakeClientCommand(param1, "sm_vip");
            }
        }
        case MenuAction_Select: {
            char info[64];
            menu.GetItem(param2, info, sizeof(info));

            if (StrEqual(info, "toggle_tracer")) {
                g_bTracerEnabled[param1] = !g_bTracerEnabled[param1];
                g_bSavedTracerEnabled[param1] = g_bTracerEnabled[param1];
                NNP_Set(param1, g_hCookieEnabled, g_bTracerEnabled[param1] ? "1" : "0");
                PrintToChat(param1, "\x03Tracer VIP %s", g_bTracerEnabled[param1] ? "activado" : "desactivado");
            } else if (info[0] != '\0') {
                if (LoadColorFromConfig(param1, info)) {
                    g_iClientItem[param1] = param2;
                    FormatEx(g_sSavedColor[param1], sizeof(g_sSavedColor[]), "%d %d %d %d",
                        g_iClientColor[param1][0], g_iClientColor[param1][1], g_iClientColor[param1][2], g_iClientColor[param1][3]);
                    NNP_Set(param1, g_hCookie, g_sSavedColor[param1]);
                    PrintToChat(param1, "\x03Color de tracer cambiado a \x04%s", info);
                } else {
                    PrintToChat(param1, "[VIP TRACERS] Error: Color no encontrado.");
                }
            }
            g_hColorsMenu.DisplayAt(param1, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
        }
        case MenuAction_DisplayItem: {
            char info[64], display[128];
            menu.GetItem(param2, info, sizeof(info), _, display, sizeof(display));
            if (StrEqual(info, "toggle_tracer")) {
                Format(display, sizeof(display), "%s tracer", g_bTracerEnabled[param1] ? "Desactivar" : "Activar");
                return RedrawMenuItem(display);
            } else if (g_iClientItem[param1] == param2) {
                Format(display, sizeof(display), "%s [✓]", display);
                return RedrawMenuItem(display);
            }
        }
    }
    return 0;
}