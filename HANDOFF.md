# HANDOFF: Ubuntu Touch (Halium 9) на Redmi Note 4/4X MTK (nikel, MT6797)

Обновлено: 2026-11-29 01:20 (UTC+5). Для продолжения другим ИИ или человеком.

## Цель и выбор
- Устройство: Xiaomi Redmi Note 4 / 4X MTK, кодовое имя nikel, SoC MediaTek Helio X20 (MT6797).
- Цель: Ubuntu Touch на Halium 9. Приоритет — Wi-Fi (звонки не важны).
- Путь: ядро UBports `kernel-shift-mt6797` (ветка halium-9.0, gitlab.com/ubports/porting/community-ports/android9/shift6m) + 14 патчей burnutec (nikel-драйверы из github.com/burnutec/Redmi-Note-4-nikel-on-Lineage-Os-15.1).
- Образец порта: UBports SHIFT6m (тот же SoC): gitlab.com/ubports/porting/community-ports/android9/shift6m/shift-shift6m. Ещё образец: Gemini PDA UT 24.04 (gitlab .../android9/planet-geminipda).

## Репозиторий
- github.com/SustemFox/nikel-linux-build
  - ветка `halium-burnutec`: ядро; workflow `.github/workflows/build-halium.yml` (inputs: lcm, ramdisk_url, cmdline), скрипт `scripts/build-halium-kernel.sh`, фрагмент `config/halium-nikel.fragment`.
  - ветка `ut-nikel` (в работе с 2026-11-29 00:52): адаптация по образцу shift6m (deviceinfo, overlay, CI для boot.img + ubuntu.img). Проверь её состояние в репо.

## Готово
- Run 46181648715: ядро Image.gz-dtb 8,8 МБ, nikel.dtb. check-kernel-config: 74 замечания (netfilter, TOMOYO/SMACK, anbox-binder).
- Run 46182676518: `boot-halium-nikel.img` 14,2 МБ (влезает в recovery 16 МиБ). Ramdisk: https://github.com/halium/initramfs-tools-halium/releases/download/dynparts/initrd.img-touch-arm64. Cmdline: `bootopt=64S3,32N2,64N2 console=tty0 apparmor=1 security=apparmor systempart=/dev/disk/by-partlabel/system`. Параметры: base 0x40078000, kernel 0x8000, ramdisk 0x04f88000, tags 0x03f88000, page 2048, header v0.
- Артефакты: папки `nikel/build-<run_id>/` в этом проекте.

## НЕ проверено на телефоне
- Ни одна сборка не прошивалась. Тест отложен пользователем.
- Тест: бэкап recovery → `fastboot flash recovery boot-halium-nikel.img` → загрузка в recovery (Vol+ + Power). Ожидание: USB RNDIS на ПК, `telnet 192.168.2.15`.
- Панель по умолчанию Tianma NT35596; у BOE NT35532 экран может не загореться (LCM надо переносить от Ruben1863/xzyylx00).

## Ловушки
- У nikel нет boot2 и нет vendor-раздела. Тестовые boot.img — в recovery.
- LK держит WDT ~10 с.
- Нет готового treble-вендора: главная оставшаяся работа — vendor из LOS 15.1 burnutec (Android 8.1) под Halium 9.

## Следующие шаги
1. Закончить ветку ut-nikel: CI собирает boot.img + ubuntu.img.
2. Vendor: собрать treble vendor.img из LOS 15.1 burnutec/CoreXGT.
3. Тест на телефоне, лог через telnet/dmesg.
4. Wi-Fi: WMT (/dev/wmtWifi, enable-wifi.sh из gemian/lxc-android), udev 70-mt6797.rules.

## Файлы в проекте
- nikel/DOSSIER.md — железо, драйверы, все ссылки.
- nikel/OMEGA_GEMIAN.md — Redmi Pro, Gemian, план (§3).
- nikel/mt6797-xiaomi-nikel.dts — черновик DTS для mainline (не компилировался).

## Ветка ut-nikel (2026-11-29): адаптация UT по образцу SHIFT6m — СОБРАНО
- Ветка: github.com/SustemFox/nikel-linux-build/tree/ut-nikel (от halium-burnutec, коммит 90f63dd).
- Образец: shift-shift6m master 2311722e; build tools: halium-generic-adaptation-build-tools main d1df556b (закреплён в `ut/build-ut.sh`, TOOLS_REF).
- Файлы:
  - `ut/deviceinfo` — codename nikel, параметры boot как у стока/SHIFT6m (base 0x40078000, kernel 0x8000, ramdisk 0x04f88000, tags 0x03f88000, second 0x00e88000, page 2048, header v0), cmdline `bootopt=64S3,32N2,64N2`, halium 9, UT 24.04-2.x, system_partition_size 3221225472 (3 ГиБ: burnutec BoardConfig «measured on nikel /proc/partitions»).
  - `ut/overlay/` — из shift6m: udev 70-mtk.rules, lxc-android-config/device-hacks (wmtWifi), ofono ril_subscription.conf (2 слота), HYBRIS_LD_LIBRARY_PATH (vndk-26), audiosystem-passthrough, android.conf (GRID_UNIT_PX 21→18 под 5,5" 1080p — подобрано, не проверено). `init.mt6797.usb.rc` в shift6m нет — не добавлен.
  - `ut/build-ut.sh` — берёт готовый Image.gz-dtb (+модули), делает boot.img (make-bootimage.sh, dynparts initrd), device_nikel.tar.xz (build-tarball-mainline.sh usrmerge), затем prepare-fake-ota.sh + system-image-from-ota.sh → ubuntu.img → zstd.
  - `.github/workflows/build-ut.yml` — ядро (scripts/build-halium-kernel.sh, теперь с INSTALL_MOD_PATH → modules_install) → ut/build-ut.sh; inputs ut_release (24.04-2.x|24.04-1.x|focal), image_size (по умолчанию 4096M). Триггер: push в ut-nikel (paths ut/**, workflow, scripts, config, patches) и вручную.
- Run 46183628379 — success с первой попытки (~13 мин). Артефакты: nikel-ut-boot-1 (boot.img 14 243 840 Б — влезает в recovery 16 МиБ; device_nikel.tar.xz; Image.gz-dtb; config; build.log), nikel-ut-rootfs-1 (ubuntu.img.zst 968 МиБ, ubuntu.img 4 ГиБ).
- Локально: `nikel/build-46183628379/out/{boot.img,device_nikel.tar.xz,ubuntu.img.zst}`, `work/out/{Image.gz-dtb,config,build.log}`, `ci-job.log`.
- Rootfs: UT 24.04-2.x android9plus rootfs (ci.ubports.com lastSuccessfulBuild) + Halium 9 GSI generic_arm64 (halium_halium_arm64.tar.xz) + device tarball. Занято ~3,45 ГиБ из 4 ГиБ → **в раздел system (3 ГиБ) НЕ влезает**. Схема установки: ubuntu.img кладётся файлом `/data/ubuntu.img` (initrd halium dynparts: layout «legacy», проверено по исходнику scripts/halium, identify_file_layout). systempart в cmdline поэтому не задан. Для варианта «в раздел system» нужен меньший образ (попробовать ut_release=focal) и cmdline `systempart=/dev/disk/by-partlabel/system`.
- Мелочи: LOCALVERSION дублируется (`3.18.60-nikel-halium-nikel-halium-g3c9dfd39-dirty`, фрагмент и env оба задают) — косметика. Модули: br_netfilter, xt_physdev.

### Как прошить (НЕ проверено)
1. Бэкап recovery/boot/nvram/nvdata/proinfo (TWRP).
2. `fastboot flash recovery out/boot.img` (Android/TWRP остаются в boot).
3. В TWRP (загрузиться через `fastboot boot` или временно вернуть TWRP в recovery — у nikel recovery один; удобнее TWRP держать на SD/ПК): `zstd -d ubuntu.img.zst` на ПК → `adb push ubuntu.img /data/ubuntu.img`.
4. Перезагрузка в recovery (Vol+ + Power) → ожидать RNDIS 10.15.19.82 (UT) / telnet 192.168.2.15 (halium-boot debug), `ssh phablet@10.15.19.82` (в образе включены ssh без пароля и usb-tethering, adbd insecure — devel-сборка).

### Риски / не проверено
- **Нет /vendor** → Android-контейнер (LXC, Halium GSI) не поднимет HAL: ни графики (hwcomposer), ни Wi-Fi через HAL. Ожидаемо: загрузка до initrd/systemd, SSH по USB, UI — нет.
- UT 24.04 (systemd свежий) на ядре 3.18: SHIFT6m на том же ядре собирается этими же tools с 24.04 по умолчанию, но работоспособность 24.04 на 3.18 не проверена. Запасной: ut_release=focal.
- Панель Tianma по умолчанию (BOE — экран не загорится).

## Vendor для Halium 9 на nikel (исследование, без сборки)
- **burnutec LOS 15.1**: ROM-zip нигде не опубликован (GitHub releases пусто), собирается скриптами `nikel_build/` локально. Ключевое: SoC-userspace там = **vendor.img SHIFT5me ShiftOS 8.1** (`nikel_build/BUILDING.md`: «vendor.img … SHIFT5me ShiftOS 8.1 vendor image | SHIFTPHONES' firmware»; проприетарь не выкладывается). На nikel сборка non-Treble: `TARGET_COPY_OUT_VENDOR := system/vendor`, init-скрипты vendor перенесены в ramdisk.
- **CoreXGT**: релиз есть только для LOS 14.1 (Android 7.1): https://github.com/CoreXGT/nikel-lineageosA7.1-release/releases/tag/v1.0.0 (lineage-14.1-20261014-UNOFFICIAL-nikel.zip, 442 МБ) — не Treble и не 8.1, для Halium 9 не годится. CoreXGT/RedmiNote4-nikel-LineageOS15.1 (форк burnutec) — релизов нет.
- **Вывод (рекомендация)**: брать не «вендор из LOS 15.1», а его первоисточник — treble vendor.img SHIFT5me (или SHIFT6m) ShiftOS 8.1: на нём же живёт UT-порт SHIFT6m (Halium 9 GSI + этот вендор). Затем наложить nikel-правки из `burnutec/.../device_xiaomi_nikel`: `proprietary-files-nikel.txt` (блобы MIUI: отпечаток, камера), патчи камерных библиотек из `extract-files.sh`, `rootdir/fstab.mt6797`, `init.nikel.rc`, `init.project.rc`, `manifest.xml` (без keymaster/gatekeeper/bootctrl), `fingerprint/` HAL-обёртка, прошивки WMT/Wi-Fi из стокового `system/etc/firmware`. Где официально скачать ShiftOS 8.1 для SHIFT5me/6m — **не проверено** (искать на shiftphones.com / в вики SHIFT, либо снять дамп vendor с живого SHIFT).
- **Куда положить** (у nikel нет vendor-раздела):
  a) `/data/vendor.img` (ext4-файл) + монтирование loop до старта LXC (хук в lxc-android-config / ramdisk-overlay, либо правка fstab Android-контейнера) — **не проверено**, initrd halium сам vendor-файл не монтирует.
  b) Распаковать вендор каталогом внутрь rootfs (`system/android/vendor` в device tarball; build-tarball-mainline.sh этот путь уже учитывает) — проще всего, но проприетарь нельзя публиковать в публичном репо/артефактах: только локальная сборка или приватный репо.
  c) Переразметка (cache 432 МиБ мал; трогать userdata/GPT рискованно) — не рекомендую.
- Ссылки: https://github.com/burnutec/Redmi-Note-4-nikel-on-Lineage-Os-15.1 (nikel_build/BUILDING.md, device_xiaomi_nikel/README-device.md, BoardConfig.mk, extract-files.sh) · https://gitlab.com/ubports/porting/community-ports/android9/shift6m/shift-shift6m · https://github.com/CoreXGT/nikel-lineageosA7.1-release/releases

## Следующий шаг
1. Тест на телефоне: boot.img → recovery, ubuntu.img → /data, цель — SSH/telnet и dmesg (даже без вендора).
2. Найти ShiftOS 8.1 vendor.img SHIFT5me/6m; собрать vendor по варианту (b) локально; добавить в ut/build-ut.sh опцию VENDOR_DIR (подкладывать в TMP/system/android/vendor перед build-tarball).
3. Если 24.04 не стартует на 3.18 — пересобрать с ut_release=focal (workflow_dispatch).

## Решение по тесту (2026-11-29 01:18)
- Пользователь протестирует завтра (2026-11-29 днём). Договорились шить в **boot** (не recovery): бэкап boot в TWRP → ubuntu.img в /data → `fastboot flash boot boot.img`. TWRP остаётся, откат — восстановление boot из бэкапа.
- Почему 8.1 vendor: для MT6797 нет вендора Android 9; Halium 9 работает поверх Treble-вендора 8.x (SHIFT6m, Gemini — vndk-26). Сток nikel — 6.0, 7.1/8.1 неофициальные; пользователь принял путь 8.1 (Wi-Fi важнее звонков), явного «да» не было.

## TWRP zip (2026-11-29 01:25)
- Ветка ut-nikel: `twrp-zip/META-INF/com/google/android/update-binary` (бэкап boot → /sdcard/ut-nikel-boot-backup.img, проверка 4,4 ГБ в /data, ubuntu.img.gz → /data/ubuntu.img, boot.img → boot), workflow `pack-twrp-zip.yml` (input run_id; пуш в twrp-zip/** тоже запускает).
- Release: https://github.com/SustemFox/nikel-linux-build/releases/tag/ut-nikel-46183628379 (zip 1,19 ГБ). Отдан пользователю, тест завтра. В TWRP не проверен.
- Внимание: пуш в ut/** запускает build-ut (13 мин) — лишние запуски отменять.

## Проверка zip (2026-11-29 01:30)
- Структура релиза проверена удалённо: update-binary 2312 Б (sh -n ок), boot.img 14 243 840 Б, ubuntu.img.gz 1 171 167 305 Б. На телефоне/TWRP не запускался.
- Завтра: тест пользователем; отладку продолжает другой ИИ по этому файлу.
