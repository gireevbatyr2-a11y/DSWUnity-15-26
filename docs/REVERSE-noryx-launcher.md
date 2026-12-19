# NoryxLauncher.exe — static reverse (2026-12-20)

Sample: `NoryxLauncher.exe`, 1 981 440 B, md5 `2d7c2bd082569328cb2fdaab4dfec112`.
PE32+ x64, MSVC (MSVCP140/VCRUNTIME140), no .NET, no packer
(section entropy .text 6.52, .rdata 6.25). PDB path leaked:
`C:\Users\SHAKULL\Documents\v1\Projects NoryxStudios\NoryxLauncher\x64\Release\NoryxLauncher.pdb`.

Imports of interest: `d3d11`/`D3DCOMPILER_47` (ImGui overlay), `WINHTTP`, `bcrypt`,
`ADVAPI32` (registry, token privileges), `KERNEL32` (Toolhelp32, OpenProcess,
VirtualAllocEx, WriteProcessMemory, CreateRemoteThread, named pipes),
`USER32`/`GDI32`, `SHELL32`.

## What it is

A licence-gated Windows launcher that downloads **`NoryxEngine.dll`** from a
Cloudflare-hosted licence server and injects it into **BlueStacks**
(`HD-Player.exe`) with the classic `LoadLibraryA` remote-thread technique.
The UI is ImGui (login, register, Discord flow, progress, "NORYX ENGINE" menu
with "Clean temp files or boost FPS").

## Function map (.pdata RVA ranges)

| RVA | role |
|---|---|
| `0x11ca0-0x1302e` | `WinMain`: env checks, single instance, window class `NoryxLauncherClass`, ImGui init, pipe thread |
| `0x201e-0x208f` | `find_pid_by_name(const wchar_t*)` — Toolhelp32 + `_wcsicmp` |
| `0x1d7b0-0x1dcea` | HWID build + licence-key normalise |
| `0x15030-0x15124` | SHA-512 via BCrypt (`BCryptOpenAlgorithmProvider(L"SHA512")`, 64-byte digest) |
| `0x19ba0-0x1ad66` | licence API client (`/api/v1/client/…`, response signature check) |
| `0x1b840-0x1c085` | `discord-start` (builds `https://discord.com/oauth2/...`) |
| `0x1c090-0x1c681` | `discord-register` (ticket + licence key) |
| `0x1c690-0x1c874` | `discord-login` |
| `0x1ca20-0x1d628` | `heartbeat` (`nextHeartbeatSeconds`) |
| `0x22f0-0x37eb` | engine download + cert pin + save DLL + find BlueStacks + inject |
| `0x20b0-0x214d` | `OpenProcess` on target pid (logs `OpenProcess fallo (pid=%lu, err=%lu). Path: %s`) |
| `0x214d-0x22cf` | `inject_dll(HANDLE, const std::string& path)` |
| `0x1980-0x1e30` | named-pipe auth server (`NoryxLauncherAuth_v1` / `NoryxLauncherAck_v1`, BCrypt) |
| `0x1e62-0x1fc6` | `\\.\pipe\NoryxBridge_v1` server loop |
| `0x1290-0x17bc` | open browser (`ShellExecuteW` on `https://…`) |
| `0x17e0-0x1971` | spawn auth worker thread |
| `0x107d0-0x10926` | `%APPDATA%\NoryxLauncher\settings.dat` read/write |
| `0x38e0-0x3a02` | `cmd.exe /c %s` |
| `0x3a10-0x3c6d` | temp/`cl_cache` cleanup (`FindFirstFileW`/`DeleteFileW`) |
| `0x3c70-0x42d8` | BlueStacks discovery + `SeIncreaseQuotaPrivilege` + OpenProcess |
| `0xcca0-0x107cf` | ImGui login screen |

## WinMain guard (0x11ca0)

```
ratio = (QPC_now - QPC_start) / <counter>;   // comisd against a double constant
if (ratio > k) goto blocked;
if (IsDebuggerPresent()) goto blocked;
CheckRemoteDebuggerPresent(GetCurrentProcess(), &b); if (b) goto blocked;

h = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
for (Process32FirstW/NextW) {
    lower(pe.szExeFile);
    for (const wchar_t *tool : table@0xac8f0 /* 17 entries */)
        if (wcsstr(pe.szExeFile, tool)) { blocked = true; break; }
}
blocked: MessageBoxW(0, L"No se puede iniciar NoryxLauncher en este entorno.",
                     L"NoryxLauncher", MB_ICONERROR); exit;
```

Tool table (`0xac8f0`, 17 wide literals at `0x76e80…`):
`x64dbg.exe, x32dbg.exe, ollydbg.exe, ida.exe, ida64.exe, idaq.exe, idaq64.exe,
ghidra.exe, cheatengine, dnspy.exe, de4dot.exe, httpdebugger, fiddler,
wireshark, processhacker, procmon.exe, procexp.exe`

## HWID (0x1d7b0)

```c
std::string seed = "noryx-hwid-v1";
RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Cryptography",
              0, KEY_READ|KEY_WOW64_64KEY, &k);
RegQueryValueExW(k, L"MachineGuid", 0, &type, buf, &cb);   // REG_SZ
for (wchar_t *p = buf; *p; p++) seed += (char)*p;          // UTF-16 → 8-bit
RegCloseKey(k);

DWORD serial = 0;
GetVolumeInformationW(L"C:\\", NULL, 0, &serial, NULL, NULL, NULL, 0);
seed += sprintf("|%08lx", serial);

uint8_t digest[64];
sha512(seed, seed.size(), digest);        // 0x15030
// digest → "NRX1-…" identifier (0x15130 + prefix insert)
```

The same routine normalises a user-supplied licence key (uppercase, strip
separators, force the `NRX1-` prefix).

## Licence API client (0x19ba0)

```c
if (!cfg.has_public_key)              // [cfg+0xd3]
    return Err(14, "La clave pública no está configurada");
WinHttpCrackUrl(cfg.api_base, 0, &url);
hS = WinHttpOpen(L"NoryxLauncher/1.0", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, …);
hC = WinHttpConnect(hS, host, port, 0);
hR = WinHttpOpenRequest(hC, L"POST", L"/api/v1/client/" + endpoint, …);
WinHttpSetOption(hR, WINHTTP_OPTION_SECURE_PROTOCOLS, TLS1_2|TLS1_3);
WinHttpSendRequest(hR, L"Content-Type: application/json", body);
WinHttpReceiveResponse(hR, NULL);
WinHttpQueryHeaders(hR, WINHTTP_QUERY_CUSTOM, L"X-Noryx-Timestamp", ts, &n, NULL);
WinHttpQueryHeaders(hR, WINHTTP_QUERY_CUSTOM, L"X-Noryx-Signature", sig, &n, NULL);
verify(sig, body, ts, cfg.SDK_PUBLIC_KEY);   // else INVALID_RESPONSE
```

Note: `WinHttpAddRequestHeaders` is **not** imported — the two `X-Noryx-*`
headers are the **server's** signature over the response, not client auth.
Error codes seen: `INVALID_LICENSE`, `HWID_MISMATCH`, `DISCORD_PENDING`,
`DISCORD_DENIED`, `DISCORD_EXPIRED`, `DISCORD_UNAVAILABLE`, `CLOCK_OUT_OF_SYNC`,
`INVALID_RESPONSE`, `NETWORK_ERROR`, `CANCELLED`.
Bodies: `{"applicationId":…,"hwid":…,"nonce":…}`,
`{"token":…,"hwid":…}`, `{"ticket":…,"licenseKey":…}`,
`{"discordUsername":…,"licenseKey":…}`.

## Engine download (0x22f0)

```c
POST {"token":<session>,"hwid":<hwid>}  → 200
WinHttpQueryOption(hR, WINHTTP_OPTION_SERVER_CERT_CONTEXT, &cert, &n);
CertGetNameString(cert, …) → subject;
ok = wcsstr(subject, L"workers.dev") || wcsstr(subject, L"cloudflare");
if (!ok) { log("Server identity mismatch."); return false; }
read body → size check → log("Descarga incompleta o invalida.")
write NoryxEngine.dll to disk          → log("No se pudo guardar la DLL.")
pid = find_pid_by_name(L"HD-Player.exe")  // then Bluestacks.exe,
                                          // BlueStacks_nxt.exe, BlueStacks App Player.exe
if (!pid) log("BlueStacks no esta ejecutandose.");
h = OpenProcess(PROCESS_ALL_ACCESS, FALSE, pid);
inject_dll(h, dllPath);                 → log("No se pudo inyectar la DLL.")
DeleteFileW(dllPath);
```

Certificate "pinning" is a substring test on the certificate subject — any
Cloudflare-fronted host satisfies it, so it only defeats an attacker without a
Cloudflare-issued cert.

## Injector (0x214d)

```c
void *mem = VirtualAllocEx(h, NULL, path.size()+1, MEM_COMMIT|MEM_RESERVE, PAGE_READWRITE);
if (!mem) { log("VirtualAllocEx fallo (err=%lu)"); CloseHandle(h); return false; }
WriteProcessMemory(h, mem, path.c_str(), path.size()+1, NULL);
HMODULE k32 = GetModuleHandleW(L"kernel32.dll");
FARPROC pLoadLibraryA = GetProcAddress(k32, "LoadLibraryA");
HANDLE t = CreateRemoteThread(h, NULL, 0, pLoadLibraryA, mem, 0, NULL);
if (!t) { log("CreateRemoteThread fallo (err=%lu)"); VirtualFreeEx(h, mem, 0, MEM_RELEASE); CloseHandle(h); return false; }
WaitForSingleObject(t, 10000);
CloseHandle(t);
VirtualFreeEx(h, mem, 0, MEM_RELEASE);
CloseHandle(h);
return true;
```

## Pipe bridge (0x1980 / 0x1e62)

`CreateNamedPipeA("\\.\pipe\NoryxBridge_v1")` + `ConnectNamedPipe`; the launcher
and the injected DLL exchange `NoryxLauncherAuth_v1` / `NoryxLauncherAck_v1`
frames (BCrypt hashing inside). This is the channel the engine uses to report
back to the GUI.

## Notes for us

- Nothing here is needed by BlackSword: our transport is kernel r/w, the game
  runs on iOS, and the launcher is only an Android-emulator injector.
- Reusable idea: the response-signature + timestamp pair (anti-replay against a
  fake licence server). Worth remembering if we ever ship remote config.
- Weak points in this build: certificate "pin" is a subject substring,
  anti-debug list is a plain `wcsstr` over process names, HWID is
  `MachineGuid|volumeSerial` hashed with SHA-512 (trivially spoofable by
  hooking `RegQueryValueExW`).
