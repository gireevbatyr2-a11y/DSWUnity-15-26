// scripts/xpcshim/xpc.h — XPC declarations for Linux builds.
//
// The theos iPhoneOS SDKs ship no XPC headers or stubs, but XPF
// (Cofi/XPF/src/xpf.c) and the app-side patchfinder only use a tiny dictionary
// surface: create_empty / set_uint64 / apply / get_type / release.
// xpc_shim.m forwards those to the real libxpc through dlopen/dlsym, so the
// objects are the same ones XPF creates. macOS CI links the real libxpc and
// never compiles the shim.
//
// NOTE: -I scripts/xpcshim must come before the sysroot in the Linux
// build script so this header shadows nothing on macOS.

#ifndef XPC_SHIM_H
#define XPC_SHIM_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void *xpc_object_t;
typedef struct _xpc_type_s { unsigned long long _xpc_shim_unused; } _xpc_type_s;
typedef _xpc_type_s *xpc_type_t;
typedef uint64_t xpc_u;

extern _xpc_type_s _xpc_shim_type_uint64;
#define XPC_TYPE_UINT64 ((xpc_type_t)&_xpc_shim_type_uint64)

xpc_object_t xpc_dictionary_create_empty(void);
void xpc_dictionary_set_uint64(xpc_object_t dict, const char *key, uint64_t value);
void xpc_dictionary_apply(xpc_object_t dict, bool (^applier)(const char *key, xpc_object_t value));
xpc_type_t xpc_get_type(xpc_object_t object);
bool xpc_object_is_uint64(xpc_object_t object);
uint64_t xpc_dictionary_get_uint64(xpc_object_t dict, const char *key);
uint64_t xpc_uint64_get_value(xpc_object_t object);
void xpc_release(xpc_object_t object);

#ifdef __cplusplus
}
#endif

#endif /* XPC_SHIM_H */
