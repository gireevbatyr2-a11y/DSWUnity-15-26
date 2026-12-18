#!/usr/bin/env python3
"""Compute arm64 kernel struct offsets from an xnu source tree.

The offsets our exploit table needs (proc, task, thread, filedesc, ucred, ...)
are struct layouts, not symbols, so a kernelcache cannot give them directly.
The xnu sources can: clang dumps the exact AST record layout for the arm64
target without running anything, and that layout is what the shipping kernel
uses for the same build config.

usage:
    xnu_offsets.py <xnu-src-dir> [--json out.json]

Requires clang (any recent version) and the matching xnu tree from
github.com/apple-oss-distributions/xnu tagged xnu-<n>.
"""
import json
import os
import re
import subprocess
import sys
import tempfile

PROBE = r"""
typedef __SIZE_TYPE__ size_t;
#define NULL ((void *)0)
size_t strnlen(const char *, size_t);
typedef struct vm_object *vm_object_t;
#include <sys/proc_internal.h>
#include <kern/task.h>
#include <kern/thread.h>
#include <sys/filedesc.h>
#include <sys/ucred.h>
#include <sys/kauth.h>
#if __has_include(<sys/proc_ro.h>)
#include <sys/proc_ro.h>
#endif
#include <sys/socketvar.h>
#include <netinet/in_pcb.h>
#include <netinet6/in6_pcb.h>
#include <sys/vnode_internal.h>
struct proc *G1; struct task *G2; struct thread *G3; struct filedesc *G4;
struct ucred *G5; struct proc_ro *G6; struct label *G7; struct fileproc *G8;
struct fileglob *G9; struct vnode *G10; struct socket *G11; struct inpcb *G12;
struct thread_ro *G13;
#if __has_include(<sys/proc_ro.h>)
struct proc_ro *G14;
#endif
"""

# Apple's iOS kernel build enables these; the defaults in the public tree are
# the macOS ones, so a bare compile yields a proc that is 0x18 short (personas)
# and missing the memorystatus/freeze tail.
IOS_CONFIG = [
    "-DMACH_KERNEL_PRIVATE=1",
    "-DCONFIG_PERSONAS=1", "-DCONFIG_MEMORYSTATUS=1", "-DCONFIG_FREEZE=1",
    "-DCONFIG_PROC_UDATA_STORAGE=1",
]

DEFINES = [
    "-DXNU_KERNEL_PRIVATE=1", "-DKERNEL_PRIVATE=1", "-DKERNEL",
    "-DARM64=1", "-D__ARM64__=1", "-D__arm64__=1", "-DVMAPPLE=1",
    "-D__APPLE__", "-DPRIVATE",
    "-Dmemory_order=int", "-Dmemory_order_relaxed=0", "-Dmemory_order_consume=1",
    "-Dmemory_order_acquire=2", "-Dmemory_order_release=3",
    "-Dmemory_order_acq_rel=4", "-Dmemory_order_seq_cst=5",
    "-Datomic_thread_fence(x)=", "-Datomic_signal_fence(x)=",
    "-Datomic_load_explicit(a,b)=(*a)", "-Datomic_store_explicit(a,b,c)=((void)0)",
    "-D__unsafe_indexable=", "-D__counted_by(x)=", "-D__sized_by(x)=",
    "-D__single=", "-D__null_terminated=", "-D__terminated_by(x)=",
]

INCLUDES = ["-I.", "-Iosfmk", "-Iosfmk/arm64", "-Iosfmk/kern", "-Iosfmk/vm",
            "-Iosfmk/mach", "-Iosfmk/ipc", "-Ibsd", "-Ibsd/sys", "-Ilibkern",
            "-IEXTERNAL_HEADERS", "-Isan", "-Iosfmk/machine", "-Ipexpert"]

TARGETS = ["proc", "proc_ro", "task", "thread", "thread_ro", "filedesc",
           "fileproc", "fileglob", "ucred", "label", "vnode", "socket", "inpcb"]

WANTED = {
    "proc": ["p_list", "p_pid", "p_fd", "p_flag", "p_textvp", "p_ucred",
             "p_proc_ro", "p_task", "p_comm"],
    "proc_ro": ["pr_task", "p_ucred"],
    "task": ["map", "itk_space", "threads", "can_transfer_memory_ownership",
             "extmod_statistics", "task_exc_guard", "ref_count"],
    "thread": ["t_tro", "mutex", "ast", "ctid", "options"],
    "thread_ro": ["tro_owner", "tro_task"],
    "filedesc": ["fd_ofiles", "fd_cdir"],
    "fileproc": ["fp_glob"],
    "fileglob": ["fg_data", "fg_flag"],
    "ucred": ["cr_uid", "cr_label", "cr_posix"],
    "label": ["l_perpolicy"],
    "vnode": ["v_usecount", "v_data", "v_name", "v_parent", "v_flag",
              "v_iocount", "v_writecount", "v_mount"],
    "socket": ["so_usecount", "so_proto", "so_cred", "so_background_thread"],
    "inpcb": ["inp_list", "inp_pcbinfo", "inp_socket", "inp_depend6"],
}


def run(dirpath):
    with tempfile.TemporaryDirectory() as td:
        src = os.path.join(td, "probe.c")
        with open(src, "w") as f:
            f.write(PROBE)
        stub = os.path.join(td, "stub")
        os.makedirs(stub)
        with open(os.path.join(stub, "TargetConditionals.h"), "w") as f:
            f.write("#pragma once\n#define TARGET_OS_MAC 1\n#define TARGET_OS_OSX 0\n"
                    "#define TARGET_OS_IPHONE 1\n#define TARGET_OS_IOS 1\n"
                    "#define TARGET_OS_EMBEDDED 1\n#define TARGET_CPU_ARM64 1\n"
                    "#define TARGET_RT_64_BIT 1\n")
        open(os.path.join(stub, "mach_assert.h"), "w").close()
        os.makedirs(os.path.join(stub, "arm"))
        with open(os.path.join(stub, "arm", "proc_reg.h"), "w") as f:
            f.write('#include "%s"\n' % os.path.join(os.path.abspath(dirpath),
                                                      "osfmk", "arm64", "proc_reg.h"))
        with open(os.path.join(stub, "string.h"), "w") as f:
            f.write("typedef __SIZE_TYPE__ size_t;\n"
                    "void *memcpy(void *, const void *, size_t);\n"
                    "void *memmove(void *, const void *, size_t);\n"
                    "void *memset(void *, int, size_t);\n"
                    "int memcmp(const void *, const void *, size_t);\n"
                    "size_t strlen(const char *);\n"
                    "size_t strnlen(const char *, size_t);\n"
                    "int strcmp(const char *, const char *);\n"
                    "char *strcpy(char *, const char *);\n"
                    "char *strncpy(char *, const char *, size_t);\n")
        cc = os.environ.get("CC", "clang").split()
        cmd = (cc + ["-target", os.environ.get("XNU_TARGET", "arm64-apple-ios16.0"), "-std=gnu11",
                "-c", "-o", os.devnull,
                "-Xclang", "-fdump-record-layouts-complete",
                "-I" + stub] + DEFINES + (
                    IOS_CONFIG if os.environ.get("XNU_IOS_CONFIG", "1") == "1" else []
                ) + INCLUDES + [src])
        p = subprocess.run(cmd, cwd=dirpath, capture_output=True, text=True)
        if p.returncode != 0:
            sys.stderr.write(p.stderr[-4000:])
            raise SystemExit("clang failed")
        return p.stdout + p.stderr


def parse(text):
    out = {}
    cur = None
    for line in text.splitlines():
        m = re.match(r"^\s*0 \| struct (\w+)$", line)
        if m:
            cur = m.group(1)
            out.setdefault(cur, {})
            continue
        m = re.match(r"^\s*(\d+) \|\s+(\S.*?)\s+(\w+)$", line)
        if m and cur:
            off, _typ, name = int(m.group(1)), m.group(2), m.group(3)
            out[cur].setdefault(name, off)
            continue
        m = re.match(r"^\s*(\d+) \|\s+\S.*?\.(\w+)\s*$", line)
        if m and cur:
            out[cur].setdefault(m.group(2), int(m.group(1)))
            continue
        if line.startswith("***"):
            cur = None
    return out


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    src = sys.argv[1]
    text = run(src)
    layouts = parse(text)
    result = {}
    for st in TARGETS:
        fields = layouts.get(st, {})
        picked = {}
        for name in WANTED.get(st, []):
            if name in fields:
                picked[name] = fields[name]
        if picked:
            result[st] = picked
    print(json.dumps(result, indent=2, sort_keys=True))
    if "--json" in sys.argv:
        out = sys.argv[sys.argv.index("--json") + 1]
        with open(out, "w") as f:
            json.dump(result, f, indent=2, sort_keys=True)


if __name__ == "__main__":
    main()
