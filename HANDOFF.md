# HANDOFF: Ubuntu Touch (Halium 9) на Redmi Note 4/4X MTK (nikel, MT6797)

Состояние на **2026-11-29 20:00 UTC+5**. Всё ниже проверено на реальном устройстве,
если не указано иное.

---

## TL;DR

| Что | Состояние |
|---|---|
| Загрузка Ubuntu Touch | **работает** (uptime 2+ часа без крашей) |
| **SSH по USB-кабелю** | **РАБОТАЕТ** — `ssh phablet@10.15.19.82`, вход по ключу |
| USB RNDIS (сеть на ПК) | **работает** — ПК получает `10.15.19.100/24` по DHCP |
| Дисплей / подсветка | **работает** — `/dev/fb0` 1080x1920x3, backlight 255 |
| Android-контейнер (LXC) | **работает** — 22 процесса, `init`, `servicemanager` |
| **Графический UI** | **НЕ работает** — блокер в Mali, см. ниже |
| adb по USB | нет (`ffs` несовместим с `rndis` в этом ядре) |
| Wi-Fi | не поднят |

**Главный блокер для UI:** драйвер Mali не находит клок `clk_mfg` в DT и вешает
ядро при обращении к `/dev/mali0`. Подробности — `docs/ui-blocker.md`.

---

## 0. Рабочий релиз

**`ut-nikel-46264188490-r14`** — это то, что сейчас работает на телефоне.

```
ut-nikel-bootonly-46264188490.zip   14271197 байт
boot.img md5: 682F1F6125A5479E2891FC359D6EFD8B
ядро: Linux version 3.18.60-nikel-halium-... Sun Nov 29 12:55:49 UTC 2026
```

Внутри: `USB_XHCI_MTK=y`, `USB_MTK_DUALMODE=y`, патч mtu3d, патч bq24296.
Этот же zip содержит правки rootfs (phablet, developer_mode, usbnet, earlylog).

Что **не** входит и лежит только на телефоне / локально:
- `/data/ubuntu.img` с уже применёнными патчами
- `/var/lib/lxc/android/vendor/` (420 библиотек, собран `mkvendor.sh`)
- пропатченный `libpqservice.so` (`patch_libpqservice.py`)
- приватный SSH-ключ (публичная часть — в разделе 1)
- бэкап стокового boot: `/sdcard/ut-nikel-boot-backup.img`
## 1. Как подключиться прямо сейчас

```bash
# ключ лежит в репозитории? НЕТ — приватный ключ не коммитится, см. ниже
ssh -i <путь>/nikel_ed25519 phablet@10.15.19.82
```

- Пользователь: `phablet`, uid **32011**
- Пароль: `phablet` (работает только через `sudo`, sshd пускает по ключу)
- `sudo` с паролем `phablet` даёт **root**
- Порт **22** (обычный `ssh.service`). Порт 8022 (`usb-moded-ssh`) не работает.

**Публичный ключ**, который уже установлен на телефоне:

```
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL5Nr3krrne/aStiwaeQI9wqBGGr9FdkfLpe2WLCwz3w dsh-nikel
```

Он лежит в двух местах (оба нужны — образ и рантайм-оверлей):
- `/home/phablet/.ssh/authorized_keys` (в `ubuntu.img`)
- `/data/user-data/phablet/.ssh/authorized_keys` (рантайм, монтируется поверх)

Если ключ потерян — сгенерируй новый и положи в эти два места из TWRP,
права `700` на `.ssh`, `600` на `authorized_keys`, владелец `32011:32011`.

### Если сеть «пропала»

ПК теряет DHCP-адрес после смены `functions` на телефоне. Задать вручную:

```powershell
New-NetIPAddress -InterfaceAlias "Ethernet 4" -IPAddress 10.15.19.100 -PrefixLength 24
```

---

## 2. Что было сломано и как починено

### 2.1 USB вообще не появлялся на шине (r1–r4)

**Причина:** `scripts/build-halium-kernel.sh` выключает для nikel две опции,
которые burnutec в своём рабочем defconfig **держит включёнными**:

```
CONFIG_USB_XHCI_MTK=y
CONFIG_USB_MTK_DUALMODE=y
```

Без них SSUSB-контроллер не поднимается в device-режиме. Исправлено в
`config/halium-nikel.fragment` (коммит `b3568d8`).

Попутно: сборка падала на `xhci-mtk-driver.c` — он вызывает
`bq24296_set_otg_config()` без `#include <bq24296.h>`, а Makefile собирает
с `-Werror`. Патч `patches/halium/0002-nikel-xhci-bq24296-include.patch`.

### 2.2 Устройство видно, но без драйвера (код 28)

**Причина:** gadget представлялся как **CDC-ECM** (`Class_02&SubClass_06`),
а в Windows нет драйвера ECM. Нужен RNDIS (`Class_E0&SubClass_01&Prot_03`),
который Windows ставит сама (`wceisvista.inf`).

**Решение:** писать `1` в `/sys/class/android_usb/f_rndis/wceis` **до** bind.
В `android.c` это переключает дескрипторы на `USB_CLASS_WIRELESS_CONTROLLER`.
Реализовано в `twrp-zip/files/usbnet.sh`.

### 2.3 `ffs` ломает RNDIS

Проверено двумя контролируемыми экспериментами (с авто-откатом):

```
functions=rndis,ffs  -> rndis0 MISSING
functions=ffs,rndis  -> rndis0 MISSING   (порядок не важен)
functionfs монтируется (ep0 есть), но netdev не создаётся
```

**Вывод:** `ffs` и `rndis` в этой сборке ядра несовместимы. `usbnet.sh`
использует **только `rndis`**. Цена: adb по USB в системе недоступен,
для adb нужен TWRP.

### 2.4 SSH не пускал

Две причины:
1. **Пользователя `phablet` не было в `/etc/passwd`** образа (был только
   `/home/phablet` с uid 32011). Сервисный `chpasswd` никогда не срабатывал.
   Добавлен в passwd/shadow/group/gshadow, пароль `phablet` (sha512-crypt).
2. **sshd принимал только ключ.** В `/etc/ssh/sshd_config.d/` два файла:
   `10-nikel-test.conf` (`PasswordAuthentication yes`) и
   `50-lxc-android-config.conf` (`PasswordAuthentication=no`). По алфавиту
   50 применяется последним и отключает пароль.
   В рантайме `/etc` берётся из оверлея `/data/system-data/etc`, поэтому
   правка образа не помогает — надо править оверлей.

---

## 3. Vendor (Android-библиотеки для UI)

Собрано из раздела `system` (`/dev/mmcblk0p27`, Android **7.1.2, SDK 25**):

```
/var/lib/lxc/android/vendor/lib64/     420 библиотек, 190 МБ
    hw/gralloc.mt6797.so
    hw/hwcomposer.mt6797.so
    egl/libGLES_mali.so          (24 МБ, Mali Midgard r20p0)
    libged.so libgpu_aux.so libgralloc_extra.so libdpframework.so ...
```

Скрипт сборки: `scripts/device/mkvendor.sh`.
Лежит в `ubuntu.img`, переживает перезагрузку (проверено).

Подключение к контейнеру: `mount --bind /var/lib/lxc/android/vendor /android/vendor`
(в рантайме это делает `usbnet.sh`? **НЕТ** — навешивать вручную или юнитом,
см. раздел «Следующие шаги»).

### 3.1 Патч `libpqservice.so`

Цепочка зависимостей:

```
libGLES_mali -> libgpu_aux -> libdpframework -> libpqservice -> __xlog_buf_printf
```

`libpqservice` требовал символ, который определяет `libxlog.so`, но не имел его
в `DT_NEEDED`. Патч (скрипт `scripts/device/patch_libpqservice.py`):

- в `.dynstr` строка `libpqservice.so\0` (16 байт) заменена на
  `libxlog.so` + 6 NUL
- `DT_SONAME` превращён в `DT_NEEDED` с тем же offset

Результат: md5 `0e7f572704b16856ceebe1dedc867626`, размер 117440.
Символ резолвится, ошибка ушла.

### 3.2 Подмена system EGL

Android 9 `libEGL.so` падал на `atrace_end_body`. Нужно навесить vendor-версию:

```bash
mount --bind /vendor/lib64/libEGL.so    /system/lib64/libEGL.so
mount --bind /vendor/lib64/libGLESv2.so /system/lib64/libGLESv2.so
```

**Не сохраняется после перезагрузки.** Нужен systemd-юнит (см. ниже).

---

## 4. БЛОКЕР: Mali вешает ядро

`eglInitialize()` зависает намертво. После открытия `/dev/mali0` перестаёт
читаться даже `/proc/misc` — это блокировка ядра, не таймаут.

**Корень:**

```
Ядро:   CONFIG_MTK_GPU_SUPPORT=y, Mali Midgard r20p0, код kbase слинкован
        (путь gpu_mali/mali_midgard/mali-r20p0/drivers/)
DTB:    mali@13040000, arm,malit860, arm,mali-midgard, buck_vgpu,
        mtcmos-mfg, mfg52m-vcg, mfgsys
НЕТ:    клок с именем "clk_mfg"  <-- драйвер ищет именно его
```

Драйвер печатает:

```
MALI: clk_prepare_enable failed when enabling clk_mfg
MALI: clk_prepare_enable failed when enabling clk_mfg_core0..3
MALI: clk_prepare_enable failed when enabling clk_mfg_async
Continuing without Mali clock control
```

`/dev/mali0` создаётся, но драйвер не инициализирован — обращение вешает ядро.

### Критично: Mir не умеет fbdev

```
/usr/lib/aarch64-linux-gnu/mir1/server-platform/
    graphics-android2.so.16     <- единственная графическая платформа
    input-evdev.so.7
```

Платформы `fbdev` **нет**. Обойти Mali программным рендерингом нельзя.
Mesa/swrast в системе есть, но Mir-платформы под неё нет.

---

## 5. Следующие шаги (по приоритету)

### A. Починить DT — добавить клоки mfg (рекомендую)

Добавить в `nikel.dts` узлы клоков, которые ищет драйвер:
`clk_mfg`, `clk_mfg_core0..3`, `clk_mfg_async`, `clk_mfg_main`, `clk_mfg52m_vcg`.

Источник правды — стоковый DTB (можно вытащить из `boot.img` MIUI) или
`drivers/misc/mediatek/gpu/gpu_mali/mali_midgard/mali-r20p0/`
(`mtk_gpu_utility.c`, `platform/mt6797/`).

Проверять: после сборки в раннем логе должно появиться
`MALI: clk_prepare_enable` без ошибок, и `/proc/mali/utilization` должен
открываться без зависания.

### B. Найти vendor от Android 9

В открытых репозиториях нет: `RM4-Nikel/*` только `cm-13.0` (Android 6),
остальные — 7.1. Нужен LineageOS 16 для nikel (4PDA / Telegram-каналы).
Halium 9 рассчитан на vendor SDK 28.

### C. Автоматизировать bind-mount'ы

Сейчас после каждой перезагрузки нужно вручную навешивать:
- `/vendor` -> `/android/vendor`
- `/vendor/lib64/libEGL.so` -> `/system/lib64/libEGL.so`
- `/vendor/lib64/libGLESv2.so` -> `/system/lib64/libGLESv2.so`

Сделать `nikel-vendor.service` (`Before=lxc@android.service`).

### D. Второстепенное

- **Wi-Fi** не поднят (в NetworkManager только `lo` и `rndis0`)
- **`sensorfwd`, `repowerd`, `bluebinder`, `lomiri-location-service`** циклически
  падают — часть завязана на Android HAL
- **`pulseaudio`**: `module-droid-card-28` не грузится
- **`/` занят на 91%** (3.4G из 3.9G) — можно расширить `ubuntu.img`
  (`resize2fs`, место на `/data` есть: 49 ГБ свободно)
- **Установщик zip падает** на `mount /data/ubuntu.img` в контексте
  `twrp install`, хотя та же команда через `adb shell` работает. Патчить вручную.

---

## 6. Карта разделов (nikel)

```
mmcblk0p1   16384K  recovery  (TWRP, ANDROID!)
mmcblk0p2     512K  para      (у MTK роль misc)
mmcblk0p21  16384K  boot      <- сюда пишется boot.img
mmcblk0p26  530432K cust
mmcblk0p27 3145728K system    <- источник vendor-блобов (Android 7.1.2)
mmcblk0p29 56660975K userdata <- /data, тут ubuntu.img и system-data
```

`/dev/disk/by-partlabel/` работает и в системе, и в TWRP.
Раздела `misc` нет.

---

## 7. Ключевые файлы

| Файл | Что делает |
|---|---|
| `config/halium-nikel.fragment` | USB_XHCI_MTK + USB_MTK_DUALMODE = y |
| `patches/halium/0002-*.patch` | include bq24296.h для xhci |
| `patches/halium/0003-*.patch` | mtu3d: привязка к `mediatek,usb3` (строчные) |
| `twrp-zip/files/usbnet.sh` | RNDIS + wceis + dhcpd, супервизор |
| `twrp-zip/files/95-nikel.ini` | usb-moded: `mode=developer_mode` |
| `twrp-zip/files/earlylog.sh` | снимок dmesg в `/home/phablet/` |
| `twrp-zip/META-INF/.../update-binary` | установщик (ядро + патчи rootfs) |
| `scripts/device/mkvendor.sh` | собрать vendor из раздела system |
| `scripts/device/patch_libpqservice.py` | патч ELF для libxlog |
| `docs/usb-networking.md` | детали RNDIS/wceis |
| `docs/ui-blocker.md` | детали Mali |

---

## 8. Сборка и прошивка

```bash
# сборка (GitHub Actions, ветка ut-nikel)
gh workflow run build-ut.yml --ref ut-nikel

# упаковка в TWRP-zip (обязательно указать run_id!)
gh workflow run pack-twrp-zip.yml -f run_id=<id build-ut>
```

**Внимание:** в `pack-twrp-zip.yml` раньше был хардкод
`RUN_ID: ${{ github.event.inputs.run_id || '46183628379' }}` — из-за него
релизы r2/r3 везли ядро от самой первой сборки. Исправлено: фолбэк убран,
добавлен шаг `Require run_id`, push-триггер удалён.

### Прошивка БЕЗ TWRP (из системы, работает)

```bash
mount -o remount,rw /
# boot-раздел пишется из системы:
dd if=boot.img of=/dev/disk/by-partlabel/boot bs=1048576
sync && reboot
```

Проверено: `/dev/disk/by-partlabel/boot` доступен на запись с root.

### Прошивка через TWRP

```bash
adb push ut-nikel-bootonly-*.zip /external_sd/
adb shell twrp install /external_sd/ut-nikel-bootonly-*.zip
adb reboot
```

Бэкап стокового boot: `/sdcard/ut-nikel-boot-backup.img` (16 МБ).

---

## 9. Диагностика

Ранний лог (переживает перезагрузку):

```
/home/phablet/nikel-dmesg-early.log
```

Содержит: `/proc/cmdline`, полный `dmesg`, `/sys/class/udc`,
`android_usb/functions`, `/sys/class/net`, GPU, framebuffer.

Логи сервисов:

```
/var/log/nikel-usb.log        # usbnet.sh
/var/log/nikel-state.log      # снимок состояния при смене
/home/phablet/...             # ранний лог
```

pstore (только хвост ~64 КБ):

```
/sys/fs/pstore/console-ramoops
/sys/fs/pstore/pmsg-ramoops-0
```

**Важно:** `/var/log` в рантайме — tmpfs, теряется при перезагрузке.
Поэтому ранний лог пишется в `/home/phablet/`.

---

## 10. Известные грабли

1. **`ubuntu.img` показывает 0 байт** в `ls` — это переполнение 32-бит
   (образ ровно 4 ГиБ = 2³²). Реальный размер смотреть через `du -b` или
   маркер-файл `/data/ut-nikel-image.size`.
2. **`e2fsck` в TWRP старый (1.42.9)** — ругается на ext4-флаги, это ложная
   тревога. Проверять монтированием.
3. **`losetup -d` перед монтированием ломает установщик** — если loop занят
   read-only монтированием, `mount -o rw,loop` молча даёт ro. Правильно:
   сначала пробовать `mount`, и только если результат ro — отсоединять.
4. **TWRP `busybox od` не знает `-A`/`-t`** — использовать `od -x | awk '{print $2}'`.
5. **`zip` без `-r`** кладёт запись каталога, но не содержимое — `files/`
   в bootonly-zip был пустым.
6. **PowerShell 5.1 не читает UTF-8 без BOM** — скрипты с кириллицей
   сохранять с BOM.
7. **BOM в YAML** ломает GitHub Actions — коммитить YAML без BOM.
