#!/usr/bin/env python3
"""Minimal Mach-O fileset reader + instruction-pattern anchors for kernelcaches.

No symbols are needed: every anchor is a short, distinctive instruction shape
whose immediates are exactly the struct offsets we want.
"""
import os, re, struct, sys

MH_MAGIC_64 = 0xfeedfacf
LC_SEGMENT_64 = 0x19
LC_FILESET_ENTRY = 0x35

def u32(b, o): return struct.unpack_from('<I', b, o)[0]
def u64(b, o): return struct.unpack_from('<Q', b, o)[0]

def segments(blob, base=0):
    """Return [(segname, vmaddr, fileoff, filesize, [(sect, addr, off, size)])]."""
    magic = u32(blob, 0)
    if magic != MH_MAGIC_64:
        return []
    ncmds = u32(blob, 16)
    off = 32
    out = []
    for _ in range(ncmds):
        cmd, size = u32(blob, off), u32(blob, off + 4)
        if cmd == LC_SEGMENT_64:
            name = blob[off + 8:off + 24].rstrip(b'\0').decode('latin1')
            vmaddr, vmsize, fileoff, filesize = (u64(blob, off + 24), u64(blob, off + 32),
                                                 u64(blob, off + 40), u64(blob, off + 48))
            nsects = u32(blob, off + 64)
            secs = []
            so = off + 72
            for _ in range(nsects):
                sname = blob[so:so + 16].rstrip(b'\0').decode('latin1')
                saddr, ssize, soff = u64(blob, so + 32), u64(blob, so + 40), u32(blob, so + 48)
                secs.append((sname, saddr, soff, ssize))
                so += 80
            out.append((name, vmaddr, fileoff, filesize, secs))
        off += size
    return out

def text_bytes(path):
    """Locate __TEXT_EXEC.__text via `ipsw macho info` (handles MH_FILESET)."""
    import subprocess
    out = subprocess.run([os.environ.get('IPSW_BIN','ipsw'), 'macho', 'info', '--fileset-entry', 'com.apple.kernel', path],
                         capture_output=True, text=True).stdout
    for line in out.splitlines():
        m = re.search(r'sz=(0x[0-9a-f]+) off=(0x[0-9a-f]+)-0x[0-9a-f]+ '
                      r'addr=(0x[0-9a-f]+)-0x[0-9a-f]+\s+(\S+)', line)
        if m and m.group(4) == '__TEXT_EXEC.__text':
            size, off, addr = int(m.group(1), 16), int(m.group(2), 16), int(m.group(3), 16)
            with open(path, 'rb') as f:
                f.seek(off)
                return f.read(size), addr
    raise SystemExit('__TEXT_EXEC.__text not found in ipsw macho info output')

LDR_X = 0xf9400000
def ldr_x(insn):  # ldr Xt, [Xn, #imm]
    if (insn & 0xffc00000) != LDR_X:
        return None
    rt, rn, imm = insn & 31, (insn >> 5) & 31, (insn >> 10) & 0xfff
    return rn, rt, imm * 8

def scan_proc_task(code):
    """proc_task: ldr x8,[x0,#p_proc_ro] ... ldr x0,[x8,#pr_task]; ret

    A NULL check may sit between the two loads, so the second load is allowed
    up to four instructions later; the function must return within two more.
    """
    hits = []
    for i in range(0, len(code) - 12, 4):
        a = struct.unpack_from('<I', code, i)[0]
        d1 = ldr_x(a)
        if not d1 or d1[0] != 0 or d1[1] != 8:
            continue
        for k in range(1, 5):
            j = i + 4 * k
            if j + 8 > len(code):
                break
            b, c = struct.unpack_from('<II', code, j)
            d2 = ldr_x(b)
            if d2 and d2[0] == 8 and d2[1] == 0:
                for m in range(1, 3):
                    if j + 4 * m + 4 <= len(code) and struct.unpack_from('<I', code, j + 4 * m)[0] == 0xd65f03c0:
                        hits.append((d1[2], d2[2], i))
                        break
                break
    return hits

def scan_pid_like(code, want):
    """ldr w0,[x0,#X]; ret  — count how many such leaves read #want."""
    n = 0
    for i in range(0, len(code) - 8, 4):
        a, b = struct.unpack_from('<II', code, i)
        if b != 0xd65f03c0:
            continue
        if (a & 0xffc00000) == 0xb9400000 and (a & 31) == 0 and ((a >> 5) & 31) == 0:
            if ((a >> 10) & 0xfff) * 4 == want:
                n += 1
    return n

def scan_add_imm(code, base, imm, rd=None):
    """add Xd, Xn, #imm  (64-bit, sh=0) — returns addresses."""
    out = []
    for i in range(0, len(code) - 4, 4):
        insn = struct.unpack_from('<I', code, i)[0]
        if (insn & 0xff800000) != 0x91000000:
            continue
        if ((insn >> 10) & 0xfff) != imm or (insn >> 22) & 3:
            continue
        if rd is not None and (insn & 31) != rd:
            continue
        out.append(base + i)
    return out


if __name__ == '__main__':
    path = sys.argv[1]
    code, addr = text_bytes(path)
    print(f'text: {len(code)} bytes @ {addr:#x}')
    hits = scan_proc_task(code)
    print(f'proc_task candidates: {len(hits)}')
    for a, b, i in hits:
        print(f'  p_proc_ro={a:#x}  pr_task={b:#x}  @ {addr + i:#x}')

    # ldr w0,[x0,#X]; ret  — proc_pid/proc_ppid/proc_pgrpid family
    leaves = {}
    for i in range(0, len(code) - 8, 4):
        a, b = struct.unpack_from('<II', code, i)
        if b != 0xd65f03c0:
            continue
        if (a & 0xffc00000) == 0xb9400000 and (a & 31) == 0 and ((a >> 5) & 31) == 0:
            leaves.setdefault(((a >> 10) & 0xfff) * 4, []).append(addr + i)
    print(f'u32 getter leaves: {len(leaves)} distinct offsets')
    for off in sorted(leaves):
        print(f'  [x0,#{off:#x}] x{len(leaves[off])}')
