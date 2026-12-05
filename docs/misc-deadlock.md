# misc_mtx deadlock — что уже известно

> **Актуальный статус (2026-12-06):** Блокер снят патчем `patches/halium/0004-nikel-misc-refuse-duplicate-register.patch`. Текст ниже сохранён как история расследования.

Состояние на **2026-11-30**, релиз r14, ядро
`3.18.60-nikel-halium-g3c9dfd39-dirty`.

Документ заменяет теорию про питание Mali. GPU тут ни при чём: **на телефоне
нельзя открыть ни одно misc-устройство**, а `/dev/mali0` — это misc 10:44.

---

## Симптом

Любое открытие misc-устройства висит навсегда, `/proc/misc` не читается:

```
/dev/alarm           0/10 открытий
/dev/uinput          0/10
/dev/ashmem          0/10
/dev/binder          0/10
/dev/hwbinder        0/10
/dev/loop-control    0/10
/proc/misc           0/5

/dev/rtc0           10/10        <- контроль, major 247, свой cdev
```

`/dev/rtc0` — не misc-устройство и работает. Все major-10 мертвы. Это подпись
навсегда захваченного `misc_mtx`: его берут и `misc_open()`, и
`misc_seq_start()` (через который читается `/proc/misc`).

Это **не** зависание ядра: система жива, SSH, cpufreq, USB, батарея работают,
вторая SSH-сессия открывается свободно.

## Таймлайн

Мьютекс захвачен уже через ~20 секунд после загрузки, **до того как кто-либо
открывает `/dev/mali0`**:

```
uptime 53 s  ->  /dev/ashmem HUNG, /proc/misc HUNG
```

Значит «`open(/dev/mali0)` вешает» — не причина, а следствие. `mali0` —
жертва, как и все остальные misc-устройства.

## Кто держит

В ядре крутится процесс в состоянии `R` на ~100% CPU, почти всё время в
**system time**, и `kill -9` его не снимает:

```
PID   STAT  %CPU   TIME      COMMAND
1524  R     98.8   00:08:02  mount -t squashfs /tmp/syscheck-squashfs-4148317309 /tmp/syscheck-mountpoint-1785259302
```

`stime` растёт примерно на 100 тиков в секунду:

```
t0 stime=48972
t1 stime=49267      (через 3 с)
```

Задача, которая вечно жжёт чистое время ядра, крутится в коде ядра. FD она
так и не получает, а `/proc/misc` остаётся заблокированным, значит цикл —
внутри чьего-то `->open()` под `misc_mtx`.

### Что именно открывает `mount`

`/dev/loop-control` (misc 10:237). Именно его открывает
`loop_control_get_free()` в `drivers/block/loop.c`, когда `mount -t squashfs`
собирает loop-устройство.

Источник этих монтирований — **snapd**, его `syscheck` при старте проверяет
поддержку squashfs:

```
/usr/lib/snapd/snapd: github.com/snapcore/snapd/syscheck.CheckSystem
                      syscheck-squashfs-  syscheck-mountpoint-
```

Такие `mount` плодятся десятками и не умирают:

```
1524     1  R  00:08:02  mount -t squashfs /tmp/syscheck-squashfs-4148317309 ...
3828     1  D  00:00:00  mount -t squashfs /tmp/syscheck-squashfs-3567389011 ...
4785     1  D  00:00:00  mount -t squashfs /tmp/syscheck-squashfs-1220338376 ...
5744     1  D  00:00:00  mount -t squashfs /tmp/syscheck-squashfs-2347418050 ...
6712  6675  D  00:00:00  mount -t squashfs /tmp/syscheck-squashfs-139957758 ...
```

Первый завис навсегда (и держит мьютекс), остальные висят в `D` на том же
мьютексе. Отсюда и load average 40+.

### Проверено: баг не привязан к конкретному процессу

Замаскировали `snapd.service` и `snapd.socket`, перезагрузились — `syscheck`
больше не запускается, `mount` не появляется. **Зависание осталось**, и
спиннером стал первый, кто вообще открыл misc-устройство в этой загрузке:

```
uptime 63 s -> /dev/ashmem HUNG, /proc/misc HUNG
1262  R  97.5  00:01:23  mediaextractor
```

То есть крутится не «mount» и не «ofonod» и не «sensorfwd» — крутится **любой**
первый открыватель. Это прямо указывает на цикл в общем списке `misc_list`:
`misc_open()` берёт `misc_mtx`, идёт по `list_for_each_entry(c, &misc_list, list)`
и не находит конца, потому что список зациклен.

Раньше это же подтвердилось с другой стороны: в первой загрузке спиннером был
`ofonod` (открывает `/dev/hwbinder`), после его маскировки — `sensorfwd`
(тоже binder), потом — `mount`. Процесс меняется, поведение то же.

Список зацикливается, если `misc_register()` вызван дважды для одной и той же
структуры (повторный `list_add` на уже связанный узел даёт петлю), либо если
`misc_deregister()` вызван дважды. Искать надо драйвер, который регистрирует
misc-устройство не один раз.

## Почему детекторы не сработали

В ядре включены `MAGIC_SYSRQ` и `STACKTRACE`, но **нет**
`FUNCTION_TRACER`, `KPROBES`, `LOCKUP_DETECTOR`, `DETECT_HUNG_TASK`.
Плюс размотчик сломан:

- `sysrq l` печатает на каждый CPU ровно две строки —
  `CPU N: / Call trace: / dump_backtrace+0x0/0x170`, то есть сам себя;
- `sysrq t` и `sysrq w` — то же самое, у всех задач одинаковый «стек»;
- `/proc/PID/stack` пуст или содержит `0xffffffc001819000` / `el1_preempt`;
- `/proc/kcore` и `/dev/mem` отсутствуют.

Поэтому PC спиннера снаружи не достать. Нужны `LOCKUP_DETECTOR`
(softlockup вызовет `show_regs` с настоящим PC) и `FRAME_POINTER`
(починит цепочку кадров).

## Что уже исключено

- **Питание и клоки GPU** — все семь клоков `mfg` получены, бак
  FAN53555/53526 найден и работает, `VGPU_EN = 1`, DVFS 365 МГц / 910 мВ,
  драйвер поднялся (`Probed as mali0`). Подробности — `ui-blocker.md`.
- **`status 8`** — это `version_status` из регистра `GPU_ID`, не ошибка.
- **`Continuing without Mali regulator/clock control`** — compile-time
  сообщения: в kbase выключены `CONFIG_REGULATOR` / `CONFIG_COMMON_CLK`.
- **ABI блоба и ядра** — проверить нельзя, пока устройство не открывается.

## Отдельная странность: дубликат `flashlightdrv`

На 0.77 с драйвер вспышки пытается зарегистрировать уже занятое имя:

```
sysfs: cannot create duplicate filename '/class/flashlightdrv'
kobject_add_internal failed for flashlightdrv with -EEXIST
kd_camera_flashlight: probe of kd_camera_flashlight.0 failed with error -1
```

При этом класс существует и создан кем-то другим:

```
/sys/class/flashlightdrv/kd_camera_flashlight
  -> ../../devices/virtual/flashlightdrv/kd_camera_flashlight
```

Значит в ядре **два** драйвера вспышки, и один из них регистрирует класс
`flashlightdrv` первым. `kd_camera_flashlight` — это misc-устройство, и он
как раз кандидат на двойную регистрацию. Проверять первым делом.

## Ложный след: squashfs

`CONFIG_SQUASHFS_DECOMP_MULTI=y` включает многопоточную распаковку. Отключение
(`CONFIG_SQUASHFS_DECOMP_SINGLE=y`) уберёт `mount -t squashfs` от snapd, но
эксперимент показал, что это **не помогает**: спиннером становится следующий
же открыватель misc-устройства. Только маскирует симптом.

## Дальше

1. Собрать ядро с `LOCKUP_DETECTOR`, `DETECT_HUNG_TASK=30`,
   `DEBUG_MUTEXES`, `FRAME_POINTER`, `PROC_KCORE` (сборка `46387348599`).
   Без `PANIC_ON_OOPS`/`BOOTPARAM_HUNG_TASK_PANIC`: pstore на устройстве нет,
   паника выбросит отчёт, а так мы прочитаем его из dmesg по SSH.
2. Загрузиться, дождаться softlockup, снять dmesg.
3. По `System.map`/`vmlinux` (теперь кладутся в артефакт) превратить PC в
   имя функции.
4. По результату — либо откатить `flashlightdrv` в `kd_camera_flashlight`,
   либо чинить конкретный `->open()`.
