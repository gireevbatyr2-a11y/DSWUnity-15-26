# offsets_checklist.md — what each kernelcache must confirm

Mark ✅ when disassembly/source confirms the value for that (device-gen, build).
Profiles land in `Cofi/kexploit/offsets.m` as `sysctl`-gated blocks (fix16 pattern).

Priority targets (every read in the r/w bootstrap + provider):

| field | used by | 15.x anchor | 16.x anchor | notes |
|---|---|---|---|---|
| socket.so_cred | cred bootstrap scan | xnu-8019 computed | xnu-8796 computed, runtime-validated | scan ±0x40, uid check |
| socket.so_usecount / so_proto / so_background_thread | exploit grooming | Lara | 20G75 KC | |
| inpcb.inp_socket / inp_depend6.icmp6filt | control/rw filter park | 0x40 / 0x150 | 0x40 / 0x150 | app-delete panic chain |
| protosw.pr_input | hook | 0x28 | 0x28 | |
| proc.p_pid / p_fd / fd_ofiles / fd_cdir | provider, kc copy | 0x60 / 0xd8 / +0x20 | 0x60 / 0xd0 / +0x28 | fix3 split — never unify |
| proc.p_proc_ro / proc_ro.p_ucred / pr_task | cred/label | ro band | 0x18 / +0x20 / +0x8 | |
| ucred.cr_label / cr_uid | sandbox patch | 0x78 / 0x18 | 0x78 / 0x18 | cr_label PAC-signed on arm64e |
| label.l_perpolicy[amfi] | sandbox patch | probed | probed | never hardcode slot |
| task.itk_space / task.map / task.threads(16 head) | ipc, provider, walk | 0x300 / 0x28 / 0x58 | 0x300 / 0x28 / 0x58 | |
| thread.t_tro / ctid / machine.kstackptr / ast / mutex.data / task_threads_next | remote-call walk | per-band | 20G75: 0x370/0x418/0xf0/0x340/0x3a0/0x360 | SoC-gen dependent |
| thread.machine.upcb / contextdata / jop_pid / rop_pid | kstack patch | per-band | 20G75: 0xb0/0xa8/0x160/0x158 | |
| guard_exc_info.code | EXC_GUARD decode | per-band | 0x318 | |
| kalloc_type_view.kt_zv.zv_name | donor anchor | 0x10 | 0x10 | |

Devices to verify first (user fleet + coverage corners):
1. iPhone13,2 / 20G75 (16.6, A14) — primary; fix16 profile sourced here.
2. iPhone12,1 / 20G75 (16.6, A13) — same gen as profile source.
3. Any 15.x device (A9–A11 arm64 + A12+ arm64e) — Dopamine2 tables re-check.
4. One 17.x + one 18.x device — regression check that Cofi tables stay exact.
