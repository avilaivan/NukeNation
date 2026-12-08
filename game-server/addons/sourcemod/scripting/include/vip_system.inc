/**
 * Natives del sistema VIP de Nuke Nation (sistemavipmysql.sp).
 * Copia para poder compilar los módulos VIP: debe coincidir con las firmas de sistemavipmysql.sp.
 */
#if defined _vip_system_included
  #endinput
#endif
#define _vip_system_included

native bool VIP_IsClientVIP(int client);
native void VIP_GetClientGroup(int client, char[] group, int maxlen);
native int VIP_GetClientExpires(int client);

forward Action VIP_OnClientCheck(int client, char[] group, int maxlen);
forward void VIP_OnClientLoaded(int client, bool isVIP, const char[] group);

public SharedPlugin __pl_vip_system = {
    name = "vip_system",
    file = "sistemavipmysql.smx",
#if defined REQUIRE_PLUGIN
    required = 1,
#else
    required = 0,
#endif
};
