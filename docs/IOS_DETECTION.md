# What iOS exposes to an app for detecting external reads/writes

This is the detection surface the game (Free Fire) can legitimately use on
iOS 15–26 without jailbreak. Every row says what the API reveals, whether it
needs an entitlement, and how BlackSword responds.

## 1. Extmod statistics (the main one)

`task_info(mach_task_self(), TASK_EXTMOD_INFO, ...)` returns six counters for
the **calling task** (ground truth: xnu-8019 `osfmk/mach/vm_statistics.h`
and `osfmk/kern/extmod_statistics.c`; same struct up to xnu-12377):

| counter | incremented by |
|---|---|
| `task_for_pid_count` | `task_for_pid()` against this task |
| `task_for_pid_caller_count` | `task_for_pid()` called **by** this task |
| `thread_creation_count` | `thread_create_*` targeting this task |
| `thread_creation_caller_count` | `thread_create_*` called **by** this task |
| `thread_set_state_count` | `thread_set_state` on this task |
| `thread_set_state_caller_count` | `thread_set_state` called **by** this task |

There are **no** `vm_read_count`, `vm_write_count`, `vm_region_count` or
`remap_count` fields. Cross-task `mach_vm_read` / `mach_vm_write` /
`mach_vm_region` / `mach_vm_remap` through a task port do **not** increment
any extmod counter (BUG-057).

The game can call this on itself at any time and see a nonzero counter even
if the port was closed afterwards. `task_info` needs no entitlement for the
self task. This is why every external tool zeroes `task->extmod_statistics`.

BlackSword: `cofi_extmod_zero_for_task()` runs before/after the activation
chain and around the attach; the target and self tasks are zeroed. Log:
`[extmod] zero task=... before=[...] after=[...]`.

## 2. Task and VM APIs

- `task_for_pid(mach_task_self(), pid, &port)` — needs `task_for_pid-allow`
  or `get-task-allow`; a platform binary can try, and success bumps the
  counters above. **BlackSword no longer calls it.**
- `processor_set_tasks()` — needs `processor_set_tasks` privilege; returns
  task ports without bumping `task_for_pid` counters, but still creates a
  send right. **Removed from BlackSword (kr=4 on 16.6).**
- `mach_vm_read_overwrite` / `mach_vm_write` / `mach_vm_region` /
  `mach_vm_remap` on another task — needs the task port; **none of these
  bump any extmod counter** (the struct has no VM-op fields). Their
  detection value is zero under `TASK_EXTMOD_INFO`.

BlackSword reads and writes through **kernel r/w only** (the DarkSword
provider: `proc->task->vm_map` → `vm_map_remote_page`), so none of these
counters move on the game task.

## 3. Process introspection

- `sysctl(KERN_PROC_ALL)` / `KERN_PROC_PID` — lists pid, `p_comm`, `p_flag`,
  uid, ppid. No entitlement. The game sees the helper app's `p_comm`,
  `p_flag` (`P_LP64`, `P_TRANSLATED`, `P_PLATFORM_BINARY`), and pid.
- `proc_pidinfo` / `proc_pidpath` / `proc_pidfdinfo` — needs
  `com.apple.system-task-ports` or the target's entitlement; a normal app can
  query itself only.
- `proc_pid_rusage` — own process only.
- `sysctl(KERN_PROCARGS2)` — own process only.

BlackSword: `p_comm` is renamed to `nsftr` at runtime; `p_flag` still shows
`P_PLATFORM_BINARY` (0x4000000) because the app is ldid-signed as a platform
binary. A determined client can flag any `P_PLATFORM_BINARY` process that is
not a system daemon.

## 4. Code signing

- `csops(pid, CS_OPS_STATUS)` — needs the target's task port for another
  process; self is free. The game can see its own flags, not ours.
- `csops(pid, CS_OPS_ENTITLEMENTS_BLOB)` — same restriction.
- `SecStaticCodeCheckValidity` on a path — the game can stat/verify files it
  can read; our app container is not readable by the game (sandbox), but
  `/private/var/containers/Bundle/Application/...` is world-readable on some
  builds.

## 5. Mach ports and memory

- `mach_port_names(mach_task_self())` — the game sees only its own port
  namespace. A task port **to the game** lives in our namespace, not theirs,
  so this does not reveal us.
- `mach_vm_region(mach_task_self())` — the game sees its own regions. If we
  `vm_map` its pages into **our** process, its own map is unchanged.
- `vm_region` + `mach_vm_read` of its own memory — cannot detect a foreign
  reader.

## 6. Logging and telemetry

- `os_log` / `log stream` / `sysdiagnose` — the game can read its own logs,
  not ours. Our `printf` goes to the in-app log file, not the system log.
- Network: the game can upload its own `extmod` counters, `p_comm` list,
  `sysctl` snapshot, and crash reports. This is the practical anti-cheat
  channel.

## 7. Jailbreak / cheat heuristics the game may use

- `fork` / `posix_spawn` succeeds (sandbox escape) — our app spawns nothing
  now; the game's own `fork` still works if it has the entitlement.
- `/bin/sh`, `/usr/bin/ssh`, Cydia/Sileo URLs, `Substrate`/`ElleKit` dylibs
  in `dyld` image list.
- `sysctl kern.secure_kernel` / `csr_active_config` — read-only.
- Writable system paths (`/var/mobile`, `/private/preboot`) — the game can
  `stat` and `access`.
- `p_flag & P_PLATFORM_BINARY` on a non-system process.
- `task_info(TASK_EXTMOD_INFO)` nonzero.
- Sudden `vm_region` changes in its own map (not applicable to our remap).
- Overlay windows: `SBSAccessibilityWindowHostingController` context or a
  `CALayerHost` in SpringBoard — the game cannot see SpringBoard's layer tree
  from its own process.

## 8. What BlackSword does about it

| Surface | Mitigation |
|---|---|
| `extmod_statistics` | never incremented in the first place (no task port, no thread ops on the game); zeroing deleted in fix23u |
| `p_comm` | renamed to `nsftr` |
| `task_for_pid` counters | never called |
| `processor_set_tasks` | removed |
| `vm_read`/`vm_write` counters | **do not exist** — see §1/BUG-057 |
| helper process | no spawn/fork |
| SpringBoard overlay | unregister context + destroy RemoteCall on stop/terminate |
| `P_PLATFORM_BINARY` | **not hidden** — ldid platform signing is visible |
| kernel-rw page changes | **not hidden** — a kernel-side check could compare pages |

The last two rows are the honest limit: kernel r/w is invisible to the
**user-space** detection list, but a kernel-level anti-cheat (or a server-side
consistency check) can still see modified pages and the platform flag. There
is no user-space API that lets the game observe our kernel writes.

## Correction log

- **2026-12-07 (BUG-057):** the original §1 table listed `vm_read_count` /
  `vm_write_count` (and §2 `vm_region_count` / `remap_count`) which do not
  exist in `vm_extmod_statistics`. The struct (xnu-8019
  `osfmk/mach/vm_statistics.h`, `osfmk/kern/extmod_statistics.c`; unchanged
  through xnu-12377) has exactly six counters: `task_for_pid_count`,
  `task_for_pid_caller_count`, `thread_creation_count`,
  `thread_creation_caller_count`, `thread_set_state_count`,
  `thread_set_state_caller_count`. Cross-task `mach_vm_read` /
  `mach_vm_write` / `mach_vm_region` / `mach_vm_remap` never bump any extmod
  counter, so even a task-port transport would have been invisible to
  `TASK_EXTMOD_INFO`; the kernel-rw-only transport stays as the primary
  design regardless (no task port at all is strictly better).
