# Камера: почему нет калибровки и что на самом деле нужно

**2026-12-01.** Дополнение к `camera-diagnosis.md` — установлено точное
несоответствие форматов.

---

## Главный вывод

Нужен **/vendor от Android 8.1 для самого nikel** (LineageOS 15.1), а не от
SHIFT6m. Причина — разные поколения схемы калибровки камеры:

| | nikel 7.1.2 (system-раздел телефона) | SHIFT6m 8.1 (текущий vendor) |
|---|---|---|
| Где 3A-калибровка | **EEPROM** (CamCal) | **NVRAM** (tuning-таблицы) |
| Символы в `libcameracustom.so` | `S5K3L8_DoCamCal3AGain`, `S5K3L8_DoCamCalAWBGain`, `S5K3L8_DoCamCal2AGain`, `S5K3L8_DoCamCalSingleLsci`, `S5K3L8_DoCamCalN3dLsci`, `S5K3L8_DoCamCalPDAF` | только `PD_S5K3L8MIPIRAW*` (PowerDown, другое назначение) |
| Как HAL берёт калибровку | `CamCal` → `/dev/CAM_CAL_DRV` | `constructCustStaticMetadata_*_TUNING_3A_*` из NVRAM |
| Размер `libcameracustom.so` | 20 917 768 | 6 567 856 |

То есть **7.1.2-nikel и 8.1-SHIFT6m используют разные механизмы калибровки
вообще**. Подмена одной библиотеки из другой версии не заработает: в 7.1.2
нет `constructCustStaticMetadata` вовсе (0 вхождений), а в 8.1 нет
`DoCamCal*` для S5K3L8.

---

## Что проверено и отброшено

### 1. Проектного tuning в system-части OTA SHIFT6m нет

`shift-vendor/extract.sh` теперь ещё и вытаскивает камерные библиотеки из
system-образа той же OTA (`shift6m-system-cam.tar.zst`, релиз
`shift6m-vendor-46601913896`). Результат:

```
/tmp/syscam/lib64/libnvram_sec_mtk.so       10 784
/tmp/syscam/lib64/libcustom_nvram_mtk.so    72 008
/tmp/syscam/lib64/libnvram_mtk.so          126 976
/tmp/syscam/lib64/libcamera2ndk.so         125 520
/tmp/syscam/lib64/libnvram_platform_mtk.so   6 664
```

Ни одного `libcameracustom.so`, ни одного `PROJECT_TUNING`. Проверено на
устройстве: `PROJECT_TUNING` — 0 во всех файлах.

Значит `PROJECT_TUNING`-библиотека не поставляется «в системе», а
собирается **под конкретный проект** (в дереве MTK это
`vendor/mediatek/proprietary/custom/<platform>/hal/imgsensor/<sensor>/`).
У SHIFT6m она называется `DEVICE_TUNING`, потому что собиралась под SHIFT6m.

### 2. NVRAM-разделы записаны 7.1.2-камерой

```
/android/vendor/nvdata/AllFile  ->  начинается с "/dev/stpgs"
```

Это заголовок 7.1.2-формата. 8.1-HAL ожидает свой (в его `libnvram.so`
есть строки `invalid nvram layout version %d`, `FILEVER size change`).

`nvram_daemon` 8.1 падает на этом:

```
NVRAM: Total nvram Lid number is error !!!
```

Он сверяет число LID в разделе с тем, что ожидает 8.1-vendor, и не
сходится — потому что раздел писала 7.1.2-камера nikel.

### 3. Данные CAMERA_3A физически пустые

В raw-разделе `nvram` (`/dev/mmcblk0p18`) записи `CAMERA_*` есть как имена
(34 штуки, шаг 74 байта от смещения 936), но **данных за ними нет**: из 200
байт после имени `CAMERA_3A` ненулевых только 33 (заголовок записи).

В `AllFile`/`nvdata` — та же картина: таблица имён без содержимого.

То есть даже если бы 8.1-HAL читал этот NVRAM, калибровки бы не было:
её в разделах **нет**.

### 4. В защищённых разделах калибровки тоже нет

```
protect1 (8 388 608):  строк CAMERA_*: 0
protect2 (14 123 008): строк CAMERA_*: 0
```

### 5. Пути NVRAM у 7.1.2 и 8.1 разные

7.1.2 (`libnvram.so` из system nikel):

```
/data/nvram, /data/nvram/AllFile, /data/nvram/AllMap, /data/nvram/md/NVRAM
chmod 0664 /data/nvram/APCFG/APRDCL/FILE_VER
```

8.1 (`libnvram.so` из shift-vendor):

```
/vendor/nvdata, /vendor/nvdata/AllFile, /vendor/nvdata/AllMap
/vendor/nvdata/APCFG/APRDCL/FILE_VER
/vendor/nvdata/APCFG/APRDEB/BT_Addr
```

### 6. `nvcfg/sensor/` пуст

Каталог существует, но пуст — там могла быть OTP-калибровка сенсоров.

---

## Итог: чего на самом деле не хватает

Нужна **заводская калибровка**, и её на устройстве нет в наличии. Два
варианта:

### Вариант A: vendor 8.1 от nikel (LineageOS 15.1)

Тогда `libcameracustom.so` будет содержать и `constructCustStaticMetadata_PROJECT_TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW`,
и `constructCustStaticMetadata_PROJECT_TUNING_3A_COMMON`, плюс
соответствующие NVRAM-данные (в разделе `nvram`/`nvdata` от nikel-8.1).

Проблема: разделы на телефоне записаны 7.1.2-камерой. Значит нужен и
NVRAM от 8.1-прошивки nikel — то есть, возможно, надо шить 8.1-los или
искать в OTA nikel-8.1 образ `nvdata.img`/`nvram.img` и перезаписать
разделы.

### Вариант B: оставить 8.1-SHIFT6m, но добыть калибровку 7.1.2-формата

Формат другой (CAM_CAL EEPROM vs NVRAM tuning), конвертация не тривиальна.

### Вариант C (текущий рабочий): обход LSC

`nikel-camera-fixups.service` отключает коррекцию затенения, 3A-движок
не падает, превью показывает картинку — тёмную и шумную. Это не решение,
но камера работает.

---

## Где искать 8.1-vendor nikel

- `burnutec/Redmi-Note-4-nikel-on-Lineage-Os-15.1` (LineageOS 15.1 = 8.1) —
  GitHub releases, возможны ассеты `vendor.img` / `vendor.new.dat.br`
- 4PDA / Telegram-каналы: образы `vendor.img` и `nvdata.img`/`nvram.img`
  прямо из прошивок MIUI 11 / LOS 15.1 под nikel

Из найденного нужно: `lib64/libcameracustom.so`,
`lib64/libcam.halsensor.so`, `lib64/libcam.hal3a.v3.so`,
`lib64/libcamalgo.so` и разделы `nvdata`/`nvram` с калибровкой.

---

## Полезные команды

```bash
# формат NVRAM (7.1.2 = /dev/stpgs в заголовке AllFile)
od -An -c -N16 /android/vendor/nvdata/AllFile

# есть ли PROJECT_TUNING в библиотеке
strings /path/libcameracustom.so | grep -c PROJECT_TUNING
strings /path/libcameracustom.so | grep -oE 'constructCustStaticMetadata_PROJECT_TUNING_3A[A-Z0-9_]*'

# что HAL видит в NVRAM
lxc-attach -n android -- /system/bin/logcat -d | grep readRamVersion

# ошибка nvram_daemon
cat /userdata/nvd-run.log
```
