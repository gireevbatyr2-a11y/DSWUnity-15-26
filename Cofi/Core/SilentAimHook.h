#ifndef SilentAimHook_h
#define SilentAimHook_h

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// True silent aim: the fire path gets our rotation, the camera keeps its own.
//
// OB56 dump (UnityFramework.bin, 1.135.1):
//   OJEPLDGCFEF.GLCEGCPGICB(weapon)  0x69800e0
//     0x6980208  bl JNHPMNJDKEN.LBACAFGIFJF   ; aim-info from the object pool
//     0x698021c  bl Player.GetAimRotation     ; camera quaternion  <- patched
//     0x69802f0  bl NCDPPPKFHHO.MOPLNHJHDOH   ; raycast, writes info 0x34/0x40
// The shot therefore samples the camera exactly once per shot, inside this
// function. The 4-byte call is redirected to a stub that returns the quaternion
// we keep in the code page, so the camera is never touched and nothing races.
bool SilentAimHookInstall(uint64_t unityBase);
bool SilentAimHookEnsureInstalled(void);
void SilentAimHookUninstall(void);
bool SilentAimHookActive(void);
bool SilentAimHookSetQuaternion(float x, float y, float z, float w);
bool SilentAimHookVerify(void);

#ifdef __cplusplus
}
#endif

#endif /* SilentAimHook_h */
