#include <sourcemod>
#include <clientprefs>
#include <nn_prefs>
#include <vip_system>
#include <ccc>
#include <adminmenu>

#pragma newdecls required
#pragma semicolon 1

/**
 * @section Constants
 */
#define PLUGIN_DESCRIPTION  "Menu for editing colors/prefix in chat for Elite/Mitico VIPs"
#define PLUGIN_VERSION      "2.2"
#define PLUGIN_AUTHOR       "Botsi, adapted for custom VIP plugin"
#define PLUGIN_NAME         "[VIP] Custom Chat Colors"
#define PLUGIN_URL          ""

#define UNIXTIME            GetTime()
#define SZFS(%0)            %0, sizeof(%0)
#define SZFA(%0,%1)         %0[%1], sizeof(%0[])
#define SGT(%0)             SetGlobalTransTarget(%0)
#define CID(%0)             GetClientOfUserId(%0)
#define CUD(%0)             GetClientUserId(%0)
#define IsEmptyString(%0)   %0[0] == 0

#define PMP                 PLATFORM_MAX_PATH
#define MTL                 MAX_TARGET_LENGTH
#define MPL                 MAXPLAYERS
#define MCL                 MaxClients

#define nullvct             NULL_VECTOR
#define nullstr             NULL_STRING
#define nullptr             null

stock const char g_szVIPEnabler[]       = "CCC_Enabler";
stock const char g_szVIPSettings[]      = "CCC_Settings";
stock const char g_szVIPPermission[]    = "CCC";

stock const char g_szCookiesNames[][]   = {"VIP_CCC_Prefix", "VIP_CCC_ChatColor", "VIP_CCC_NameColor", "VIP_CCC_PrefixColor", "VIP_CCC_LastVIPDetect", "VIP_CCC_Enabled"};
stock const char g_szCookiesDescs[][]   = {"[VIP CCC] Storage for Prefix", "[VIP CCC] Storage for Chat Color", "[VIP CCC] Storage for Name Color", "[VIP CCC] Storage for Prefix Color", "[VIP CCC] Storage for Timestamp last detecting as VIP.", "[VIP CCC] Storage for Enable state."};

#define PREFIX          0
#define CHATCOLOR       1
#define NAMECOLOR       2
#define PREFIXCOLOR     3
#define LASTVIPDETECT   4
#define ENABLED         5

#define RED             0
#define GREEN           1
#define BLUE            2
#define ALPHA           3

/**
 * @section Global Variables
 */
Handle          g_hCookies[6];              /**< Handle Cookies Storage */
Handle          g_hPresets;                 /**< Color Presets */

bool            g_bCookiesReady[MPL+1];     /**< ClientPrefs cache state */
bool            g_bChatEnabled[MPL+1];
char            g_szPrefix[MPL+1][32];      /**< Current Player Prefix */
int             g_iCPrefix[MPL+1];          /**< Current Player Prefix Color */
int             g_iCChat[MPL+1];            /**< Current Player Chat Text Color */
int             g_iCName[MPL+1];            /**< Current Player Name Color */

CCC_ColorType   g_eType[MPL+1];             /**< Current selected color type */
int             g_iSelectedColor[MPL+1][3]; /**< Current selected color */
bool            g_bListenChat[MPL+1];       /**< Listen client chat for saving prefix? */

/**
 * @section Plugin Information
 */
public Plugin myinfo = {
    description = PLUGIN_DESCRIPTION,
    version     = PLUGIN_VERSION,
    author      = PLUGIN_AUTHOR,
    name        = PLUGIN_NAME,
    url         = PLUGIN_URL
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max) {
    CreateNative("VIP_CCC_DisplayMenu", Native_VIP_CCC_DisplayMenu);
    RegPluginLibrary("vip_ccc");
    return APLRes_Success;
}

/**
 * @section Generic Events
 */
public void OnPluginStart() {
    LoadTranslations("vip_ccc.phrases");
    if (!TranslationPhraseExists("CCC_Main_Title")) {
        LogError("[VIP CCC] Error: Traducción CCC_Main_Title no encontrada");
    }

    // Create Cookies Storage
    for (int i = 0; i < 6; i++) {
        g_hCookies[i] = NNP_Reg(g_szCookiesNames[i], g_szCookiesDescs[i], CookieAccess_Private);
    }

    // For presets
    g_hPresets = CreateTrie();

    // Hook chat
    if (!AddCommandListener(OnSayHook, "say")) {
        SetFailState("AddCommandListener() feature not available on this game.");
    }

    RegConsoleCmd("sm_ccc", Command_CCC, "Abre el menú de configuración de colores y prefijo para VIPs Elite/Mítico");

    // Create convar and config
    CreateConVar("sm_vip_ccc_autoclean", "30", "Días para bloquear acceso al prefijo por inactividad (0 = desactivado)");
    AutoExecConfig(true, "CustomChatColors", "vip");

    // Register admin menu
    TopMenu hTopMenu;
    if (LibraryExists("adminmenu") && ((hTopMenu = GetAdminTopMenu()) != null)) {
        hTopMenu.AddItem("sm_vip_ccc_menu", AdminMenu_VIPSettings, INVALID_TOPMENUOBJECT, "sm_vip_ccc_menu", ADMFLAG_CUSTOM1);
    }

    // Soporte para recarga en caliente (sm plugins reload)
    for (int i = 1; i <= MaxClients; i++) {
        ResetClientVars(i);
        if (IsClientInGame(i) && !IsFakeClient(i) && NNP_IsReady(i)) {
            NNP_OnClientLoaded(i);
        }
    }
}

public void OnMapStart() {
    static Handle hSMC = null;
    static char szPath[PMP];

    if (hSMC == null) {
        hSMC = SMC_CreateParser();
        SMC_SetReaders(hSMC, OnNewSection, OnKeyValues, OnEndSection);
    }
    if (IsEmptyString(szPath)) {
        BuildPath(Path_SM, szPath, sizeof(szPath), "data/vip/modules/CustomChatColors.presets.cfg");
    }
    if (!FileExists(szPath)) {
        LogError("[VIP CCC] No se encontró el archivo de presets en %s. Presets bloqueados.", szPath);
        return;
    }

    ClearTrie(g_hPresets);
    SMCError eError = SMC_ParseFile(hSMC, szPath);
    if (eError != SMCError_Okay) {
        char error[255];
        SMC_GetErrorString(eError, error, sizeof(error));
        LogError("[VIP CCC] No se pudo parsear el archivo %s. Error: %s (Código: %d)", szPath, error, eError);
        return;
    }

    CreateTimer(3.0, Timer_ReloadColors);
}

public Action Timer_ReloadColors(Handle hTimer) {
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            AplicarEstadoVIP(i);
        }
    }
    return Plugin_Stop;
}

/**
 * @section VIP Validation & Sync
 */
void ResetClientVars(int client) {
    g_bCookiesReady[client] = false;
    g_bChatEnabled[client] = false;
    g_szPrefix[client][0] = '\0';
    g_iCPrefix[client] = -1;
    g_iCChat[client] = -1;
    g_iCName[client] = -1;
    g_bListenChat[client] = false;
    for (int i = 0; i < 3; i++) {
        g_iSelectedColor[client][i] = 0;
    }
}

bool IsClientEliteVIP(int client) {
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

    if (!IsClientEliteVIP(client)) {
        Reset(client);
        return;
    }

    if (g_bChatEnabled[client]) {
        Reload(client);
    } else {
        Reset(client);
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

    g_bChatEnabled[client] = (GetClientCookieInt(client, g_hCookies[ENABLED], 0) != 0);
    NNP_Get(client, g_hCookies[PREFIX], g_szPrefix[client], sizeof(g_szPrefix[]));
    g_iCChat[client] = GetClientCookieInt(client, g_hCookies[CHATCOLOR], -1);
    g_iCName[client] = GetClientCookieInt(client, g_hCookies[NAMECOLOR], -1);
    g_iCPrefix[client] = GetClientCookieInt(client, g_hCookies[PREFIXCOLOR], -1);

    g_bCookiesReady[client] = true;
    AplicarEstadoVIP(client);
}

public void OnClientDisconnect(int client) {
    if (client > 0 && client <= MaxClients) {
        ResetClientVars(client);
    }
}

/**
 * @section Menu Integration
 */
public void AdminMenu_VIPSettings(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayOption) {
        Format(buffer, maxlength, "%T", "CCC_Main_Title", param);
    } else if (action == TopMenuAction_SelectOption) {
        if (IsClientEliteVIP(param)) {
            Menu_RenderMain(param);
        } else {
            PrintToChat(param, "[VIP] Debes ser VIP Elite o Mítico para usar esta función.");
        }
    }
}

/**
 * @section Menu Renderers
 */
public void Menu_RenderMain(int client) {
    Menu hMenu = new Menu(Menu_MainHandler);
    if (hMenu == null) {
        LogError("[VIP CCC] No se pudo crear el menú para %N", client);
        return;
    }

    char title[128];
    if (TranslationPhraseExists("CCC_Main_Title")) {
        FormatEx(title, sizeof(title), "%T\n ", "CCC_Main_Title", client);
    } else {
        strcopy(title, sizeof(title), "Configurar Colores y Prefijo VIP");
        LogError("[VIP CCC] Traducción CCC_Main_Title no encontrada para %N", client);
    }
    SetMenuTitle(hMenu, title);

    char szBuffer[64];
    if (TranslationPhraseExists("CCC_Item_PrefixSetup")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_PrefixSetup", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Configurar Prefijo");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_PrefixColorSetup")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_PrefixColorSetup", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Configurar Color del Prefijo");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_NameColorSetup")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_NameColorSetup", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Configurar Color del Nombre");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_TextColorSetup")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_TextColorSetup", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Configurar Color del Chat");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists(g_bChatEnabled[client] ? "CCC_Disable" : "CCC_Enable")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", g_bChatEnabled[client] ? "CCC_Disable" : "CCC_Enable", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), g_bChatEnabled[client] ? "Deshabilitar Colores/Prefijo" : "Habilitar Colores/Prefijo");
    }
    AddMenuItem(hMenu, "toggle", szBuffer, ITEMDRAW_DEFAULT);

    SetMenuExitBackButton(hMenu, true);
    SetMenuExitButton(hMenu, true);
    DisplayMenu(hMenu, client, MENU_TIME_FOREVER);
}

void Menu_SetupPrefix(int client) {
    g_bListenChat[client] = true;

    Menu hMenu = new Menu(Menu_PrefixHandler);
    if (hMenu == null) {
        LogError("[VIP CCC] No se pudo crear el menú SetupPrefix para %N", client);
        return;
    }

    char title[128];
    if (TranslationPhraseExists("CCC_Item_PrefixSetup")) {
        FormatEx(title, sizeof(title), "%T\n ", "CCC_Item_PrefixSetup", client);
    } else {
        strcopy(title, sizeof(title), "Configurar Prefijo");
        LogError("[VIP CCC] Traducción CCC_Item_PrefixSetup no encontrada para %N", client);
    }
    SetMenuTitle(hMenu, title);

    char szBuffer[256];
    if (TranslationPhraseExists("CCC_Help_PrefixSetup_1")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Help_PrefixSetup_1", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Escribe tu prefijo en el chat (máx. 32 caracteres).");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DISABLED);

    if (TranslationPhraseExists("CCC_Help_PrefixSetup_2")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Help_PrefixSetup_2", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Usa !cancel para cancelar.");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DISABLED);

    SetMenuExitBackButton(hMenu, true);
    SetMenuExitButton(hMenu, false);
    DisplayMenu(hMenu, client, MENU_TIME_FOREVER);
}

void Menu_SetupColor(int client) {
    Menu hMenu = new Menu(Menu_ColorHandler);
    if (hMenu == null) {
        LogError("[VIP CCC] No se pudo crear el menú SetupColor para %N", client);
        return;
    }

    char szBuffer[256];
    char title[128];
    switch (g_eType[client]) {
        case CCC_TagColor: {
            if (TranslationPhraseExists("CCC_Item_PrefixColorSetup")) {
                FormatEx(title, sizeof(title), "%T\n ", "CCC_Item_PrefixColorSetup", client);
            } else {
                strcopy(title, sizeof(title), "Configurar Color del Prefijo");
                LogError("[VIP CCC] Traducción CCC_Item_PrefixColorSetup no encontrada para %N", client);
            }
        }
        case CCC_NameColor: {
            if (TranslationPhraseExists("CCC_Item_NameColorSetup")) {
                FormatEx(title, sizeof(title), "%T\n ", "CCC_Item_NameColorSetup", client);
            } else {
                strcopy(title, sizeof(title), "Configurar Color del Nombre");
                LogError("[VIP CCC] Traducción CCC_Item_NameColorSetup no encontrada para %N", client);
            }
        }
        case CCC_ChatColor: {
            if (TranslationPhraseExists("CCC_Item_TextColorSetup")) {
                FormatEx(title, sizeof(title), "%T\n ", "CCC_Item_TextColorSetup", client);
            } else {
                strcopy(title, sizeof(title), "Configurar Color del Chat");
                LogError("[VIP CCC] Traducción CCC_Item_TextColorSetup no encontrada para %N", client);
            }
        }
    }
    SetMenuTitle(hMenu, title);

    if (TranslationPhraseExists("CCC_Item_Red")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Red", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Rojo");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_Green")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Green", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Verde");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_Blue")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T\n ", "CCC_Item_Blue", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Azul\n ");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_Save")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Save", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Guardar");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_Presets")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Presets", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Presets de Colores");
    }
    AddMenuItem(hMenu, "", szBuffer, (GetTrieSize(g_hPresets) == 0) ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);

    if (TranslationPhraseExists("CCC_Item_Reset")) {
        FormatEx(szBuffer, sizeof(szBuffer), "%T\n ", "CCC_Item_Reset", client);
    } else {
        strcopy(szBuffer, sizeof(szBuffer), "Restablecer\n ");
    }
    AddMenuItem(hMenu, "", szBuffer, ITEMDRAW_DEFAULT);

    SetMenuExitBackButton(hMenu, true);
    SetMenuExitButton(hMenu, false);
    DisplayMenu(hMenu, client, MENU_TIME_FOREVER);
}

void Menu_RenderColorizer(int client, int colorType) {
    Menu hMenu = new Menu(Menu_ColorizerHandler);
    char szBuffer[256], szColor[2];

    switch (colorType) {
        case RED:   FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_TitleColorizer_RED", client), szColor[0] = 'R';
        case GREEN: FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_TitleColorizer_GREEN", client), szColor[0] = 'G';
        case BLUE:  FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_TitleColorizer_BLUE", client), szColor[0] = 'B';
    }

    SetMenuTitle(hMenu, "%s (%T: %d)\n ", szBuffer, "CCC_TitleColorizer_Consistency", client, g_iSelectedColor[client][colorType]);
    szColor[1] = 0;

    int iColor = g_iSelectedColor[client][colorType];
    int iRenderUp = (iColor == 255) ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT;
    int iRenderDown = (iColor == 0) ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT;

    FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Up", client, 1);
    AddMenuItem(hMenu, szColor, szBuffer, iRenderUp);

    FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Up", client, 10);
    AddMenuItem(hMenu, szColor, szBuffer, iRenderUp);

    FormatEx(szBuffer, sizeof(szBuffer), "%T\n ", "CCC_Item_UpMAX", client);
    AddMenuItem(hMenu, szColor, szBuffer, iRenderUp);

    FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Down", client, 1);
    AddMenuItem(hMenu, szColor, szBuffer, iRenderDown);

    FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_Down", client, 10);
    AddMenuItem(hMenu, szColor, szBuffer, iRenderDown);

    FormatEx(szBuffer, sizeof(szBuffer), "%T", "CCC_Item_DownMAX", client);
    AddMenuItem(hMenu, szColor, szBuffer, iRenderDown);

    SetMenuExitBackButton(hMenu, true);
    SetMenuExitButton(hMenu, false);
    DisplayMenu(hMenu, client, MENU_TIME_FOREVER);
}

void Menu_RenderPresets(int client) {
    int iLength = GetTrieSize(g_hPresets);
    if (iLength == 0) {
        PrintToChat(client, "\x04[VIP] \x01%t", "CCC_Text_NoAvailablePresets");
        Menu_SetupColor(client);
        return;
    }

    Menu hMenu = new Menu(Menu_PresetsHandler);
    if (hMenu == null) {
        LogError("[VIP CCC] No se pudo crear el menú de presets para %N", client);
        return;
    }

    char title[128];
    if (TranslationPhraseExists("CCC_Text_SelectPreset")) {
        FormatEx(title, sizeof(title), "%T\n ", "CCC_Text_SelectPreset", client);
    } else {
        strcopy(title, sizeof(title), "Seleccionar un Preset de Color");
        LogError("[VIP CCC] Traducción CCC_Text_SelectPreset no encontrada para %N", client);
    }
    SetMenuTitle(hMenu, title);

    char szBuffer[2][64];
    int iColor;
    Handle hSnap = CreateTrieSnapshot(g_hPresets);
    for (int i = 0; i < iLength; i++) {
        GetTrieSnapshotKey(hSnap, i, szBuffer[0], sizeof(szBuffer[]));
        GetTrieValue(g_hPresets, szBuffer[0], iColor);
        IntToString(iColor, szBuffer[1], sizeof(szBuffer[]));
        AddMenuItem(hMenu, szBuffer[1], szBuffer[0], ITEMDRAW_DEFAULT);
    }

    delete hSnap;
    SetMenuExitBackButton(hMenu, true);
    SetMenuExitButton(hMenu, false);
    DisplayMenu(hMenu, client, MENU_TIME_FOREVER);
}

/**
 * @section Menu Callbacks
 */
public int Menu_MainHandler(Menu hMenu, MenuAction action, int param1, int param2) {
    switch (action) {
        case MenuAction_Select: {
            if (param2 == 4) { // Toggle Enable/Disable
                g_bChatEnabled[param1] = !g_bChatEnabled[param1];
                SetClientCookieInt(param1, g_hCookies[ENABLED], g_bChatEnabled[param1] ? 1 : 0);

                char msg[128];
                if (g_bChatEnabled[param1] && TranslationPhraseExists("CCC_Enable")) {
                    FormatEx(msg, sizeof(msg), "\x04[VIP] \x01%T", "CCC_Enable", param1);
                } else if (!g_bChatEnabled[param1] && TranslationPhraseExists("CCC_Disable")) {
                    FormatEx(msg, sizeof(msg), "\x04[VIP] \x01%T", "CCC_Disable", param1);
                } else {
                    strcopy(msg, sizeof(msg), g_bChatEnabled[param1] ? "\x04[VIP] \x01Colores/Prefijo habilitados" : "\x04[VIP] \x01Colores/Prefijo deshabilitados");
                    LogError("[VIP CCC] Traducción %s no encontrada para %N", g_bChatEnabled[param1] ? "CCC_Enable" : "CCC_Disable", param1);
                }

                if (g_bChatEnabled[param1]) {
                    Setup(param1);
                } else {
                    Reset(param1);
                }
                PrintToChat(param1, msg);
                Menu_RenderMain(param1);
            } else if (param2 == 0) {
                Menu_SetupPrefix(param1);
            } else {
                g_eType[param1] = view_as<CCC_ColorType>(param2 - 1);
                int iColor;
                switch (g_eType[param1]) {
                    case CCC_ChatColor: iColor = g_iCChat[param1];
                    case CCC_NameColor: iColor = g_iCName[param1];
                    case CCC_TagColor:  iColor = g_iCPrefix[param1];
                }

                if (iColor == -1) {
                    for (int i = 0; i < 3; i++) {
                        g_iSelectedColor[param1][i] = 0;
                    }
                } else {
                    Kruzya_DEC2RGB(iColor, g_iSelectedColor[param1][0], g_iSelectedColor[param1][1], g_iSelectedColor[param1][2]);
                }

                Menu_SetupColor(param1);
            }
        }

        case MenuAction_Cancel: {
            if (param2 == MenuCancel_ExitBack) {
                FakeClientCommand(param1, "sm_vip");
            }
        }

        case MenuAction_End: {
            delete hMenu;
        }
    }
    return 0;
}

public int Menu_PrefixHandler(Menu hMenu, MenuAction action, int param1, int param2) {
    switch (action) {
        case MenuAction_Cancel: {
            if (param2 == MenuCancel_ExitBack) {
                g_bListenChat[param1] = false;
                Menu_RenderMain(param1);
            }
        }

        case MenuAction_End: {
            delete hMenu;
        }
    }
    return 0;
}

public int Menu_ColorHandler(Menu hMenu, MenuAction action, int param1, int param2) {
    switch (action) {
        case MenuAction_Cancel: {
            if (param2 == MenuCancel_ExitBack) {
                PrintToChat(param1, "\x04[VIP] \x01%t", "CCC_Text_AllChangesCancelled");
                for (int i = 0; i < 3; i++) {
                    g_iSelectedColor[param1][i] = 0;
                }
                Menu_RenderMain(param1);
            }
        }

        case MenuAction_Select: {
            switch (param2) {
                case 0: Menu_RenderColorizer(param1, RED);
                case 1: Menu_RenderColorizer(param1, GREEN);
                case 2: Menu_RenderColorizer(param1, BLUE);
                case 3: {
                    int iColor = Kruzya_RGB2DEC(g_iSelectedColor[param1][0], g_iSelectedColor[param1][1], g_iSelectedColor[param1][2]);
                    switch (g_eType[param1]) {
                        case CCC_ChatColor: {
                            g_iCChat[param1] = iColor;
                            SetClientCookieInt(param1, g_hCookies[CHATCOLOR], iColor);
                        }
                        case CCC_NameColor: {
                            g_iCName[param1] = iColor;
                            SetClientCookieInt(param1, g_hCookies[NAMECOLOR], iColor);
                        }
                        case CCC_TagColor: {
                            g_iCPrefix[param1] = iColor;
                            SetClientCookieInt(param1, g_hCookies[PREFIXCOLOR], iColor);
                        }
                    }

                    if (!g_bChatEnabled[param1]) {
                        g_bChatEnabled[param1] = true;
                        SetClientCookieInt(param1, g_hCookies[ENABLED], 1);
                    }

                    Reload(param1);
                    PrintToChat(param1, "\x04[VIP] \x01%t", "CCC_Text_AllChangesSaved");
                    Menu_RenderMain(param1);
                }
                case 4: {
                    Menu_RenderPresets(param1);
                }
                case 5: {
                    switch (g_eType[param1]) {
                        case CCC_ChatColor: {
                            g_iCChat[param1] = -1;
                            SetClientCookieInt(param1, g_hCookies[CHATCOLOR], -1);
                        }
                        case CCC_NameColor: {
                            g_iCName[param1] = -1;
                            SetClientCookieInt(param1, g_hCookies[NAMECOLOR], -1);
                        }
                        case CCC_TagColor: {
                            g_iCPrefix[param1] = -1;
                            SetClientCookieInt(param1, g_hCookies[PREFIXCOLOR], -1);
                        }
                    }
                    Reload(param1);
                    PrintToChat(param1, "\x04[VIP] \x01%t", "CCC_Text_ChangesReseted");
                    Menu_SetupColor(param1);
                }
            }
        }

        case MenuAction_End: {
            delete hMenu;
        }
    }
    return 0;
}

public int Menu_ColorizerHandler(Menu hMenu, MenuAction action, int param1, int param2) {
    switch (action) {
        case MenuAction_Cancel: {
            if (param2 == MenuCancel_ExitBack) {
                Menu_SetupColor(param1);
            }
        }

        case MenuAction_Select: {
            char szColor[2];
            GetMenuItem(hMenu, param2, szColor, sizeof(szColor));
            int iChange = (param2 > 2) ? -1 : 1;
            switch (param2) {
                case 0, 3: iChange *= 1;
                case 1, 4: iChange *= 10;
                case 2, 5: iChange *= 255;
            }

            int iColorType;
            switch (szColor[0]) {
                case 'R': iColorType = RED;
                case 'G': iColorType = GREEN;
                case 'B': iColorType = BLUE;
            }

            g_iSelectedColor[param1][iColorType] += iChange;
            if (g_iSelectedColor[param1][iColorType] > 255) {
                g_iSelectedColor[param1][iColorType] = 255;
            }
            if (g_iSelectedColor[param1][iColorType] < 0) {
                g_iSelectedColor[param1][iColorType] = 0;
            }

            Menu_RenderColorizer(param1, iColorType);
        }

        case MenuAction_End: {
            delete hMenu;
        }
    }
    return 0;
}

public int Menu_PresetsHandler(Menu hMenu, MenuAction action, int param1, int param2) {
    switch (action) {
        case MenuAction_Cancel: {
            if (param2 == MenuCancel_ExitBack) {
                Menu_SetupColor(param1);
            }
        }

        case MenuAction_Select: {
            char szBuffer[2][64];
            GetMenuItem(hMenu, param2, szBuffer[0], sizeof(szBuffer[]), _, szBuffer[1], sizeof(szBuffer[]));
            PrintToChat(param1, "\x04[VIP] \x01%t", "CCC_Text_PresetInstalled", szBuffer[1]);
            int iColor = StringToInt(szBuffer[0]);

            switch (g_eType[param1]) {
                case CCC_ChatColor: {
                    g_iCChat[param1] = iColor;
                    SetClientCookieInt(param1, g_hCookies[CHATCOLOR], iColor);
                }
                case CCC_NameColor: {
                    g_iCName[param1] = iColor;
                    SetClientCookieInt(param1, g_hCookies[NAMECOLOR], iColor);
                }
                case CCC_TagColor: {
                    g_iCPrefix[param1] = iColor;
                    SetClientCookieInt(param1, g_hCookies[PREFIXCOLOR], iColor);
                }
            }

            if (!g_bChatEnabled[param1]) {
                g_bChatEnabled[param1] = true;
                SetClientCookieInt(param1, g_hCookies[ENABLED], 1);
            }

            Reload(param1);
            Menu_RenderMain(param1);
        }

        case MenuAction_End: {
            delete hMenu;
        }
    }
    return 0;
}

/**
 * @section Setup Color
 */
void Setup(int client) {
    if (!IsClientInGame(client)) {
        return;
    }

    if (IsEmptyString(g_szPrefix[client])) {
        strcopy(g_szPrefix[client], sizeof(g_szPrefix[]), "");
    } else {
        CCC_SetTag(client, g_szPrefix[client]);
    }

    int iPrefixColor = g_iCPrefix[client];
    int iChatColor = g_iCChat[client];
    int iNameColor = g_iCName[client];

    if (iPrefixColor == -1) {
        CCC_ResetColor(client, CCC_TagColor);
    } else {
        CCC_SetColor(client, CCC_TagColor, iPrefixColor, false);
    }

    if (iChatColor == -1) {
        CCC_ResetColor(client, CCC_ChatColor);
    } else {
        CCC_SetColor(client, CCC_ChatColor, iChatColor, false);
    }

    if (iNameColor == -1) {
        CCC_ResetColor(client, CCC_NameColor);
    } else {
        CCC_SetColor(client, CCC_NameColor, iNameColor, false);
    }
}

void Reset(int client) {
    for (CCC_ColorType eCType; eCType <= CCC_ChatColor; eCType++) {
        CCC_ResetColor(client, eCType);
    }
    CCC_ResetTag(client);
}

void Reload(int client) {
    if (!IsClientEliteVIP(client)) {
        return;
    }

    if (g_bChatEnabled[client]) {
        Reset(client);
        Setup(client);
        if (strlen(g_szPrefix[client]) > 0) {
            CCC_SetTag(client, g_szPrefix[client]);
        }
    } else {
        Reset(client);
    }
}

/**
 * @section Config Parser
 */
public SMCResult OnNewSection(Handle hSMC, const char[] szSection, bool bOptQuotes) {
    return SMCParse_Continue;
}

public SMCResult OnEndSection(Handle hSMC) {
    return SMCParse_Continue;
}

public SMCResult OnKeyValues(Handle hSMC, const char[] szKey, const char[] szValue, bool bKeyQuotes, bool bValueQuotes) {
    SetTrieValue(g_hPresets, szKey, Kruzya_HEX2DEC(szValue), true);
    return SMCParse_Continue;
}

/**
 * @section Chat Hook
 */
public Action OnSayHook(int client, const char[] szCommand, int argc) {
    if (client <= 0 || client > MaxClients || !g_bListenChat[client]) {
        return Plugin_Continue;
    }

    char szBuffer[32];
    if (argc == 1) {
        GetCmdArg(1, szBuffer, sizeof(szBuffer) - 2);
    } else {
        GetCmdArgString(szBuffer, sizeof(szBuffer) - 2);
    }

    g_bListenChat[client] = false;
    TrimString(szBuffer);

    if (strcmp(szBuffer, "!cancel", false) == 0) {
        char msg[128];
        if (TranslationPhraseExists("CCC_Text_ActionCancelled")) {
            FormatEx(msg, sizeof(msg), "\x04[VIP] \x01%T", "CCC_Text_ActionCancelled", client);
        } else {
            strcopy(msg, sizeof(msg), "\x04[VIP] \x01Acción cancelada.");
            LogError("[VIP CCC] Traducción CCC_Text_ActionCancelled no encontrada para %N", client);
        }
        PrintToChat(client, msg);
    } else {
        int iByte = strcopy(g_szPrefix[client], sizeof(g_szPrefix[]), szBuffer);
        g_szPrefix[client][iByte] = ' ';
        g_szPrefix[client][iByte + 1] = 0;
        NNP_Set(client, g_hCookies[PREFIX], g_szPrefix[client]);

        if (!g_bChatEnabled[client]) {
            g_bChatEnabled[client] = true;
            SetClientCookieInt(client, g_hCookies[ENABLED], 1);
        }

        char msg[128];
        if (TranslationPhraseExists("CCC_Text_PrefixInstalled")) {
            FormatEx(msg, sizeof(msg), "\x04[VIP] \x01%T", "CCC_Text_PrefixInstalled", client);
        } else {
            strcopy(msg, sizeof(msg), "\x04[VIP] \x01Prefijo instalado correctamente.");
            LogError("[VIP CCC] Traducción CCC_Text_PrefixInstalled no encontrada para %N", client);
        }
        PrintToChat(client, msg);
        Reload(client);
    }

    Menu_RenderMain(client);
    return Plugin_Handled;
}

/**
 * @section Helper Functions
 */
int GetClientCookieInt(int client, Handle cookie, int defaultValue = -1) {
    char sValue[12];
    NNP_Get(client, cookie, sValue, sizeof(sValue));
    if (sValue[0] == '\0') {
        return defaultValue;
    }
    return StringToInt(sValue);
}

void SetClientCookieInt(int client, Handle cookie, int value) {
    char sValue[12];
    IntToString(value, sValue, sizeof(sValue));
    NNP_Set(client, cookie, sValue);
}

int Kruzya_RGB2DEC(int r, int g, int b) {
    return (r << 16) | (g << 8) | b;
}

void Kruzya_DEC2RGB(int color, int &r, int &g, int &b) {
    r = (color >> 16) & 0xFF;
    g = (color >> 8) & 0xFF;
    b = color & 0xFF;
}

int Kruzya_HEX2DEC(const char[] hex) {
    char cleanHex[7];
    strcopy(cleanHex, sizeof(cleanHex), hex);
    return StringToInt(cleanHex, 16);
}

public int Native_VIP_CCC_DisplayMenu(Handle plugin, int numParams) {
    int client = GetNativeCell(1);
    if (!IsClientInGame(client) || IsFakeClient(client)) {
        return ThrowNativeError(SP_ERROR_PARAM, "Cliente inválido o no en juego");
    }
    if (!IsClientEliteVIP(client)) {
        PrintToChat(client, "[VIP] Debes ser VIP Elite o Mítico para usar esta función.");
        return 0;
    }
    Menu_RenderMain(client);
    return 0;
}

public Action Command_CCC(int client, int args) {
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)) {
        return Plugin_Handled;
    }
    if (!IsClientEliteVIP(client)) {
        PrintToChat(client, "[VIP] Debes ser VIP Elite o Mítico para usar este menú.");
        return Plugin_Handled;
    }
    Menu_RenderMain(client);
    return Plugin_Handled;
}