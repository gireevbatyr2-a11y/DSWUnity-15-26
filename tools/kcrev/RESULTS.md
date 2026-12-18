# Результаты: оффсеты, выведенные из кернелкешей

Метод: `ipsw kernel syscall <kc>` → адрес `proc_info` → `ipsw macho disass --vaddr <addr>`
→ в цикле `proc_listpids` читаются `p_list.le_next`, затем `p_pid`.

```
ldr  x25, [x25]        ; proc->p_list.le_next
ldr  w8,  [x25, #X]    ; proc->p_pid
str  w8,  [x23], #0x4
```

| Сборка | Устройство | `p_list.le_next` | `p_pid` | Адрес улики |
|---|---|---|---|---|
| 19A404 (15.0.2) | iPhone13,2 | 0x0 | **0x68** | `0xfffffff0080e2200` |
| 19G82 (15.6.1) | iPhone13,2 | 0x0 | **0x68** | `0xfffffff00805beac` |
| 20G75 (16.6) | iPhone13,2 | **0x0** | **0x60** | `0xfffffff008252288` |

Все три совпали с таблицей в `Cofi/kexploit/offsets.m` (15.x: `p_pid 0x68`;
16.x: `p_pid 0x60`, `le_next 0x0`). Значения больше не берутся из чужих таблиц —
их видно на бинаре.

Воспроизведение:

```
ipsw download ipsw --device iPhone13,2 --build 19G82 --kernel -y -o kc/
ipsw kernel syscall kc/19G82__iPhone13,2/kernelcache.release.iPhone13,2_3 | grep -w proc_info
ipsw macho disass --vaddr <addr> --count 1200 kc/19G82__iPhone13,2/kernelcache.release.iPhone13,2_3 | grep -B3 '\], #0x4'
```

Дальше: `p_proc_ro` / `pr_task` (через `proc_task`), `task.map`, `ucred.cr_label`,
`fd_ofiles` — тем же способом, затем прогон по остальным сборкам 15.x/16.x.
