# Сборка Linux для Redmi Note 4X (mt6797 / nikel)

## Устройство

| | |
|---|---|
| SoC | MediaTek MT6797M (Helio X20), 2×A72 + 8×A53 |
| GPU | Mali-T880 MP4 |
| PMIC | MT6351 |
| Зарядка | BQ24261 (i2c0, 0x6b) |
| Тач | Focaltech FT5346 (I2C) |
| Wi-Fi | CONSYS MT6631 (проприетарный стек) |
| Дисплей | 1080×1920, DSI video mode |
| ОЗУ/ПЗУ | 2 ГБ / 16 ГБ eMMC |
| Загрузчик | открыт (`ro.boot.flash.locked=0`) |

## Два пути

| | downstream 3.18 | mainline 6.x/7.x |
|---|---|---|
| Что работает | LTE, камера, Wi-Fi, тач, дисплей | базовое ядро + ввод; дисплей/тач/камера — нет |
| Исходники | `Ruben1863/android_kernel_xiaomi_nikel` | `torvalds/linux` + наработки Gemini PDA |
| Сложность | собрать и прошить | писать подсистемы с нуля |
| Тулчейн | `aarch64-linux-android-4.9` (нужен x86_64) | `aarch64-linux-gnu` (gcc/clang) |

Рекомендация: **база — downstream 3.18** (рабочий Linux: связь, камера, Wi-Fi),
mainline — параллельно, наработки по дисплею берём у Gemini (та же SoC mt6797).

## Почему GitHub Actions

Ядро 3.18 требует x86_64-хост с gcc 4.9 — на ARM-телефоне не собирается.
Раннер `ubuntu-latest` бесплатный и x86_64, тулчейн 4.9 качается в самом workflow.

Исходники ядра в репозиторий не кладём (tarball ~200 МБ > лимита GitHub) — workflow
клонирует публичное дерево сам, а в репозитории сборки лежат только workflow, конфиг и патчи.

## Сборка 3.18 (workflow `build-3.18`)

```bash
make nikel_defconfig
make CROSS_COMPILE=aarch64-linux-android- Image.gz dtbs
```

Ключевые параметры конфига (`arch/arm64/configs/nikel_defconfig`):

```
CONFIG_ARCH_MT6797=y
CONFIG_MTK_PLATFORM="mt6797"
CONFIG_ARCH_MTK_PROJECT="nikel"
CONFIG_MTK_LCM=y
CONFIG_CUSTOM_KERNEL_LCM="nt35532_fhd_boe_vdo_lcm"
CONFIG_LCM_WIDTH="1080"
CONFIG_LCM_HEIGHT="1920"
```

Артефакты: `Image.gz`, `dtb`, `.config`.

## Проблема панели (главный открытый вопрос)

Фактическая панель в DT — `mediatek,lcm_ops-rm67191_fhd_dsi_vdo` (1080×1920, DSI video mode),
но:
- bootargs стокового ядра: `lcm=1-nt35596_fhd_tianma_phantom`;
- DT-include в рубен-дереве: `r63419_wqhd_truly_phantom_2k_cmd_ok` (1440×2560 — противоречит fb 1088×5760);
- собираемый LCM-драйвер в рубен-дереве: `nt35532_fhd_boe_vdo_lcm` (BOE nt35532, 4 lanes, PLL 448).

`nt35532_fhd_boe_vdo_lcm` параметры:
```
width 1080, height 1920, dsi.mode SYNC_PULSE_VDO_MODE, LANE_NUM 4, PS 24bpp
v: sync 2, back 17, front 22;  h: sync 4, back 30, front 90;  PLL_CLOCK 448
```

Варианты:
1. Снять реальные параметры панели с телефона через DSI DCS (надёжно).
2. Переписать LCM-драйвер под rm67191 (init-последовательность, ID, тайминги).

В upstream есть готовые драйверы панелей:
- `drivers/gpu/drm/panel/panel-raydium-rm67191.c` — rm67191, 1080×1920, поддерживает VIDEO mode;
- `drivers/gpu/drm/panel/panel-novatek-nt35532.c` — nt35532.

## Прошивка

Загрузчик открыт. Ядро лежит в `boot.img` (offset 0x800, gzip) + DTB.
Magisk 31.1, `magisk_patched-31100_DalM3.img` — рабочий образ boot с патченным ядром.
Схема замены: собрать `Image.gz` → вложить в boot.img вместо стокового ядра (сохранив dtb) →
прошить через TWRP/fastboot. Для mainline нужен отдельный dtb, kernel+dtb в `Image.gz-dtb`.

## Блоки mainline (нет в upstream)

- display-конвейер mt6797 (в upstream только mt6795, добавлен в 6.7);
- MMC mt6797 (обход: совместимость `mediatek,mt2701-mmc`, 12-битный CKDIV);
- драйвер тача FT5346 (в upstream только `edt-ft5x06` — другой чип);
- BQ24261 (зарядка) — нет;
- regulator MT6351 — нет (обход `regulator-fixed`);
- EINT в `pinctrl-mt6797.c` — нет (прерывания через опрос);
- `clk-mt6797-apmixed.c` — нет (есть `clk-mt6797-mm.c`);
- Wi-Fi CONSYS MT6631 — в mainline нет вообще (у Gemini признано NO-GO, альтернатива — USB-донгл).

## Референсы mainline по mt6797

- `bsg100/gemini-linux` — Gemini PDA, Debian 13 на Linux 6.6;
- `cjdell/gemini-nixos` — NixOS + GNOME + panfrost;
- `ixoo/gemini-pda-mainline` — Linux 7.1.3, апстрим-first.

## Halium 9 (путь burnutec, ветка `halium-burnutec`, workflow `build-halium-nikel`)

- **База ядра:** UBports `kernel-shift-mt6797`, ветка `halium-9.0` (Linux 3.18.60, коммит `3c9dfd39`, 2025-10-18) —
  то же ядро SHIFT, на котором работает LOS 15.1 burnutec, но с правками UBports под Halium (SYSVIPC, USER_NS, VT, DEVTMPFS_MOUNT, AppArmor в дереве).
- **Оверлей nikel:** burnutec `android_kernel_xiaomi_nikel` (коммит `731346f5`, V17): `kernel/` + патчи 0001–0014.
  Все 14 патчей проверены `git apply --check` на `halium-9.0` — накладываются без конфликтов.
- **Наши правки:** `patches/halium/0001-*` (фолбэки mt_usb без батарейного фреймворка — то же, что burnutec делает python-вставкой),
  отключение USB_XHCI_MTK / USB_MTK_DUALMODE / MTK_TINYSYS_SCP_SUPPORT (как у burnutec), `config/halium-nikel.fragment`
  (по `check-kernel-config` Halium halium-9.0 и `SHIFT6m_defconfig` UBports) через `merge_config.sh`.
- **Тулчейн:** как у burnutec — Linaro GCC 6.3.1, запасной AOSP GCC 4.9 (x86_64-раннер).
- **Результат:** артефакт `Image.gz-dtb` (DTB `nikel` в конце gzip, как ждёт LK), `build.log`, `config`, отчёт `check-kernel-config.txt`;
  `boot-halium-nikel.img` — только если в ручном запуске задан `ramdisk_url` (initrd Halium). Параметры стока: base 0x40078000,
  kernel 0x8000, ramdisk 0x04f88000, tags 0x03f88000, page 2048, cmdline `bootopt=64S3,32N2,64N2`.
- **Панель:** по умолчанию Tianma (`nt35596_fhd_tianma_phantom`, как у burnutec); для BOE задайте `lcm` (драйвер BOE в дереве SHIFT не проверен).
- Не включаются из списка Halium: `FW_LOADER_USER_HELPER` (MTK Kconfig форсирует), `NF_CONNTRACK_ZONES`, `APPARMOR_UNCONFINED_INIT` (нет в 3.18), `CGROUP_MEM_RES_CTLR*`.
- Локально: `bash scripts/build-halium-kernel.sh` (x86_64, Ubuntu 22.04+). Загрузка на телефоне **не проверена**; первым шагом прошивать в `recovery`.
