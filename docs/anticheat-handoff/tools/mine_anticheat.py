import json, re, os, sys

DUMP = "/home/workspace/Projects/FreeFire-OB55-Dump/dump.cs"
SL   = "/home/workspace/Projects/FreeFire-OB55-Dump/stringliteral.json"
BIN  = "/home/.z/workspaces/con_D9L3VD7BNvWmrtca/ff/game/FreeFire.app/Frameworks/UnityFramework.framework/UnityFramework"
OUT  = "/home/.z/workspaces/con_D9L3VD7BNvWmrtca/anticheat_report.md"

KW_CLASS = re.compile(r'(antihack|anti.?hack|tss|emulator|appattest|datadome|appsflyer|jailbr|debugger|frida|substrate|cydia|cheat|hack|sec(urity)?sdk|safenet|integrity|detect)', re.I)
KW_SL    = re.compile(r'(sysctl|kern\.|dyld|/Applications|Cydia|Substrate|Sileo|frida|jailbr|ptrace|task_for_pid|extmod|/var/mobile|TrollStore|troll-fools|antihack|anti_hack|AntiHack|cheat|hook|swizzl|emulat|inject|tweak|device_id|banned|illegal|abnormal|anomal)', re.I)

class_pat = re.compile(r'^(\s*)(public |private |internal |)?(?:sealed |abstract |static |)*class (\S+)\s*(?::\s*([^\s{]+))?\s*(?:\/\/ TypeDefIndex: (\d+))?\s*$')

def scan_classes():
    hits = []
    with open(DUMP, 'r', errors='replace') as f:
        cur = None
        for line in f:
            m = class_pat.match(line)
            if m and cur is None:
                indent, _, name, base, tdi = m.groups()
                cur = {'indent': len(indent), 'name': name, 'base': base or '', 'tdi': tdi, 'body': []}
            elif cur is not None:
                cur['body'].append(line)
                if line.strip() == '}' and len(line) - len(line.lstrip()) == cur['indent']:
                    text = '\n'.join(cur['body'])
                    if KW_CLASS.search(cur['name']) or KW_CLASS.search(cur['base']):
                        hits.append(cur)
                    elif KW_CLASS.search(text):
                        hits.append(cur)
                    cur = None
    return hits

def scan_strings():
    data = json.load(open(SL))
    out = []
    vals = data if isinstance(data, list) else data.get('StringLiterals', [])
    for item in vals:
        s = item.get('value', '') if isinstance(item, dict) else str(item)
        if KW_SL.search(s):
            out.append(s)
    return out

def scan_bin_strings():
    pat = re.compile(rb'[\x20-\x7e]{5,}')
    kws = [rb'sysctl', rb'KERN_PROC', rb'dyld_image', rb'dyld_get_image', rb'ptrace', rb'PT_DENY_ATTACH', rb'extmod', rb'task_info', rb'TASK_EXTMOD', rb'task_for_pid', rb'vm_read', rb'mach_vm', rb'DataDome', rb'appsflyer', rb'AppFlyer', rb'af_secure', rb'Tss', rb'tss', rb'antihack', rb'AntiHack', rb'AntiHack', rb'frida', rb'Substrate', rb'Cydia', rb'Sileo', rb'TrollStore', rb'jailbr', rb'JailBr', rb'emulat', rb'Emulat', rb'GGP_', rb'RUDP', rb'rudp', rb'Xcon', rb'hook', rb'MSHook', rb'SubstrateDylib']
    found = {}
    with open(BIN, 'rb') as f:
        data = f.read()
    for m in pat.finditer(data):
        s = m.group()
        for kw in kws:
            if kw in s:
                found.setdefault(kw.decode(), set()).add(s.decode('utf-8','replace')[:120])
    return found

classes = scan_classes()
strings = scan_strings()
bins = scan_bin_strings()

with open(OUT, 'w') as f:
    f.write(f"# classes matched: {len(classes)}\n")
    for c in classes[:200]:
        f.write(f"\n## {c['name']} : {c['base']} (TypeDefIndex {c['tdi']})\n")
        body = [l for l in c['body'] if ('RVA' in l or ':' in l)][:80]
        f.write('\n'.join(body[:80])[:6000] + "\n")
    f.write(f"\n\n# string literals matched: {len(strings)}\n")
    seen = set()
    for s in strings:
        if s in seen: continue
        seen.add(s)
        f.write(repr(s)+"\n")
    f.write("\n\n# binary strings\n")
    for kw, vals in sorted(bins.items()):
        f.write(f"\n## {kw} ({len(vals)})\n")
        for v in sorted(vals)[:60]:
            f.write(v+"\n")
print("classes:", len(classes), "strings:", len(strings), "bin keys:", {k: len(v) for k,v in bins.items()})
print("report:", OUT)
