# HANDOFF: Ubuntu Touch (Halium 9) на Redmi Note 4/4X MTK (nikel, MT6797)

## Статус на 2026-12-06 (ветка ut-nikel, после bcf3931)

| Что | Состояние |
|---|---|
| Загрузка Ubuntu Touch 24.04 (Halium 9, ядро 3.18.60-nikel-halium) | работает, доходит до graphical.target (~1 мин 3 с; 30 с из них — ожидание модема в `nikel-ril`) |
| Графический интерфейс Lomiri | работает (vendor SHIFT6m 8.1 + VNDK 8.1) |
| Дисплей, тач, подсветка | работает |
| Wi-Fi | работает (wmt → wlan0) |
| USB-сеть (RNDIS) + SSH | работает, `nikel-usbnet` как simple-служба |
| Libertine (контейнер noble, apt) | работает |
| Медиакодеки (mediacodec, OMX из 8.1) | служба запущена; аппаратное декодирование не проверено |
| Модем / RIL | ril_0/ril_1 Online, без SIM звонки не проверены |
| Bluetooth | hci0 поднимается (патч MWS), с устройством не проверено |
| NVRAM | монтируется `nikel-nvdata.service` |
| Отпечаток (FPC1145) | не работает, biometryd замаскирован |
| Камера (основная S5K3L8) | превью работает без калибровки (LSC выключен); фронталка не отвечает, AF не проверен |
| Звук, GPS, NFC, SD/OTG | не проверены |
| apparmor.service | failed, не разобран |

Обновление системы — новым rootfs/boot из GitHub Actions (TWRP-zip), OTA нет.

### Камера: где остановились (issue #2)
- EEPROM i2c-2 0x58 (8-bit 0xB0), заголовок `ff 00 0b 01` = 0x010b00ff (стандартный MTK). Дамп: `/userdata/eeprom-0x58-20261201.bin`.
- Ядро (патч 0013): S5K3L8 в `g_camCalList`, проверка CID проходит (`nikel cid 0x10b00ff at 0x58` в dmesg).
- HAL SHIFT6m (libcameracustom, CamCal ver1210) открывает `/dev/CAM_CAL_DRVCAM_CAL_DRV`; ссылку ставит `nikel-camcal-link.service`.
- Стена: таблица layout HAL ждёт ID модулей SHIFT (0x02/0xdd/0x23/0x24, CID 0xff) → `LayoutType 0x8`, `ERR_NO_SHADING`/`ERR_NO_3A_GAIN`, pregain 0.
- Дальше: найти в libcameracustom раскладку SHIFT (смещения ID/AWB/LSC) и отдавать из ядра EEPROM nikel в этой раскладке.

### Следующие шаги
1. Отпечаток: проверить HAL FPC в vendor и драйвер в ядре, затем снять маску biometryd.
2. Камера, звук, GPS, SD — проверить.
3. Bluetooth и звонки с SIM — проверить на деле.
4. Разобрать рост времени загрузки и apparmor.service.

---

> Ниже — история до 2026-11-30 (часть блокеров уже снята).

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

**Главный блокер для UI:** обращение к `/dev/mali0` вешает ядро. Питание и клоки
GPU при этом в порядке — это проверено по раннему dmesg (см. §4). Подробности —
`docs/ui-blocker.md`.

---

## 2026-11-30: правки производительности (ветка ut-nikel)

Подробно — `docs/performance.md`. Кратко:

- ядро: `patches/halium/0005..0009` — PBM больше не резервирует 3000 мВт под
  неработающий модем (CPU/GPU получают бюджет), gpufreq pbm-ignore снимает
  текущий лимит, PPM DLPT-политика выключена по умолчанию, HICA = 4L_LL без
  лимита big, DLPT-ребут не срабатывает на зарядке, убран printk-шум
  (ENOSYS-дампы, cpufreq, ccmni, pbm/ppm); `CONFIG_DEBUG_SPINLOCK` выключен.
- rootfs (юниты в `/usr/lib/systemd/system`): `nikel-vendor.service`,
  `nikel-vndk.service` (VNDK bind-mount), `nikel-android-hals.service`
  (gralloc/hwcomposer/configstore/power HAL), `nikel-wifi.service` (wmt → wlan0),
  `nikel-cpu-tune.service` (interactive + PPM), drop-in для pulseaudio,
  `device-hacks` больше не висит.
- `/etc/systemd/system` на телефоне — persistent (`/data/system-data`), поэтому
  новые юниты положены в `/usr/lib/systemd/system`; старый `nikel-vendor.service`
  из `/etc` перекрывает одноимённый из образа (содержимое совпадает).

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

## 4. БЛОКЕР: обращение к `/dev/mali0` вешает ядро

`eglInitialize()` зависает намертво. После открытия `/dev/mali0` перестаёт
читаться даже `/proc/misc` — это блокировка ядра, не таймаут.

### 4.1 Что опровергнуто (важно)

Ранняя версия этого документа говорила, что драйвер Mali не находит клок
`clk_mfg` и поэтому не инициализируется. **Это неверно.** Ранний dmesg с
устройства (`nikel-dmesg-early.log`) показывает обратное.

**Клоки получены — все семь:**

```
[    1.027150] mali 13040000.mali: xxxx mfg_async:ffffffc04e6a6000
[    1.027183] mali 13040000.mali: xxxx mfg:ffffffc04e6a60c0
[    1.027207] mali 13040000.mali: xxxx mfg_core0:ffffffc04e6a63c0
[    1.027231] mali 13040000.mali: xxxx mfg_core1:ffffffc04e6a6300
[    1.027255] mali 13040000.mali: xxxx mfg_core2:ffffffc04e6a6240
[    1.027280] mali 13040000.mali: xxxx mfg_core3:ffffffc04e6a6180
[    1.027336] mali 13040000.mali: xxxx mfg_main:ffffffc04e6a8cc0
```

Ненулевые указатели `struct clk *` — `clk_get()` отработал для всех.
Строк `clk_prepare_enable failed` в логе нет вообще.

**Драйвер Mali инициализируется успешно:**

```
[    1.028470] mali 13040000.mali: GPU identified as 0x0880 r1p0 status 8
[    1.028770] mali 13040000.mali: Protected mode not available
[    1.030198] mali 13040000.mali: Probed as mali0
```

Более ранние `Early platform initialization failed` / `probe deferral`
(0.750 с) — обычный `-EPROBE_DEFER`, он разрешается к 1.03 с.

**`Continuing without Mali clock/regulator control` — не ошибка.** Это
compile-time сообщения: в `kbase` не включены `CONFIG_REGULATOR` и
`CONFIG_COMMON_CLK`, поэтому драйвер Mali сознательно **не** управляет
питанием и клоками сам. Так устроен MediaTek: этим владеет `gpufreq`.

### 4.2 Питание GPU есть, им управляет gpufreq

nikel использует внешний бак **FAN53555/FAN53526** (тот же, что на SHIFT),
RT5735 не распаян:

```
[    0.275223] [dt_get_extbuck_info] fan53526_exist = 1
[    0.712893] [FAN53555] Success to register fan53555 i2c driver.
[    0.898048] [FAN53555] [fan53555_hw_component_detect] exist=1, Reg[0x03][7:5]=0x4
[    0.898573] [FAN53555] [fan53555_driver_probe] g_fan53555_hw_exist=1, g_fan53555_driver_ready=1
[    0.896127] rt5735_i2c_probe chip not match          <- RT5735 на nikel НЕТ
```

Дальше `gpufreq` забирает бак и включает VGPU:

```
[    0.898591] [Power/gpufreq] @mt_gpufreq_ext_ic_init
[    0.898876] [Power/gpufreq]  check VGPU_EN
[    0.898954] [Power/gpufreq] VGPU_EN = 1
[    0.899032] [Power/gpufreq] VGPU_SLEW = 1
[    0.899904] [Power/gpufreq] GPU current frequency = 365000KHz
[    0.900064] [Power/gpufreq] GPU current volt = 910mV
[    1.012440] [Power/gpufreq] mt_gpufreq enabled by ptpod
```

DVFS-таблица валидна: 7 OPP, 238–700 МГц, `GPU frequency bounding from efuse = 2`.

**Вывод: блокер не в питании и не в клоках. Правки DT (старый путь A) не нужны.**

### 4.3 Что тогда виснет

Зависание происходит после успешного probe, то есть при первом реальном
обращении userspace к драйверу. Ранний лог обрывается на 6.5 с (до `lomiri`),
поэтому точного места в нём нет. Основные подозрения:

1. **Несовпадение ABI блоба и ядра.** `libGLES_mali.so` из Android 7.1.2
   (SDK 25), ядро под Halium 9. ioctl-структуры kbase между сборками r20p0
   отличаются; неверный размер аргумента вешает очередь ядра намертво —
   совпадает с симптомом (умирает даже `/proc/misc`).
2. **`status 8` в строке probe** — поле регистра `GPU_STATUS`. Если это
   «GPU не отвечает на power-on», значит питание подано, но не подняты
   power domain `mtcmos-mfg` / `mfgsys` (kbase их сам не включает, т.к.
   `CONFIG_COMMON_CLK` выключен — это должен делать gpufreq).
3. **`libhwc2.so.1` compat-слой HWC1→HWC2.** Блоб — HWC1
   (`hwc_display_contents_1`, `HWCDispatcher`). Если compat-слой зовёт HWC1
   с неверными аргументами, зависание придёт из hwcomposer, не из Mali.

### 4.4 Критично: Mir не умеет fbdev

```
/usr/lib/aarch64-linux-gnu/mir1/server-platform/
    graphics-android2.so.16     <- единственная графическая платформа
    input-evdev.so.7
```

Платформы `fbdev` **нет**. Обойти Mali программным рендерингом нельзя.
Mesa/swrast в системе есть, но Mir-платформы под неё нет.

---

## 5. Следующие шаги (по приоритету)

### A. Снять полный dmesg вокруг зависания (делать первым)

Пока нет полного лога, любая правка — гадание. Нужно понять, виснет ли ядро
в `kbase_ioctl` (тогда виноват ABI блоба, путь B) или в hwcomposer (путь C).

```bash
# сначала пишем лог в файл на /data, чтобы пережить ребут (/var/log - tmpfs)
dmesg -n 8
dmesg > /data/nikel-before.txt
# ... один вызов eglInitialize() ...
# если зависло - Power+VolUp 10 с, лог уже снят заранее
```

### B. Если виснет в kbase ioctl — взять Mali-блоб от Android 9

Ядро под Halium 9, блоб SDK 25. Нужен `libGLES_mali.so` из Android 9
прошивки nikel (LineageOS 16, 4PDA / Telegram-каналы). В открытых
репозиториях A9 для nikel нет: `RM4-Nikel/*` только `cm-13.0` (Android 6),
`AdrianoMartins/*` — `cm-14.1`.

### C. Если виснет в hwcomposer — проверить compat-слой

`libhwc2.so.1` содержит compat (`hwc2_compat_device_new`,
`hwc2_compat_display_*`), оборачивающий HWC1. Проверить корректность
аргументов и совместимость `gralloc.mt6797.so` с новым `libgrallocmapper`.

### D. Автоматизировать bind-mount'ы

Сейчас после каждой перезагрузки нужно вручную навешивать:
- `/vendor` -> `/android/vendor`
- `/vendor/lib64/libEGL.so` -> `/system/lib64/libEGL.so`
- `/vendor/lib64/libGLESv2.so` -> `/system/lib64/libGLESv2.so`

Сделать `nikel-vendor.service` (`Before=lxc@android.service`).

### E. Второстепенное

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
