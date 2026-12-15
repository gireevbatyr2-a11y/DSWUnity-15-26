# ufre — UnityFramework RE helpers

All commands need the raw `__TEXT` slice of `UnityFramework` at `/tmp/UF.bin`
(RVA == file offset) and, for name resolution, `/tmp/dump.sqlite`
(built by `tools/il2cppdb/build.py` from `dump.cs`).

```bash
python3 tools/ufre/ufre.py dis  0x5632fe0 60      # disassemble
python3 tools/ufre/ufre.py bl   0x5632fe0         # list call targets of a method
python3 tools/ufre/ufre.py scan 0x56a64c4 0x56a7900 "#0xe50"

python3 tools/ufre/thisread.py Player 0x6a8       # accesses whose base is `this`
python3 tools/ufre/writers.py  0x6a8 --class Player
python3 tools/ufre/callers.py  0x5632f3c          # every bl/b that targets it
```

`thisread.py` only counts accesses whose base register is provably `this`
(`mov xN,x0` in the first 15 prologue instructions). That is what separates a
real field access from the same offset on a different object.

`callers.py` decodes every `bl`/`b` in the image with numpy and reports the
owning method of each site; virtual dispatch shows up as zero callers.
