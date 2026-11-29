# misc_mtx deadlock — the real reason `/dev/mali0` cannot be opened

State on **2026-11-29 ~18:40 UTC** (phone on release r14, kernel
`3.18.60-nikel-halium-g3c9dfd39-dirty`).

This document supersedes the Mali-power theory. The GPU is not the problem at
this level: **no misc device can be opened at all**, and `/dev/mali0` is a misc
device (major 10, minor 44).

---

## Symptom

Every misc device open blocks forever, and `/proc/misc` cannot be read:

```
/dev/alarm           0/10 opens succeeded
/dev/uinput          0/10 opens succeeded
/dev/ashmem          0/10 opens succeeded
/dev/binder          0/10 opens succeeded
/dev/hwbinder        0/10 opens succeeded
/dev/loop-control    0/10 opens succeeded
/proc/misc           0/5  succeeded

/dev/rtc0           10/10 opens succeeded      <- control, major 247, own cdev
```

`/dev/rtc0` is not a misc device and is unaffected. Every major-10 device is
dead. That is the signature of `misc_mtx` being held permanently:
`misc_open()` and `misc_seq_start()` (used by `/proc/misc`) both take it.

It is **not** a kernel hang. The system keeps running — SSH, cpufreq, USB,
battery all work; a second SSH session is fine throughout.

## Timeline

The lock is already held ~90 s after boot, **before anything touches
`/dev/mali0`**:

```
uptime 90.88 s -> /dev/alarm HUNG, /proc/misc HUNG
                  (no process had ever opened /dev/mali0)
```

So the "`open(/dev/mali0)` hangs" idea is wrong as a *cause*: the open hangs
because the mutex is already gone. `mali0` is a victim, not the culprit.

## Who holds it

A daemon is spinning in the kernel at ~98 % CPU, in state `R`, with almost all
of its time in **system** time, and `kill -9` does not remove it:

```
PID   %CPU   TIME  COMMAND
1399  98.9  07:43  ofonod      utime=11  stime=46370     <- first boot
1368  96.3  04:45  sensorfwd   (after ofono was masked)
```

`stime` grows ~98 ticks per second:

```
t0 stime=48972
t1 stime=49267        (3 s later)
```

A task burning pure kernel time forever is looping in kernel code. Because the
process never gets its fd back and `/proc/misc` stays blocked, the loop is
inside `misc_open` — i.e. inside some driver's `->open()` — while holding
`misc_mtx`.

`sensorfwd` maps **libgbinder** and was observed in `openat("/dev/binder")`;
`/dev/binder` is misc 10:55. Both ofono and sensorfwd are hybris clients that
go through binder. That points at the binder/hwbinder open path in this kernel.

Killing the spinner does not help (it cannot be killed while looping in the
kernel), and masking `ofono.service` only moved the spinner to the next
hybris daemon — so the bug is in a shared kernel path, not in one daemon.

## Why this matters for the UI

`misc_mtx` being permanently held means:

- `/dev/mali0` can never be opened → Mali is unreachable regardless of power,
  clocks, or blob ABI. All earlier Mali theories are moot until this is fixed.
- `/dev/binder`, `/dev/hwbinder`, `/dev/ashmem` are all unreachable too, which
  is why `sensorfwd`, `repowerd`, `bluebinder`, `lomiri-location-service` and
  `ofonod` all crash-loop, and why `lxc@android` reports `failed`.

One deadlock explains the whole cluster of failures.

## What has been ruled out

- **GPU power / clocks** — all seven `mfg` clocks are obtained, the external
  buck is FAN53555/FAN53526 (present and probed), `VGPU_EN = 1`, DVFS at
  365 MHz / 910 mV, and `mali0` probes successfully (`Probed as mali0`).
  See `ui-blocker.md`.
- **`status 8`** — this is `version_status` from the `GPU_ID` register, not an
  error.
- **`Continuing without Mali regulator/clock control`** — compile-time
  messages; `CONFIG_REGULATOR`/`CONFIG_COMMON_CLK` are off in kbase by design.
- **Blob/kernel ABI mismatch** — cannot be tested while the device cannot be
  opened at all.

## Next step

Bisect the spinner. Masking `ofono` moved it to `sensorfwd`, so next is to mask
the remaining hybris daemons (`sensorfwd`, `bluebinder`,
`lomiri-location-service`, `repowerd`) and see whether `misc_mtx` frees. If it
does not, the culprit is in the kernel binder path and must be fixed there —
candidates: `binder_open`/`binder_mmap` in this tree, or a MediaTek patch to
`fs/proc/misc.c`.

Useful on-device checks:

```bash
# is the lock still held?
timeout -s KILL 3 sh -c 'exec 9</dev/ashmem' && echo OK || echo HUNG
timeout -s KILL 3 cat /proc/misc >/dev/null && echo OK || echo HUNG

# who is burning kernel time
ps -eo pid,stat,pcpu,time,comm --sort=-time | head
```

Note: `timeout` without `-s KILL` does not work here — the blocking syscall
returns `-ERESTARTSYS` and simply restarts, so a plain `timeout` never fires.
Always use `timeout -s KILL`.
