#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>

#define VERSION "1.3.0"

Handle g_hCookie = null;
Handle g_hCookieLaserEnabled = null;
Menu g_hColorsMenu = null;
KeyValues g_hKeyValues = null;
StringMap g_hSnipers = null;

bool g_bCookiesReady[MAXPLAYERS + 1];
bool g_bSavedLaserEnabled[MAXPLAYERS + 1];
char g_sSavedColor[MAXPLAYERS + 1][32];

bool g_bIsVIP[MAXPLAYERS + 1];
bool g_bLaserEnabled[MAXPLAYERS + 1];
int g_iClientColor[MAXPLAYERS + 1][4];
int g_iClientItem[MAXPLAYERS + 1];

int g_iLaserBeam = -1;
int g_iLaserDot = -1;
ConVar g_cvarLaserSightMaterial = null;
ConVar g_cvarLaserDotMaterial = null;
bool g_bHideOppositeTeam = true;

public Plugin myinfo = {
    name = "VIP Laser Sight",
    author = "Zephyrus, adaptado por Botsi para Nuke Nation",
    description = "Mira láser personalizable en snipers para jugadores VIP Elite o Mítico con persistencia total",
    version = VERSION,
    url = ""
};

public void OnPluginStart() {
    g_hCookie = NNP_Reg("VIP_Laser_Color", "Color of the VIP laser sight", CookieAccess_Protected);
    g_hCookieLaserEnabled = NNP_Reg("VIP_Laser_Enabled", "Laser enabled state", CookieAccess_Protected);

    g_hColorsMenu = new Menu(Handler_ColorsMenu, MenuAction_Select | MenuAction_Display | MenuAction_Cancel | MenuAction_DisplayItem);
    g_hColorsMenu.ExitBackButton = true;
    g_hColorsMenu.SetTitle("Menú de Láser VIP");

    RegConsoleCmd("LaserAwp", Command_Laser, "Abre el menú de colores del láser VIP (Elite o Mítico)");

    g_cvarLaserSightMaterial = CreateConVar("sm_vip_lasersight_material", "materials/sprites/laserbeam.vmt", "Material para el rayo láser VIP");
    g_cvarLaserDotMaterial = CreateConVar("sm_vip_lasersight_dot_material", "materials/sprites/redglow1.vmt", "Material para el punto del láser VIP");

    g_hSnipers = new StringMap();
    g_hSnipers.SetValue("awp", 1);
    g_hSnipers.SetValue("scout", 1);
    g_hSnipers.SetValue("sg550", 1);
    g_hSnipers.SetValue("sg552", 1);
    g_hSnipers.SetValue("sg556", 1);
    g_hSnipers.SetValue("g3sg1", 1);
    g_hSnipers.SetValue("aug", 1);
    g_hSnipers.SetValue("scar17", 1);
    g_hSnipers.SetValue("scar20", 1);
    g_hSnipers.SetValue("ssg08", 1);
    g_hSnipers.SetValue("spring", 1);
    g_hSnipers.SetValue("k98s", 1);

    LoadLaserConfig();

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
    LoadLaserConfig();
}

void LoadLaserConfig() {
    if (g_hColorsMenu == null) {
        return;
    }

    g_hColorsMenu.RemoveAllItems();
    g_hColorsMenu.AddItem("toggle_laser", "Activar/Desactivar Láser");

    if (g_hKeyValues != null) {
        delete g_hKeyValues;
    }

    g_hKeyValues = new KeyValues("Laser_Colors");
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "data/vip/modules/laser_colors.ini");

    if (!FileExists(path)) {
        SetFailState("[VIP LASER] Error: Archivo '%s' no encontrado", path);
    }
    if (!g_hKeyValues.ImportFromFile(path)) {
        delete g_hKeyValues;
        SetFailState("[VIP LASER] Error: No se pudo parsear el archivo '%s'", path);
    }

    g_hKeyValues.Rewind();
    g_bHideOppositeTeam = (g_hKeyValues.GetNum("hide_opposite_team", 1) != 0);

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

    char material[PLATFORM_MAX_PATH];
    g_cvarLaserSightMaterial.GetString(material, sizeof(material));
    g_iLaserBeam = PrecacheModel(material, true);
    if (g_iLaserBeam <= 0) {
        g_iLaserBeam = -1;
    } else {
        char vtfPath[PLATFORM_MAX_PATH];
        strcopy(vtfPath, sizeof(vtfPath), material);
        ReplaceString(vtfPath, sizeof(vtfPath), ".vmt", ".vtf", false);
        if (FileExists(vtfPath, true)) {
            AddFileToDownloadsTable(vtfPath);
        }
    }

    g_cvarLaserDotMaterial.GetString(material, sizeof(material));
    g_iLaserDot = PrecacheModel(material, true);
    if (g_iLaserDot <= 0) {
        g_iLaserDot = -1;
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
    g_bSavedLaserEnabled[client] = true;
    g_sSavedColor[client][0] = '\0';
    g_bIsVIP[client] = false;
    g_bLaserEnabled[client] = false;
    g_iClientItem[client] = -1;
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
        g_bLaserEnabled[client] = false;
        g_iClientItem[client] = -1;
        return;
    }

    g_bIsVIP[client] = true;
    g_bLaserEnabled[client] = g_bSavedLaserEnabled[client];

    if (g_sSavedColor[client][0] != '\0') {
        if (ParseSavedLaserColor(client, g_sSavedColor[client])) {
            g_iClientItem[client] = FindMenuItemByRGBA(g_iClientColor[client]);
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

    NNP_Get(client, g_hCookie, g_sSavedColor[client], sizeof(g_sSavedColor[]));

    char sEnabled[8];
    NNP_Get(client, g_hCookieLaserEnabled, sEnabled, sizeof(sEnabled));
    g_bSavedLaserEnabled[client] = (sEnabled[0] != '\0') ? (StringToInt(sEnabled) != 0) : true;

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        ResetClientVars(client);
    }
}

bool ParseSavedLaserColor(int client, const char[] sSaved) {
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
        int color[4];
        g_hKeyValues.GetColor("color", color[0], color[1], color[2], color[3]);
        if (color[3] <= 0) {
            color[3] = 255;
        }
        g_hKeyValues.Rewind();

        if (color[0] == 0 && color[1] == 0 && color[2] == 0) {
            return false;
        }

        g_iClientColor[client] = color;
        return true;
    }

    g_hKeyValues.Rewind();
    return false;
}

int FindMenuItemByRGBA(const int targetColor[4]) {
    if (g_hKeyValues == null || g_hColorsMenu == null) {
        return -1;
    }

    char sName[64];
    int itemCount = g_hColorsMenu.ItemCount;

    for (int i = 1; i < itemCount; i++) {
        g_hColorsMenu.GetItem(i, sName, sizeof(sName));
        g_hKeyValues.Rewind();
        if (g_hKeyValues.JumpToKey("Colors") && g_hKeyValues.JumpToKey(sName, false)) {
            int color[4];
            g_hKeyValues.GetColor("color", color[0], color[1], color[2], color[3]);
            if (color[3] <= 0) {
                color[3] = 255;
            }
            if (color[0] == targetColor[0] && color[1] == targetColor[1] && color[2] == targetColor[2]) {
                g_hKeyValues.Rewind();
                return i;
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
        }
    }
}

public Action OnPlayerRunCmd(int client, int& buttons, int& impulse, float vel[3], float angles[3], int& weapon) {
    if (!g_bIsVIP[client] || !g_bLaserEnabled[client] || !IsClientInGame(client) || IsFakeClient(client) || !IsPlayerAlive(client)) {
        return Plugin_Continue;
    }

    int m_unFOV = GetEntProp(client, Prop_Data, "m_iFOV");
    if (m_unFOV == 0 || m_unFOV == 90) {
        return Plugin_Continue;
    }

    char m_szWeapon[64];
    GetClientWeapon(client, m_szWeapon, sizeof(m_szWeapon));
    if (strlen(m_szWeapon) <= 7) {
        return Plugin_Continue;
    }

    int m_iTmp;
    if (!g_hSnipers.GetValue(m_szWeapon[7], m_iTmp)) {
        return Plugin_Continue;
    }

    if (g_iLaserBeam <= 0 || g_iLaserDot <= 0) {
        return Plugin_Continue;
    }

    float m_fOrigin[3], m_fImpact[3];
    GetClientEyePosition(client, m_fOrigin);
    GetClientSightEnd(client, m_fImpact);

    int clients[MAXPLAYERS + 1];
    int numClients = 0;

    if (g_bHideOppositeTeam) {
        int team = GetClientTeam(client);
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) == team) {
                clients[numClients++] = i;
            }
        }
    } else {
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                clients[numClients++] = i;
            }
        }
    }

    if (numClients > 0) {
        TE_SetupBeamPoints(m_fOrigin, m_fImpact, g_iLaserBeam, 0, 0, 0, 0.1, 0.12, 0.0, 1, 0.0, g_iClientColor[client], 0);
        TE_Send(clients, numClients);

        TE_SetupGlowSprite(m_fImpact, g_iLaserDot, 0.1, 0.1, g_iClientColor[client][3]);
        TE_Send(clients, numClients);
    }

    return Plugin_Continue;
}

stock void GetClientSightEnd(int client, float out[3]) {
    float m_fEyes[3], m_fAngles[3];
    GetClientEyePosition(client, m_fEyes);
    GetClientEyeAngles(client, m_fAngles);

    TR_TraceRayFilter(m_fEyes, m_fAngles, MASK_SOLID, RayType_Infinite, TraceFilter, client);
    TR_GetEndPosition(out);
}

public bool TraceFilter(int entity, int contentsMask, any data) {
    return (entity != data);
}

public Action Command_Laser(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }

    if (!IsAllowedVIP(client)) {
        PrintToChat(client, "[VIP LASER] Este comando es solo para VIP Elite o Mítico.");
        return Plugin_Handled;
    }

    g_bIsVIP[client] = true;

    if (g_hColorsMenu.ItemCount <= 1) {
        PrintToChat(client, "[VIP LASER] No hay colores de láser disponibles en este momento.");
        return Plugin_Handled;
    }

    g_hColorsMenu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

public int Handler_ColorsMenu(Menu menu, MenuAction action, int param1, int param2) {
    switch (action) {
        case MenuAction_Display: {
            char title[128];
            FormatEx(title, sizeof(title), "Menú de Láser VIP\nEstado: %s", g_bLaserEnabled[param1] ? "Activo" : "Inactivo");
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

            if (StrEqual(info, "toggle_laser")) {
                g_bLaserEnabled[param1] = !g_bLaserEnabled[param1];
                g_bSavedLaserEnabled[param1] = g_bLaserEnabled[param1];
                NNP_Set(param1, g_hCookieLaserEnabled, g_bLaserEnabled[param1] ? "1" : "0");
                PrintToChat(param1, "\x03Láser VIP %s", g_bLaserEnabled[param1] ? "activado" : "desactivado");
            } else if (info[0] != '\0') {
                if (LoadColorFromConfig(param1, info)) {
                    g_iClientItem[param1] = param2;
                    FormatEx(g_sSavedColor[param1], sizeof(g_sSavedColor[]), "%d %d %d %d",
                        g_iClientColor[param1][0], g_iClientColor[param1][1], g_iClientColor[param1][2], g_iClientColor[param1][3]);
                    NNP_Set(param1, g_hCookie, g_sSavedColor[param1]);
                    PrintToChat(param1, "\x03Color de láser cambiado a \x04%s", info);
                } else {
                    PrintToChat(param1, "[VIP LASER] Error al cargar el color '%s'.", info);
                }
            }
            g_hColorsMenu.DisplayAt(param1, GetMenuSelectionPosition(), MENU_TIME_FOREVER);
        }
        case MenuAction_DisplayItem: {
            char info[64], display[128];
            menu.GetItem(param2, info, sizeof(info), _, display, sizeof(display));
            if (StrEqual(info, "toggle_laser")) {
                Format(display, sizeof(display), "%s Láser", g_bLaserEnabled[param1] ? "Desactivar" : "Activar");
                return RedrawMenuItem(display);
            } else if (g_iClientItem[param1] == param2) {
                Format(display, sizeof(display), "%s [✓]", display);
                return RedrawMenuItem(display);
            }
        }
    }
    return 0;
}