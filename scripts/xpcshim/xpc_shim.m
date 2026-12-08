// scripts/xpcshim/xpc_shim.m — CFDictionary-backed XPC shim (Linux builds).
// See xpc.h for scope. Only the uint64-dictionary surface is provided.

#import "xpc/xpc.h"
#import <Foundation/Foundation.h>

// A dictionary maps NSString key -> NSNumber uint64 value. Every object
// handed back through apply IS the NSNumber, so xpc_get_type always
// reports XPC_TYPE_UINT64 — matching the only values ever stored here.

xpc_object_t xpc_dictionary_create_empty(void) {
    return (__bridge_retained xpc_object_t)[NSMutableDictionary dictionary];
}

void xpc_dictionary_set_uint64(xpc_object_t dict, const char *key, uint64_t value) {
    if (!dict || !key) return;
    NSMutableDictionary *d = (__bridge NSMutableDictionary *)dict;
    d[[NSString stringWithUTF8String:key]] = [NSNumber numberWithUnsignedLongLong:value];
}

void xpc_dictionary_apply(xpc_object_t dict, bool (^applier)(const char *key, xpc_object_t value)) {
    if (!dict || !applier) return;
    NSMutableDictionary *d = (__bridge NSMutableDictionary *)dict;
    // Snapshot the keys: the applier may mutate or release the dictionary.
    NSArray<NSString *> *keys = [[d allKeys] copy];
    for (NSString *k in keys) {
        NSNumber *v = d[k];
        if (!v) continue;
        const char *ck = [k UTF8String];
        if (!applier(ck, (__bridge xpc_object_t)v)) break;
    }
}

xpc_type_t xpc_get_type(xpc_object_t object) {
    (void)object;
    return XPC_TYPE_UINT64;
}

uint64_t xpc_dictionary_get_uint64(xpc_object_t dict, const char *key) {
    if (!dict || !key) return 0;
    NSDictionary *d = (__bridge NSDictionary *)dict;
    NSNumber *v = d[[NSString stringWithUTF8String:key]];
    return v ? [v unsignedLongLongValue] : 0;
}

uint64_t xpc_uint64_get_value(xpc_object_t object) {
    if (!object) return 0;
    NSNumber *v = (__bridge NSNumber *)object;
    return [v unsignedLongLongValue];
}

void xpc_release(xpc_object_t object) {
    if (!object) return;
    CFRelease(object);
}

// Definition for the type token (address is the identity, value irrelevant).
_xpc_type_s _xpc_shim_type_uint64 = {0};
