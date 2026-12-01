# Камера: как HAL ищет tuning и почему не находит

**2026-12-01.** Продолжение `camera-diagnosis.md` и `camera-nvram-layout.md`.

Здесь — механика поиска символов. Она объясняет, что именно надо чинить.

---

## Как HAL ищет статические метаданные

В `libcam.halsensor.so` (8.1, shift-vendor) есть **два** формата имени:

```
%s_DEVICE_%s_%s
%s_PROJECT_%s_%s
```

и список типов:

```
COMMON  LENS  SENSOR  TUNING_3A  FLASHLIGHT  SCALER  FEATURE  CAMERA  REQUEST
```

Подстановка даёт, например:

```
constructCustStaticMetadata_DEVICE_TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW
constructCustStaticMetadata_PROJECT_TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW
```

и ошибка в логе — это второй вариант:

```
W/HalSensorList: [impConstructStaticMetadata_by_SymbolName]
  constructCustStaticMetadata_PROJECT_TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW not found
```

Значит `PROJECT` здесь — **не** «nikel-специфичное», а просто другое
именование проекта в дереве MTK. Искать публичный образ nikel-8.1 с
префиксом `PROJECT_` — тупик: такого нет ни в одном публичном бинарнике
(проверено поиском по GitHub — 0 совпадений).

Ключевая строка в той же библиотеке:

```
[%s] Fail to load %s in all PLATFORM/PROJECT combinations (%s)
```

то есть HAL перебирает комбинации PLATFORM/PROJECT и **предупреждение о
`PROJECT_` не означает, что поиск провалился** — `DEVICE_`-вариант в
`libcam.halsensor.so` есть (138 символов с префиксом `DEVICE_`, включая
`..._TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW`).

HAL работает через `dlopen`/`dlsym`:

```
[%s] dlopen library=%s %s
libcameracustom.so
```

То есть проекта-specific библиотека (`libcameracustom.so`) — источник
`PROJECT_`-символов; если их нет, работает запасной `DEVICE_`-вариант.

**Вывод: префикс не является причиной.** Настоящая причина — данные.

---

## Где находятся данные 3A

`libcam.hal3a.v3.nvram.so` (8.1) читает:

```
NvramDrvBase::getBuf<NVRAM_CAMERA_3A_STRUCT>
NvramDrvBase::getBuf<NVRAM_CAMERA_SHADING_STRUCT>
NvramDrvBase::getBuf<NVRAM_CAMERA_ISP_PARAM_STRUCT>
NvramDrvBase::getBuf<NVRAM_LENS_PARA_STRUCT>
NvramDrvBase::getBuf<AE_PLINETABLE_T>
NvramDrvBase::getBuf<CAMERA_TSF_TBL_STRUCT>
NvramDrvBase::getBuf<NVRAM_CAMERA_STROBE_STRUCT>
```

и пути, откуда:

```
/vendor/nvcfg/camera
/vendor/nvcfg/camera/debug/nv_3a
/vendor/nvcfg/camera/debug/nv_af_calibration
/vendor/nvcfg/camera/debug/nv_feature
/vendor/nvcfg/camera/debug/nv_flash_calibration
/vendor/nvcfg/camera/debug/nv_geometry
/vendor/nvcfg/camera/debug/nv_isp
/vendor/nvcfg/camera/debug/nv_lens
/vendor/nvcfg/camera/debug/nv_pline
/vendor/nvcfg/camera/debug/nv_shading
/vendor/nvcfg/camera/debug/nv_strobe
/vendor/nvcfg/camera/debug/nv_tsf
/vendor/nvcfg/camera/debug/nv_version
/vendor/nvcfg/camera/nv_3a
/vendor/nvcfg/camera/nv_af_calibration
...
```

А также из NVRAM-раздела:

```
/vendor/nvdata/APCFG/APRDEB/...
```

На устройстве в `/vendor/nvcfg/camera/` лежат **только**:

```
nv_lens_main      22528 байт
nv_version_main      80 байт
```

Ни `nv_3a`, ни `nv_shading`, ни `nv_isp`, ни каталога `debug/`. В сыром
разделе `nvcfg` (`/dev/mmcblk0p4`, 8 388 608) строк `nv_3a`, `nv_shading`,
`debug` — **ноль вхождений**.

Именно поэтому HAL читает дефолты:

```
readRamVersion: isp=0,3a=0,sh=0,lens=33,pl=0,stb=0,tsf=0,geo=0,feature=0
```

`lens=33` — единственное, что есть (линза в `nv_lens_main` / `nv_version_main`).

---

## Два разных механизма калибровки: 7.1.2 и 8.1

| | nikel 7.1.2 (system-раздел телефона) | 8.1 (shift-vendor, текущий) |
|---|---|---|
| Где 3A | **EEPROM** через CamCal (`/dev/CAM_CAL_DRV`) | **NVRAM** (`nv_3a`, `nv_shading`, ...) |
| Символы в `libcameracustom.so` (7.1.2, nikel) | `S5K3L8_DoCamCal3AGain`, `_DoCamCalAWBGain`, `_DoCamCal2AGain`, `_DoCamCalSingleLsci`, `_DoCamCalN3dLsci`, `_DoCamCalPDAF`, `_CAM_CALGetCalData` | нет (в shift-vendor) |
| `constructCustStaticMetadata` в libcameracustom | 0 | 0 |
| Размер `libcameracustom.so` | 20 917 768 | 6 567 856 |

**Ключевой вывод: nikel 7.1.2-камера берёт 3A из EEPROM, а 8.1-камера — из
NVRAM. Это разные физические источники, и на nikel заводская калибровка
лежит в EEPROM модуля камеры, а не в разделах.**

Отсюда становится понятно, почему не помогло включение `CONFIG_MTK_CAM_CAL`
(коммит `09ea0a3`, откачен в `c4da91f`): тогда 8.1-HAL пошёл читать EEPROM
по 7.1-протоколу CamCal, но 8.1-HAL вообще не умеет работать с EEPROM —
ему нужен NVRAM. Отсюда `ERR_NO_SHADING` и нулевой pregain.

И наоборот: 8.1-HAL никогда не прочитает EEPROM, потому что в его схеме
этого нет.

---

## Что нужно для полного качества

### Вариант 1: 7.1.2-камерный стек целиком

Взять из system-раздела nikel (он на устройстве, `/userdata/nikel-vendor`):
`libcameracustom.so` (20 МБ, с `S5K3L8_DoCamCal*`), `libcam.halsensor.so`,
`libcam.hal3a.v3.so`, `libcamalgo.so` — и включить `CONFIG_MTK_CAM_CAL=y`
+ `CONFIG_CUSTOM_KERNEL_CAM_CAL_DRV="BRCB032GWZ_3 GT24c32a cat24c16"`,
чтобы появился `/dev/CAM_CAL_DRV`.

Проблема: камерный HAL тогда должен быть тоже 7.1, а в контейнере Halium 9
(Android 9) со старым HIDL-контрактом. `camera_service` из 7.1 не подойдёт.

**Плюс:** механизм CamCal/EEPROM совпадает с тем, что реально есть на nikel.

### Вариант 2: 8.1-стек + данные NVRAM

Нужен `nvcfg`/`nvdata` от nikel-8.1 (LineageOS 15.1) — таких образов в
публичных источниках нет (проверено: releases пусты, LOS-репозиториев nikel
не существует, `vendor.img` для 8.1-nikel отсутствует).

### Вариант 3 (рабочий сейчас): обход LSC

`nikel-camera-fixups.service` — превью работает, качество плохое.

---

## Что проверено и отброшено

- Префикс `PROJECT_` — не причина (см. выше), публичных образов с ним нет.
- `shift6m-system-cam.tar.zst` (system-часть OTA SHIFT6m) — только
  `libnvram_*_mtk.so` и `libcamera2ndk.so`, ноль `PROJECT_TUNING`.
- Данные `CAMERA_3A` в raw-разделе `nvram` — пустые (33 ненулевых байта из
  200 после имени).
- `protect1`/`protect2` — `CAMERA_*` нет.
- `nvcfg/sensor/` — пуст.
- `AllFile` начинается с `/dev/stpgs` → формат 7.1.2; 8.1-`nvram_daemon`
  падает с `Total nvram Lid number is error`.
- Разные корни NVRAM: `/data/nvram/APCFG` (7.1.2) против
  `/vendor/nvdata/APCFG` (8.1).

---

## Что проверить дальше (для следующего AI)

1. **Прочитать 7.1.2-путь калибровки.** В `libcam.hal3a.v3.nvram.so` из
   system-раздела nikel найти, откуда берётся `CAMERA_3A` в 7.1.2: если из
   EEPROM через `CamCal`, значит калибровка физически есть в модуле камеры
   и вопрос решаем. Если из NVRAM — калибровки нет нигде, и вариант 1 не
   поможет.

   ```bash
   strings /tmp/sysmnt/lib64/libcam.hal3a.v3.nvram.so | grep -E 'nv_3a|nvcfg|CAM_CAL'
   ```

2. **Проверить, есть ли EEPROM на шине.** При `CONFIG_MTK_CAM_CAL=y` и
   `BRCB032GWZ_3` в списке — смотреть dmesg драйвера `cam_cal_drv.c`, он
   печатает причину отказа I2C-чтения (а HAL сообщает только обобщённое
   «can't open»). Это дешевле, чем гадать.

3. **Проверить, читает ли 8.1-HAL `nvcfg/camera/nv_*` (без `_main`)**
   параллельно с `nvdata`. Если да — достаточно положить файлы из
   `nv_lens_main` в нужные имена и заменить пустые дефолты настоящими
   данными линзы; для 3A данных всё равно нет.

4. Посмотреть `burnutec/.../camera/patch_libcameracustom.py` — субагент
   нашёл упоминание патча `LscMgrDefault mode-count` (off `0xdf9e8`,
   `9df8e9b1` → `4ff0050b`). Это может быть отдельный фикс для MT6797,
   который стоит перенести.

---

## ФИНАЛЬНЫЙ ВЫВОД (2026-12-01 13:40)

Проверено до конца, на живом устройстве.

### Раздел `nvcfg` физически содержит только два файла

`/dev/mmcblk0p4` — ext4, метка `nvcfg`, 8 388 608 байт. Сканирование сырого
раздела на все возможные написания:

```
nv_3a              0 вхождений
nv_3a_main         0
nv_shading         0
nv_shading_main    0
nv_isp             0
nv_isp_main        0
nv_version_main    1  @4390964
nv_lens_main       1  @4390944
все имена nv_*:    ['nv_lens_main', 'nv_version_main']
```

В примонтированном `/vendor/nvcfg/camera/` — то же самое:

```
nv_lens_main      22528 байт   (ненулевых 3525)
nv_version_main      80 байт
```

Каталогов `debug/`, `sensor/`, `ppl/` по факту тоже нет (sensor/ и ppl/
пустые).

### Важно: 7.1.2 читает из того же места

Проверено, что 7.1.2-камера nikel ищет **те же** пути:

```
/nvcfg/camera/nv_3a, nv_shading, nv_isp, nv_lens, nv_pline, nv_geometry,
nv_af_calibration, nv_feature, nv_flash_calibration, nv_strobe, nv_tsf,
nv_version
```

Значит различие не в том, «откуда 7.1.2 берёт калибровку», а в том, что
7.1.2-hal3a идёт через `libcameracustom.so` с функциями
`S5K3L8_DoCamCal*` (53 штуки), которые умеют и NVRAM-путь, и путь через
CamCal/EEPROM:

```
[CAM_CAL_EEPROM]0x8300 NVRAM has EEPROM data!
CAM_CUS_MSDKErr: %5d: SKIP CAMCAL DATA!!!
```

а 8.1-HAL реализует только NVRAM-путь.

### Итог: заводской калибровки 3A на этом телефоне нет

Она не в `nvcfg` (пусто), не в `nvdata` (записи `CAMERA_*` без данных), не в
`nvram` (то же), не в `protect1`/`protect2` (нет `CAMERA_*`), не в `nvcfg/sensor`
(пусто). Ни в одном разделе.

Значит:
- вариант «vendor 8.1 от nikel» нужен **и** с разделами NVRAM от него —
  публичных таких образов не существует (проверено: releases burnutec пусты,
  LOS-репозиториев nikel нет, `vendor.img` для 8.1-nikel отсутствует);
- вариант «7.1.2-камерный стек» упирается в несовместимость HIDL-контракта
  с Halium 9;
- **рабочий вариант — обход LSC**, превью живое, качество плохое.

### Что осталось нерешённым (честно)

Не проверено, отвечает ли EEPROM на шине: `/dev/i2c-*` в контейнере нет
(интерфейсы i2c не пробрасываются в LXC), `i2ctransfer` недоступен. Чтобы
это выяснить, нужен i2c-инструмент на хосте или проброс `/dev/i2c-*` в
контейнер.

Если EEPROM на модуле камеры есть, то 7.1.2-путь может дать настоящую
калибровку — но это отдельная ветка работы с 7.1.2 HAL.
