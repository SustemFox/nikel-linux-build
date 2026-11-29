> **Текущее состояние проекта → [HANDOFF.md](HANDOFF.md)**
>
> Кратко (2026-11-29, проверено на устройстве):
> - Ubuntu Touch (Halium 9) **загружается и работает**
> - **SSH по USB-кабелю работает**: `ssh phablet@10.15.19.82` (RNDIS, ПК получает 10.15.19.100/24)
> - Дисплей работает: `/dev/fb0` 1080x1920x3, подсветка управляется
> - **UI заблокирован**: драйвер Mali не находит клок `clk_mfg` в DT и вешает ядро
>   при обращении к `/dev/mali0`. Подробности: [docs/ui-blocker.md](docs/ui-blocker.md)
> - USB-сеть: [docs/usb-networking.md](docs/usb-networking.md)
# nikel-linux-build

Сборка Linux для Redmi Note 4X (Xiaomi nikel, MediaTek MT6797 / Helio X20).

Репозиторий **не хранит исходники ядра** — workflow сам клонирует публичные деревья.
Здесь лежат только workflow, скрипты и конфиги.

| Workflow | Что делает |
|---|---|
| `build-3.18.yml` | downstream 3.18.22 (`Ruben1863/android_kernel_xiaomi_nikel`) + тулчейн `aarch64-linux-android-4.9` → `Image.gz-dtb`, dtb |
| `build-mainline.yml` | upstream `torvalds/linux` + fragment `config/mainline-nikel.fragment` → `Image`, dtb |
| `build-initramfs.yml` | Alpine minirootfs (aarch64) + `init` → `initramfs.cpio.gz` (пользовательское пространство) |

## Запуск из терминала

```bash
S=~/skills/github/scripts
sh $S/gh.sh runs SustemFox/nikel-linux-build                  # список запусков
sh $S/gh.sh run  SustemFox/nikel-linux-build <id>            # статус
sh $S/gh.sh logs SustemFox/nikel-linux-build <id>           # лог
sh $S/gh.sh artifact SustemFox/nikel-linux-build <id> ./out  # забрать артефакты
```

## Самопочинка сборки

Дерево MediaTek 3.18 собрано ALPS-ом, где `-I` заданы вручную в каждом Makefile,
и часть vendor-заголовков не резолвится. Workflow чинит это сам:

1. `make -k` — не останавливается на первой ошибке, показывает все отсутствующие заголовки;
2. `scripts/fix-from-build-log.py` разбирает `build.log`, определяет каталог сборки
   (префикс до `/./` в пути `.o`) и дописывает недостающий `-I` в нужный Makefile;
3. пересборка — до 40 итераций.

Исходники ядра не правятся — меняются только Makefile'ы.

## Установка на телефон

Итоговый файл — `boot.img` (Android boot image, ~16 МБ), прошивается в раздел `/boot`.

Состав:

| Часть boot.img | Источник |
|---|---|
| `kernel` | наша сборка `Image.gz-dtb` |
| `kernel_dtb` | стоковый dtb (не трогаем — соответствует рабочему железу) |
| `ramdisk.cpio` | наш Linux initramfs (Alpine + busybox) |
| header | cmdline для Linux: `console=ttyMT0,921600n1 root=/dev/ram0 rootwait` |

Пересборка на телефоне (root + `magiskboot`):

```bash
magiskboot unpack -h boot-stock.img     # в /data/local/tmp/boot
cd /data/local/tmp/boot
cp Image.gz-dtb kernel
cp initramfs.cpio.gz ramdisk.cpio
# поправить header: cmdline=console=ttyMT0,921600n1 root=/dev/ram0 rootwait init=/init
magiskboot repack boot-stock.img /sdcard/boot-linux.img
```

Прошивка: TWRP → Install → Boot/System. Откат — стоковый `magisk_patched-*.img`.

## Известные ограничения

- Wi-Fi (CONSYS MT6631) и камера — Android-проприетарные, в Linux-руте не заработают;
  для сети — USB-донгл.
- Дисплей в 3.18 идёт через MTK-овский `mtkfb` (не DRM) — fb-консоль работает,
  X/Wayland поверх mainline-DRM — нет.
- LCM: стоковое ядро реально работает с панелью **nt35532 (BOE)**, 1080×1920
  (в dmesg — `nt35532--boe--tps65132_enable`). Записи `rm67191_fhd_dsi_vdo` и
  `r63419_wqhd_...` в DT не используются — патчить LCM не нужно.

Подробности: `references/nikel-build.md`.
