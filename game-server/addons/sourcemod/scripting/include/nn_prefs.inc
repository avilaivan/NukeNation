/**
 * Nuke Nation - estados de módulos VIP (reemplazo directo de las cookies de clientprefs)
 *
 * Cada módulo sigue funcionando desde memoria igual que antes. Este include:
 *  - Lee el estado desde nn_vip_estados (MySQL, ya cargado en memoria) y si todavía no
 *    está, desde la cookie local de clientprefs (respaldo instantáneo).
 *  - Guarda cada cambio en las dos: cookie local + MySQL (en segundo plano).
 *  - Avisa al módulo (NNP_OnClientLoaded) cuando llega el estado de MySQL o un cambio
 *    hecho desde la web, para que actualice el color sin reconectar.
 *
 * Si nn_vip_estados no está cargado, el módulo funciona exactamente como antes (solo clientprefs).
 *
 * Uso en el módulo (reemplazos):
 *   RegClientCookie        -> NNP_Reg
 *   GetClientCookie        -> NNP_Get
 *   SetClientCookie        -> NNP_Set
 *   AreClientCookiesCached -> NNP_IsReady
 *   OnClientCookiesCached  -> NNP_OnClientLoaded   (la función del módulo que lee los valores)
 */
#if defined _nn_prefs_included
  #endinput
#endif
#define _nn_prefs_included

#include <clientprefs>

#define NNP_MAX_COOKIES 8

native int NNP_Register(const char[] name);
native bool NNP_GetValue(int client, const char[] name, char[] buffer, int maxlen);
native void NNP_SetValue(int client, const char[] name, const char[] value);
native bool NNP_IsLoaded(int client);

public SharedPlugin __pl_nn_vip_estados = {
    name = "nn_vip_estados",
    file = "nn_vip_estados.smx",
    required = 0,
};

public void __pl_nn_vip_estados_SetNTVOptional() {
    MarkNativeAsOptional("NNP_Register");
    MarkNativeAsOptional("NNP_GetValue");
    MarkNativeAsOptional("NNP_SetValue");
    MarkNativeAsOptional("NNP_IsLoaded");
}

Handle g_hNNPCookie[NNP_MAX_COOKIES];
char g_sNNPName[NNP_MAX_COOKIES][40];
int g_iNNPCount = 0;

stock bool NNP_Available() {
    return LibraryExists("nn_vip_estados") && GetFeatureStatus(FeatureType_Native, "NNP_GetValue") == FeatureStatus_Available;
}

stock int NNP_Index(Handle cookie) {
    for (int i = 0; i < g_iNNPCount; i++) {
        if (g_hNNPCookie[i] == cookie) return i;
    }
    return -1;
}

// Igual que RegClientCookie: devuelve la cookie local (respaldo) y anota el nombre para MySQL
stock Handle NNP_Reg(const char[] name, const char[] description, CookieAccess access) {
    Handle cookie = RegClientCookie(name, description, access);
    if (NNP_Index(cookie) == -1 && g_iNNPCount < NNP_MAX_COOKIES) {
        g_hNNPCookie[g_iNNPCount] = cookie;
        strcopy(g_sNNPName[g_iNNPCount], sizeof(g_sNNPName[]), name);
        g_iNNPCount++;
    }
    if (NNP_Available()) NNP_Register(name);
    return cookie;
}

// Igual que GetClientCookie: primero el estado de MySQL (en memoria), si no la cookie local
stock void NNP_Get(int client, Handle cookie, char[] buffer, int maxlen) {
    int idx = NNP_Index(cookie);
    if (idx != -1 && NNP_Available()) {
        NNP_Register(g_sNNPName[idx]);
        if (NNP_GetValue(client, g_sNNPName[idx], buffer, maxlen)) return;
    }
    if (AreClientCookiesCached(client)) {
        GetClientCookie(client, cookie, buffer, maxlen);
    } else {
        buffer[0] = '\0';
    }
}

// Igual que SetClientCookie: guarda en la cookie local y en MySQL (sin esperar)
stock void NNP_Set(int client, Handle cookie, const char[] value) {
    SetClientCookie(client, cookie, value);
    int idx = NNP_Index(cookie);
    if (idx != -1 && NNP_Available()) NNP_SetValue(client, g_sNNPName[idx], value);
}

// MySQL ya tiene TODOS los valores de este módulo para el jugador
stock bool NNP_HasAllMySQL(int client) {
    if (g_iNNPCount == 0 || !NNP_Available() || !NNP_IsLoaded(client)) return false;
    char tmp[8];
    for (int i = 0; i < g_iNNPCount; i++) {
        NNP_Register(g_sNNPName[i]);
        if (!NNP_GetValue(client, g_sNNPName[i], tmp, sizeof(tmp))) return false;
    }
    return true;
}

// Listo cuando hay datos reales: la cookie local (instantánea) o MySQL con todos los valores.
// Nunca se arranca "vacío", así no se pisa lo guardado con el color por defecto.
stock bool NNP_IsReady(int client) {
    return AreClientCookiesCached(client) || NNP_HasAllMySQL(client);
}

// Registra los nombres en el plugin central aunque se haya cargado después que el módulo
public void OnAllPluginsLoaded() {
    if (!NNP_Available()) return;
    for (int i = 0; i < g_iNNPCount; i++) NNP_Register(g_sNNPName[i]);
}

// Llegó la cookie local
public void OnClientCookiesCached(int client) {
    NNP_OnClientLoaded(client);
}

// Llegó el estado de MySQL, o un cambio hecho desde la web
public void NNP_OnClientStateLoaded(int client) {
    if (client > 0 && client <= MaxClients && IsClientInGame(client) && NNP_IsReady(client)) NNP_OnClientLoaded(client);
}
