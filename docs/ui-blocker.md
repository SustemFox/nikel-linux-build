# Блокер UI: Mali вешает ядро

Состояние на 2026-11-29. **Не решено.**

## Симптом

`eglInitialize()` зависает намертво. После попытки открыть `/dev/mali0`
перестаёт читаться даже `/proc/misc` — это блокировка ядра, а не таймаут.
Требуется перезагрузка (Power+VolUp, 10 с).

## Что работает

Дисплей полностью исправен:

```
/dev/fb0           = 1088x5760x32   ->  1080x1920 x3 буфера
backlight          0 -> 255 (после записи)
[0.724] nikel-lcm-gpio: [lcm nt35596 tianma] pins ready (0 missing)
[0.848] [lcm nt35596 tianma] tps65132 probe, addr 0x3e
[0.748] BOOTPROF: probe=mtkfb_probe drv=mtkfb
cmdline: lcm=1-nt35596_fhd_tianma_phantom
```

Проверка: заливка framebuffer красным (`0000ffff` = красный в BGRA) —
пользователь подтвердил, что экран загорелся.

## Причина

Драйвер Mali ищет клок с именем **`clk_mfg`**, которого нет в DT:

```
Ядро:  CONFIG_MTK_GPU_SUPPORT=y
       CONFIG_MTK_GPU_VERSION="mali midgard r20p0"
       код kbase слинкован полностью
       путь: drivers/misc/mediatek/gpu/gpu_mali/mali_midgard/mali-r20p0/drivers/

DTB:   mali@13040000, arm,malit860, arm,mali-midgard,
       mediatek,mt6797-gpufreq, buck_vgpu, mtcmos-mfg, mfg52m-vcg, mfgsys

НЕТ:   clk_mfg, clk_mfg_core0..3, clk_mfg_async, clk_mfg_main, clk_mfg52m_vcg
```

Драйвер печатает:

```
MALI: clk_prepare_enable failed when enabling clk_mfg
MALI: clk_prepare_enable failed when enabling clk_mfg_core0
MALI: clk_prepare_enable failed when enabling clk_mfg_core1
MALI: clk_prepare_enable failed when enabling clk_mfg_core2
MALI: clk_prepare_enable failed when enabling clk_mfg_core3
MALI: clk_prepare_enable failed when enabling clk_mfg_async
MALI: clk_prepare_enable failed when enabling clk_mfg_main
MALI: clk_prepare_enable failed when enabling clk_mfg52m_vcg
Continuing without Mali clock control
```

То есть драйвер **не инициализируется**, но `/dev/mali0` всё равно создан
(`/sys/class/misc/mali0` есть). Обращение к нему блокирует ядро.

## Критичное ограничение: Mir не умеет fbdev

```
/usr/lib/aarch64-linux-gnu/mir1/server-platform/
    graphics-android2.so.16     <- единственная графическая платформа
    input-evdev.so.7
```

Платформы `fbdev` **нет**. Значит:

- обойти Mali программным рендерингом **нельзя** — Mir не умеет рисовать
  в `/dev/fb0` напрямую;
- Mesa/swrast в системе есть (`swrast_dri.so`, `kms_swrast_dri.so`,
  `libEGL_mesa.so.0`), но Mir-платформы под неё нет;
- UI обязательно требует Android-графику: hwcomposer + gralloc + Mali.

## Что уже сделано в эту сторону

1. **Vendor собран** из раздела `system` (`/dev/mmcblk0p27`, Android 7.1.2):
   420 библиотек, 190 МБ, включая `hw/gralloc.mt6797.so`,
   `hw/hwcomposer.mt6797.so`, `egl/libGLES_mali.so` (24 МБ).
   Скрипт: `scripts/device/mkvendor.sh`.

2. **Патч `libpqservice.so`** — цепочка

   ```
   libGLES_mali -> libgpu_aux -> libdpframework -> libpqservice -> __xlog_buf_printf
   ```

   `libpqservice` требовал символ из `libxlog.so`, но не имел его в `DT_NEEDED`.
   Патч: замена строки SONAME на `libxlog.so` + `DT_SONAME` -> `DT_NEEDED`.
   Скрипт: `scripts/device/patch_libpqservice.py`.
   Результат md5 `0e7f572704b16856ceebe1dedc867626`.

3. **Подмена system EGL** на vendor-версию (Android 9 `libEGL.so` падал
   на `atrace_end_body`):

   ```bash
   mount --bind /vendor/lib64/libEGL.so    /system/lib64/libEGL.so
   mount --bind /vendor/lib64/libGLESv2.so /system/lib64/libGLESv2.so
   ```

   Не сохраняется после перезагрузки.

4. **Debug-вывод линкера** показал, что vendor загружается, но затем
   system перебивает:

   ```
   [ Linking "/android/vendor/lib64/libEGL.so" ]
   [ Linking "/android/system/lib64/libEGL.so" ]
   cannot locate symbol "atrace_end_body" ...
   ```

## Пути решения

### A. Починить DT — добавить клоки mfg (рекомендую)

Добавить в `nikel.dts` узлы клоков, которые ищет драйвер. Источник правды —
стоковый DTB (вытащить из `boot.img` MIUI) или код драйвера:
`drivers/misc/mediatek/gpu/gpu_mali/mali_midgard/mali-r20p0/`
(смотреть `platform/mt6797/`, `mtk_gpu_utility.c`).

Клоки в железе существуют (`mtcmos-mfg`, `mfg52m-vcg`, `mfgsys` в DT есть) —
они просто не описаны под теми именами, которые ждёт драйвер.

Критерий успеха: в раннем логе `MALI: clk_prepare_enable` без ошибок,
и `/proc/mali/utilization` открывается **без зависания**.

### B. Найти vendor от Android 9

Halium 9 рассчитан на vendor SDK 28. Текущий — SDK 25 (Android 7.1.2).
В открытых репозиториях A9 для nikel нет:

- `RM4-Nikel/android_vendor_xiaomi_nikel` — только `cm-13.0` (Android 6)
- `AdrianoMartins/*` — `cm-14.1` (Android 7.1)
- остальные — 6.0/7.1

Нужен LineageOS 16 для nikel (4PDA / Telegram-каналы).

### C. Проверить, что остальной стек готов

Если Mali заведётся, дальше пойдёт:
`lightdm` -> `ubuntu-touch-session` -> `lomiri` (композитор Mir) ->
`graphics-android2` -> `libhwc2.so.1` (compat-слой HWC1->HWC2) ->
`hwcomposer.mt6797.so` -> `libGLES_mali.so`.

Хорошая новость: `libhwc2.so.1` содержит compat-слой
(`hwc2_compat_device_new`, `hwc2_compat_display_*`), который оборачивает
HWC1. Наш блоб — HWC1 (`hwc_display_contents_1`, `HWCDispatcher`), так что
совместимость по API должна быть.

## Быстрая проверка после починки

```bash
# 1. драйвер поднялся?
grep -i mali /home/phablet/nikel-dmesg-early.log

# 2. /proc/mali отвечает (осторожно: если виснет - ядро заблокировано)
timeout 5 cat /proc/mali/utilization

# 3. EGL инициализируется?
export HYBRIS_EGLPLATFORM=hwcomposer
export HYBRIS_LD_LIBRARY_PATH=/vendor/lib64:/vendor/lib64/egl:/system/lib64
# ... вызвать eglGetDisplay/eglInitialize

# 4. UI
systemctl start lightdm
systemctl status lomiri-system-compositor
```

## ВАЖНО: осторожность при тестах

Обращение к `/dev/mali0` при неинициализированном драйвере **вешает ядро
целиком**. Все тесты EGL запускать только после проверки, что драйвер
поднялся. Если система зависла — перезагрузка Power+VolUp 10 с.
