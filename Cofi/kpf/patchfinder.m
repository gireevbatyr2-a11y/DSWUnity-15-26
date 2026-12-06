//
//  patchfinder.m
//  BlackSword
//
//  Created by seo on 3/26/26.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <xpf.h>
#import <errno.h>
#import <fcntl.h>
#import <unistd.h>

#import "patchfinder.h"
#import "../kexploit/krw.h"
#import "../kexploit/vnode.h"
#import "../kexploit/kutils.h"
#import "../LogTextView.h"
#import "../kexploit/offsets.h"
#import "../kexploit/kexploit_opa334.h"
#import "../utils/sandbox.h"
static void hexdump_file(const char *path, size_t max_bytes) {
    FILE *f = fopen(path, "rb");
    if (!f) return;
    unsigned char buf[16];
    size_t total = 0;
    while (total < max_bytes) {
        size_t n = fread(buf, 1, sizeof(buf), f);
        if (n == 0) break;
        printf("%08zx  ", total);
        for (size_t i = 0; i < n; i++) printf("%02x ", buf[i]);
        printf("\n");
        total += n;
    }
    fclose(f);
}

bool is_kernelcache_valid(NSString* kc) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:kc];
    NSData *data = [handle readDataOfLength:2];
    [handle closeFile];

    if (data.length == 2) {
        const uint8_t *bytes = data.bytes;
        if (bytes[0] == 0x30 && bytes[1] == 0x84) {
            return true;
        }
    }
    return false;
}

int grab_kernelcache(void)
{
    NSString *kc_path = [NSString stringWithFormat:@"/private/preboot/%s%@", get_bootManifestHash(), @"/System/Library/Caches/com.apple.kernelcaches/kernelcache"];
    NSString *kc_copysrc_path = @"/private/preboot/Cryptexes/OS/System/Library/CoreServices/RestoreVersion.plist";  // will temporary replaced with kernelcache data by modifying vnode->v_data
    NSString *kc_copydst_path = [NSString stringWithFormat:@"%@%@", NSHomeDirectory(), @"/Documents/kc"];
    
    unlink(kc_copydst_path.UTF8String);
    
    // Post-escape shortcut (iOS 15/16 path): once the sandbox is patched the
    // kernelcache can be read with plain file I/O — no vnode swap, no proc
    // anchor needed at all. If the direct open fails (perms), fall through
    // to the vnode->v_data swap below.
    if (check_sandbox_var_rw() == 0) {
        int src_fd = open(kc_path.UTF8String, O_RDONLY);
        if (src_fd >= 0) {
            int dst_fd = open(kc_copydst_path.UTF8String, O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (dst_fd >= 0) {
                char buf[4096];
                ssize_t n;
                while ((n = read(src_fd, buf, sizeof(buf))) > 0)
                    write(dst_fd, buf, n);
                close(dst_fd);
                close(src_fd);
                if (is_kernelcache_valid(kc_copydst_path)) {
                    printf("[kc] direct copy succeeded (sandbox-free)\n");
                    return 0;
                }
                printf("[kc] direct copy produced invalid data, falling back to vnode swap\n");
            } else {
                close(src_fd);
            }
        } else {
            printf("[kc] direct open failed (errno=%d), using vnode swap\n", errno);
        }
    }

    // iOS 15/16 have no /private/preboot/Cryptexes/OS - fall back to a file we own.
    // The open fd is only used as an anchor whose vnode->v_data gets temporarily
    // swapped to point at the kernelcache, so ANY readable file works.
    int kc_copysrc_fd = open(kc_copysrc_path.UTF8String, O_RDONLY);
    if (kc_copysrc_fd == -1) {
        printf("[kc] no Cryptex copysrc (%s), using our own file\n", kc_copysrc_path.UTF8String);
        NSString *own_copysrc = [NSString stringWithFormat:@"%@/Documents/kc_copysrc", NSHomeDirectory()];
        FILE *f = fopen(own_copysrc.UTF8String, "w");
        if (f) { fputs("copysrc", f); fclose(f); }
        kc_copysrc_path = own_copysrc;
        kc_copysrc_fd = open(kc_copysrc_path.UTF8String, O_RDONLY);
    }
    int kc_copydst_fd = open(kc_copydst_path.UTF8String, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    
    if (kc_copysrc_fd == -1 || kc_copydst_fd == -1) {
        printf("[-] grab_kernelcache: could not open copysrc/copydst (copysrc_fd=%d, dst_fd=%d)\n", kc_copysrc_fd, kc_copydst_fd);
        if (kc_copysrc_fd != -1) close(kc_copysrc_fd);
        if (kc_copydst_fd != -1) close(kc_copydst_fd);
        return -1;
    }
    
    uint64_t kc_copysrc_vnode = get_vnode_by_fd(kc_copysrc_fd);
    if (!is_kaddr_valid(kc_copysrc_vnode) || !is_kaddr_valid(kc_copysrc_vnode + off_vnode_v_data)) {
        printf("[-] grab_kernelcache: copysrc vnode invalid (0x%llx)\n", kc_copysrc_vnode);
        close(kc_copysrc_fd);
        close(kc_copydst_fd);
        return -1;
    }
    uint64_t kc_copysrc_v_data = kread64(kc_copysrc_vnode + off_vnode_v_data);
    
    NSString *kc_folder_path = [NSString stringWithFormat:@"/private/preboot/%s%@", get_bootManifestHash(), @"/System/Library/Caches/com.apple.kernelcaches"];
    get_vnode_for_path_by_open(kc_path.UTF8String); // it will fail, but need to call make searchable kernelcache from vnode_get_child_vnode?
    uint64_t kc_folder_vnode = get_vnode_for_path_by_chdir(kc_folder_path.UTF8String);
    if(kc_folder_vnode == 0 || kc_folder_vnode == (uint64_t)-1) {
        printf("Failed to get kernelcache folder vnode: %s\n", kc_folder_path.UTF8String);
        return -1;
    }
    uint64_t kc_vnode = vnode_get_child_vnode(kc_folder_vnode, "kernelcache", kc_copysrc_v_data);
    if(kc_vnode == -1) {
        printf("Failed to find kernelcache vnode by searching child vnode\n");
        close(kc_copysrc_fd);
        close(kc_copydst_fd);
        return -1;
    }
    
    uint64_t kc_v_data = kread64(kc_vnode + off_vnode_v_data);
    
    // temporary replace with kernelcache data by modifying vnode->v_data
    kwrite64(kc_copysrc_vnode + off_vnode_v_data, kc_v_data);
    
    // Copy data now!
    char buf[4096];
    ssize_t n;
    while ((n = read(kc_copysrc_fd, buf, sizeof(buf))) > 0)
        write(kc_copydst_fd, buf, n);
    
    // restore original vnode->v_data
    kwrite64(kc_copysrc_vnode + off_vnode_v_data, kc_copysrc_v_data);
    
    close(kc_copysrc_fd);
    close(kc_copydst_fd);
    
    if(is_kernelcache_valid(kc_copydst_path) == false) {
        printf("[%s:%d] Invalid kernelcache data :(\n", __FUNCTION__, __LINE__);
        hexdump_file(kc_copydst_path.UTF8String, 100);
        return -1;
    }
    
    return 0;
}

int init_xpf(void) {
    if(grab_kernelcache() != 0)  return -1;
    
    NSString *kernelcache_path = [NSString stringWithFormat:@"%@%@", NSHomeDirectory(), @"/Documents/kc"];
    
    if (xpf_start_with_kernel_path(kernelcache_path.fileSystemRepresentation) == 0) {
        printf("Starting XPF with %s (%s)\n", kernelcache_path.fileSystemRepresentation, gXPF.kernelVersionString);
        clock_t t = clock();

        printf("Kernel base: 0x%llx\n", gXPF.kernelBase);
        printf("Kernel entry: 0x%llx\n", gXPF.kernelEntry);
        //xpf_print_all_items();

        char *sets[] = {
            "translation",
            "trustcache",
            "physmap",
            "struct",
            "physrw",
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
        };

        uint32_t idx = 0;
        while (sets[idx] != NULL) idx++;
        // Kernel-base-relative offsets for the iOS 15/16 attach fallback:
        // allproc's offset is build-independent once resolved from the cache.
        uint64_t allprocStatic = xpf_item_resolve("kernelSymbol.allproc");
        if (allprocStatic && gXPF.kernelBase) {
            g_kutils_allproc_base_offset = (uint32_t)(allprocStatic - gXPF.kernelBase);
            printf("[xpf] allproc offset from base: 0x%x\n", g_kutils_allproc_base_offset);
        } else {
            printf("[xpf] allproc unresolved; attach falls back to socket-thread anchor\n");
        }
        // fix13: t1sz_boot feeds the kalloc-array decode (ipc is_table on 15/16).
        // Without this the 16.x band decoded with t1sz=0 and produced garbage.
        {
            extern uint64_t t1sz_boot;
            uint64_t t1szXPF = xpf_item_resolve("kernelConstant.T1SZ_BOOT");
            if (t1szXPF) {
                t1sz_boot = t1szXPF;
                printf("[xpf] t1sz_boot: 0x%llx\n", (unsigned long long)t1sz_boot);
            }
        }

        if (xpf_set_is_supported("sandbox")) {
            sets[idx++] = "sandbox";
        }
        if (xpf_set_is_supported("perfkrw")) {
            sets[idx++] = "perfkrw";
        }
        if (xpf_set_is_supported("devmode")) {
            sets[idx++] = "devmode";
        }
        if (xpf_set_is_supported("badRecovery")) {
            sets[idx++] = "badRecovery";
        }
        if (xpf_set_is_supported("arm64kcall")) {
            sets[idx++] = "arm64kcall";
        }
        if (xpf_set_is_supported("trigon")) {
            sets[idx++] = "trigon";
        }

        xpc_object_t serializedSystemInfo = xpf_construct_offset_dictionary((const char **)sets);
        if (serializedSystemInfo) {
            xpc_dictionary_apply(serializedSystemInfo, ^bool(const char *key, xpc_object_t value) {
                if (xpc_get_type(value) == XPC_TYPE_UINT64) {
                    printf("0x%016llx <- %s\n", xpc_uint64_get_value(value), key);
                }
                return true;
            });
//            xpc_release(serializedSystemInfo);
        }
        else {
            printf("XPF Error: %s\n", xpf_get_error());
        }

        t = clock() - t;
        double time_taken = ((double)t)/CLOCKS_PER_SEC;
        printf("XPF finished in %lf seconds\n", time_taken);
        xpf_stop();
    }
    else {
        printf("Failed to start XPF: %s\n", xpf_get_error());
    }
    
    puts("done");
    
    return 0;
}
