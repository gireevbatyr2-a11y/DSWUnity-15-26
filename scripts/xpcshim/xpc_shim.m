// scripts/xpcshim/xpc_shim.m — forward the XPC calls the app makes to the real
// libxpc. The theos iPhoneOS SDK ships no xpc headers or stubs, but every iOS
// process has libxpc loaded from the shared cache, so dlopen + dlsym gives the
// same objects XPF creates and the same behaviour a macOS build gets.
//
// Do NOT back these with Foundation collections: XPF hands back a real
// xpc_dictionary, and treating it as an NSDictionary traps with an
// unrecognized selector inside xpc_dictionary_apply (BUG-089).

#include "xpc/xpc.h"
#include <dlfcn.h>
#include <stdio.h>

typedef xpc_object_t (*fn_create_empty)(void);
typedef xpc_object_t (*fn_create)(const void *, const void **, size_t);
typedef void (*fn_set_uint64)(xpc_object_t, const char *, uint64_t);
typedef void (*fn_apply)(xpc_object_t, bool (^)(const char *, xpc_object_t));
typedef xpc_type_t (*fn_get_type)(xpc_object_t);
typedef uint64_t (*fn_get_uint64)(xpc_object_t, const char *);
typedef uint64_t (*fn_uint64_value)(xpc_object_t);
typedef void (*fn_release)(xpc_object_t);

static void *g_xpc_handle;
static int g_xpc_handle_tried;

static void *xpc_symbol(const char *name) {
    if (!g_xpc_handle_tried) {
        g_xpc_handle_tried = 1;
        const char *paths[] = {
            "/usr/lib/libxpc.dylib",
            "/usr/lib/system/libxpc.dylib",
            "libxpc.dylib",
        };
        for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]) && !g_xpc_handle; i++) {
            g_xpc_handle = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
        }
        if (!g_xpc_handle) {
            fprintf(stderr, "[xpc] libxpc unavailable: %s\n", dlerror());
        }
    }
    return g_xpc_handle ? dlsym(g_xpc_handle, name) : NULL;
}

xpc_object_t xpc_dictionary_create_empty(void) {
    fn_create_empty f = (fn_create_empty)xpc_symbol("xpc_dictionary_create_empty");
    if (f) return f();
    fn_create legacy = (fn_create)xpc_symbol("xpc_dictionary_create");
    return legacy ? legacy(NULL, NULL, 0) : NULL;
}

void xpc_dictionary_set_uint64(xpc_object_t dict, const char *key, uint64_t value) {
    fn_set_uint64 f = (fn_set_uint64)xpc_symbol("xpc_dictionary_set_uint64");
    if (f && dict && key) f(dict, key, value);
}

void xpc_dictionary_apply(xpc_object_t dict, bool (^applier)(const char *key, xpc_object_t value)) {
    fn_apply f = (fn_apply)xpc_symbol("xpc_dictionary_apply");
    if (f && dict && applier) f(dict, applier);
}

xpc_type_t xpc_get_type(xpc_object_t object) {
    fn_get_type f = (fn_get_type)xpc_symbol("xpc_get_type");
    return (f && object) ? f(object) : NULL;
}

bool xpc_object_is_uint64(xpc_object_t object) {
    fn_get_type f = (fn_get_type)xpc_symbol("xpc_get_type");
    xpc_type_t *token = (xpc_type_t *)xpc_symbol("_xpc_type_uint64");
    return (f && token && object) ? f(object) == *token : false;
}

uint64_t xpc_dictionary_get_uint64(xpc_object_t dict, const char *key) {
    fn_get_uint64 f = (fn_get_uint64)xpc_symbol("xpc_dictionary_get_uint64");
    return (f && dict && key) ? f(dict, key) : 0;
}

uint64_t xpc_uint64_get_value(xpc_object_t object) {
    fn_uint64_value f = (fn_uint64_value)xpc_symbol("xpc_uint64_get_value");
    return (f && object) ? f(object) : 0;
}

void xpc_release(xpc_object_t object) {
    fn_release f = (fn_release)xpc_symbol("xpc_release");
    if (f && object) f(object);
}

// Identity token kept for source compatibility with XPC_TYPE_UINT64.
_xpc_type_s _xpc_shim_type_uint64 = {0};
