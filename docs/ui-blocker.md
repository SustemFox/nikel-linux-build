# Блокер UI: Mali / EGL

> **Актуальный статус (2026-12-06):** Блокер снят: связка переведена на vendor SHIFT6m 8.1 + VNDK 8.1, Mali работает. Текст ниже сохранён как история расследования.

Состояние на 2026-11-29. **Не решено**, но первичная версия о причине
опровергнута ранним логом — см. ниже.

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

---

## ОПРОВЕРГНУТО: питание и клоки GPU в порядке

Ранняя версия этого документа утверждала, что драйвер не может получить клок
`clk_mfg` и потому не инициализируется. **Это неверно.** Ранний dmesg
(`nikel-dmesg-early.log`, снят с устройства) показывает обратное.

### 1. Все семь клоков mfg получены

```
[    1.027150] mali 13040000.mali: xxxx mfg_async:ffffffc04e6a6000
[    1.027183] mali 13040000.mali: xxxx mfg:ffffffc04e6a60c0
[    1.027207] mali 13040000.mali: xxxx mfg_core0:ffffffc04e6a63c0
[    1.027231] mali 13040000.mali: xxxx mfg_core1:ffffffc04e6a6300
[    1.027255] mali 13040000.mali: xxxx mfg_core2:ffffffc04e6a6240
[    1.027280] mali 13040000.mali: xxxx mfg_core3:ffffffc04e6a6180
[    1.027336] mali 13040000.mali: xxxx mfg_main:ffffffc04e6a8cc0
```

Каждая строка — ненулевой указатель `struct clk *`, то есть `clk_get()`
отработал для всех семи. Строк `clk_prepare_enable failed` в логе **нет
вообще**. Клоки в DT есть и находятся по именам.

### 2. Драйвер Mali успешно инициализируется

```
[    1.028470] mali 13040000.mali: GPU identified as 0x0880 r1p0 status 8
[    1.028770] mali 13040000.mali: Protected mode not available
[    1.030198] mali 13040000.mali: Probed as mali0
```

`Probed as mali0` — это конец `kbase_platform_early_init()` + регистрация
misc-устройства. Драйвер поднялся. Более ранние строки

```
[    0.750669] mali 13040000.mali: Early platform initialization failed
[    0.750709] platform 13040000.mali: Driver mali requests probe deferral
```

— это обычный `-EPROBE_DEFER` на первом проходе (gpufreq/regulator ещё не
готовы), он разрешается к 1.03 с. Так и должно быть.

### 3. `Continuing without Mali clock/regulator control` — это не ошибка

```
[    1.025875] mali 13040000.mali: Continuing without Mali regulator control
[    1.025916] mali 13040000.mali: Continuing without Mali clock control
```

Эти две строки — **compile-time** сообщения: в `kbase` не включены
`CONFIG_REGULATOR` / `CONFIG_COMMON_CLK`, поэтому драйвер Mali сознательно
**не** управляет питанием и клоками сам. Это нормальная схема MediaTek:
питанием и частотой GPU владеет отдельный драйвер `gpufreq`.

### 4. Питание GPU реально есть и им управляет gpufreq

nikel использует **внешний бак FAN53555/FAN53526** — тот же, что и на SHIFT:

```
[    0.275223] [dt_get_extbuck_info] fan53526_exist = 1
[    0.712893] [FAN53555] Success to register fan53555 i2c driver.
[    0.898048] [FAN53555] [fan53555_hw_component_detect] exist=1, Reg[0x03][7:5]=0x4
[    0.898573] [FAN53555] [fan53555_driver_probe] g_fan53555_hw_exist=1, g_fan53555_driver_ready=1
[    0.896127] rt5735_i2c_probe chip not match          <- RT5735 на nikel НЕТ
```

Дальше `gpufreq` забирает бак под себя и включает VGPU:

```
[    0.898591] [Power/gpufreq] @mt_gpufreq_ext_ic_init
[    0.898616] [Power/gpufreq] @mt_gpufreq_ext_ic_init 2
[    0.898876] [Power/gpufreq]  check VGPU_EN
[    0.898954] [Power/gpufreq] VGPU_EN = 1
[    0.899032] [Power/gpufreq] VGPU_SLEW = 1
[    0.899904] [Power/gpufreq] GPU current frequency = 365000KHz
[    0.900064] [Power/gpufreq] GPU current volt = 910mV
[    1.012440] [Power/gpufreq] mt_gpufreq enabled by ptpod
```

То есть версия «не включается питание GPU» **не подтверждается**: бак найден,
драйвер зарегистрирован, `VGPU_EN = 1`, DVFS встал на 365 МГц / 910 мВ.

### 5. DVFS-таблица валидна

```
[    0.663205] @mt_setup_gpufreqs_table: g_cur_gpu_freq = 520000, g_cur_gpu_volt = 100000
[    0.663228] mt_gpufreqs_power[0].gpufreq_khz = 700000 / volt = 112890
...
[    0.663548] mt_gpufreqs_power[6].gpufreq_khz = 238000 / volt = 85950
```

7 OPP, 238–700 МГц. `GPU frequency bounding from efuse = 2`.

### Итог

Клоки получены, питание подано, драйвер Mali зарегистрирован как `mali0`.
**Блокер не в питании GPU и не в клоках.** Правки DT (путь A в прошлой версии
этого файла) делать не нужно — они бы ничего не изменили.

---

## Что тогда осталось

Зависание происходит **после** успешного probe, то есть в момент первого
реального обращения userspace к драйверу. Ранний лог обрывается на 6.5 с
(до запуска `lomiri`), поэтому точного места зависания в нём нет.

Наиболее вероятные причины, в порядке убывания:

1. **Несовпадение ABI блоба и ядра.** Блоб `libGLES_mali.so` — из Android
   7.1.2 (SDK 25), ядро собрано под Halium 9. ioctl-структуры kbase между
   r20p0 сборками отличаются; неверный размер аргумента в ioctl вешает
   очередь ядра намертво, что совпадает с симптомом (умирает даже `/proc/misc`).

2. **`status 8` в строке probe.** Поле `status` — это `GPU_STATUS` регистр.
   Значение 8 стоит проверить: если оно означает «GPU не отвечает на
   power-on», то питание подано, но контроллер не поднялся (нет
   `mtcmos-mfg`/`mfgsys` power domain, которые kbase не включает сам,
   потому что `CONFIG_COMMON_CLK` выключен — их должен включать gpufreq).

3. **`libhwc2.so.1` compat-слой HWC1→HWC2.** Наш блоб — HWC1
   (`hwc_display_contents_1`, `HWCDispatcher`). Если compat-слой зовёт
   HWC1-функции с неверными аргументами, зависание прилетит из hwcomposer,
   а не из Mali.

## Как это проверить (следующий шаг)

Нужен **полный** dmesg после попытки `eglInitialize()`, а не только ранний.
Порядок безопасный — сначала убедиться, что драйвер жив, и только потом
трогать `/dev/mali0`:

```bash
# 1. поднялся ли драйвер (это безопасно)
grep -E 'mali|Probed as mali0' /home/phablet/nikel-dmesg-early.log

# 2. состояние питание/клоки до теста (безопасно)
cat /sys/kernel/debug/clk/clk_summary | grep -i mfg
cat /sys/devices/platform/13040000.mali/power/runtime_status

# 3. включить максимальный лог ядра и снять полный dmesg вокруг теста
dmesg -n 8
dmesg > /tmp/before.txt
# ... один вызов eglInitialize ...
dmesg > /tmp/after.txt

# 4. если зависло - перезагрузка Power+VolUp 10 с, лог уже не снять,
#    поэтому после шага 3 сразу:   dmesg -w > /dev/kmsg  -- или
#    лучше rsyslog в файл на /data, чтобы пережить ребут
```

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

### A. Снять полный dmesg вокруг зависания (делать первым)

Пока нет полного лога, любая правка — гадание. Нужно понять, виснет ли ядро
в `kbase_ioctl` (тогда виноват ABI блоба) или в `hwcomposer`. Это разводит
пути B и C.

### B. Если виснет в kbase ioctl — взять Mali-блоб от Android 9

Ядро под Halium 9, а блоб SDK 25. Нужен `libGLES_mali.so` из Android 9
прошивки nikel (LineageOS 16, 4PDA / Telegram-каналы). В открытых
репозиториях A9 для nikel нет:

- `RM4-Nikel/android_vendor_xiaomi_nikel` — только `cm-13.0` (Android 6)
- `AdrianoMartins/*` — `cm-14.1` (Android 7.1)

### C. Если виснет в hwcomposer — проверить compat-слой

`libhwc2.so.1` содержит compat-слой (`hwc2_compat_device_new`,
`hwc2_compat_display_*`), оборачивающий HWC1. Наш блоб — HWC1
(`hwc_display_contents_1`, `HWCDispatcher`). Проверить, что аргументы
передаются корректно, и что `gralloc.mt6797.so` совместим с новым
`libgrallocmapper`.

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

Обращение к `/dev/mali0` **вешает ядро целиком**, если что-то в цепочке
не так. Все тесты EGL запускать только после проверки, что драйвер
поднялся, и только с уже запущенным сбором dmesg в файл на `/data`
(`/var/log` — это tmpfs, после ребута он пуст).
Если система зависла — перезагрузка Power+VolUp 10 с.
