# Камера: автофокус и шина I2C (2026-11-30 15:00)

Продолжение `camera-diagnosis.md`, `camera-nvram-layout.md`,
`camera-symbol-lookup.md`.

---

## 1. Шина I2C: что реально на телефоне

`/dev/i2c-*` в системе нет (нет `i2c-tools`, узлы не создаются), но шины
прекрасно видны в sysfs — **i2c-0 … i2c-9**, все с именем `mt-i2c`.

Полная карта устройств:

```
i2c-0:  0x34 speaker_amp      0x3e i2c_lcd_bias    0x63 strobe_main
        0x6b sw_charger        0x70 buck_boost
i2c-1:  0x0d msensor1         0x2e msensor(yas537) 0x3d usb_type_c
        0x53 alsps(ltr579)     0x5f humidity        0x62 chargepump
        0x68 gsensor(bmi160)   0x69 gyro(bmi160)    0x77 barometer
i2c-2:  0x36 camera_main(kd_camera_hw)  0x72 camera_main_af(MAINAF)
i2c-3:  0x0c camera_sub_af(SUBAF)       0x2d camera_sub(kd_camera_hw_bus2)
        0x30 camera_main_two
i2c-4:  0x38 cap_touch(ft5x0x)  0x4a atmel_cap_touch  0x5d gt_cap_touch
i2c-5:  0x28 nfc
i2c-6:  0x68 vproc_buck(da9214)
i2c-7:  0x1c rt5735-regulator   0x60 vgpu_buck(fan53555)
i2c-8:  0x36 camera_main_hw(kd_camera_hw_trigger)
```

### Главное: EEPROM камеры отсутствует физически

Адреса `0xB0` (BRCB032GWZ) и `0xA0` (S5K3L8_ZK) на шинах **нет вообще**.
Есть только сам сенсор (`0x36` на i2c-2, драйвер `kd_camera_hw`) и мотор
автофокуса (`0x72` на i2c-2, драйвер `MAINAF`).

Возможная причина — нет `CONFIG_MTK_CAM_CAL` в ядре, поэтому драйвер cam_cal
не зарегистрировался и не создал свой узел на шине. Но даже если включить
(мы пробовали, `09ea0a3` → `c4da91f`), HAL 8.1 всё равно не умеет читать
EEPROM.

Вывод: **заводской калибровки 3A на nikel нет ни в разделах, ни на шине.**

---

## 2. Автофокус: почти решение

### Что происходит

Ядро при загрузке ищет имя мотора:

```
[AF_SetMotorName] Search Motor Name : AK7371AF
[AF_SetMotorName] Search Motor Name : BU6424AF
[AF_SetMotorName] Search Motor Name : BU6429AF
[AF_SetMotorName] Search Motor Name : BU63165AF
```

и HAL после этого сообщает, что мотор — `Dummy`.

### Драйвер в ядре есть

```
CONFIG_MTK_LENS_BU63165AF_SUPPORT=y
CONFIG_MTK_LENS_AD5820AF_SUPPORT=y
CONFIG_MTK_LENS_DW9718AF_SUPPORT=y
CONFIG_MTK_LENS_DW9714AF_SUPPORT=y
CONFIG_MTK_LENS_DW9715AF_SUPPORT=y
CONFIG_MTK_LENS_LC898212XDAF_SUPPORT=y
```

`BU63165AF` собран. И HAL как раз просит именно его — в таблице линз
`LensId = 0x6316` = **BU63165AF**.

### Но таблица линз не для нашего сенсора

```
LensMCU[CurrSensorDev]0x0001 [CurrSensorId]0x30c8      <- наш сенсор S5K3L8
LensMCU[LensInitTable-0][SensorId]0xffff,[LensId]0xffff
LensMCU[LensInitTable-1][SensorId]0x0230,[LensId]0x6316  <- чужой сенсор 0x0230
LensMCU[LensInitTable-2][SensorId]0x0000,[LensId]0x0000
LensMCU[LensInitTable-3][SensorId]0x0000,[LensId]0x0000
LensMCU[CurrLensIdx]0
```

Запись про `0x0230` (другой сенсор) есть, записи про `0x30c8` (наш) — нет.
Поэтому `CurrLensIdx = 0`, имя мотора не определяется, HAL ставит `Dummy`.

### Откуда берётся таблица

Проверено и исключено:

- **не из `nvcfg/camera/`**: скопировали `nv_lens_main` → `nvcfg/camera/nv_lens`
  и → `nvcfg/camera/debug/nv_lens` (HAL читает именно
  `vendor/nvcfg/camera/debug/nv_lens`, строка есть в
  `libcam.hal3a.v3.nvram.so`), перезапустили HAL — таблица не изменилась.
  В файле `nv_lens_main` (22528 байт) вообще нет байтов `0x0230`/`0x6316`
  ни в LE, ни в BE.
- **не из библиотеки**: в `libcam.hal3a.v3.so` есть `0x6316` ровно один раз
  (@51952) и `0x0230` восемь раз, но пара `(0x0230, 0x6316)` рядом не
  стоит — это разные структуры (в @51952 идёт массив AF-драйверов с
  `LensId`+`0x000c0012`+смещением).
- **таблица приходит из NVRAM**: `MCUDrv::lensSearch()` работает с
  `NvramDrvBase::getBuf<NVRAM_LENS_PARA_STRUCT>`, то есть из
  `CAMERA_LENS` в разделе `nvram`.

### Запись CAMERA_LENS: имя есть, данных нет

В сыром разделе `nvram` (`/dev/mmcblk0p18`, 5 242 880) запись `CAMERA_LENS`
найдена @263450, но за ней только заголовок:

```
3030300043414d4552415f4c454e53 00000000 ...   (имя, 64 байта)
```

`0x6316` (LensId) в сыром разделе **не встречается ни разу** (0 вхождений
LE и BE). `0x0230` — 4 вхождения на смещениях 270908 / 271574 / 273572 /
274238, то есть ~7.5 КБ после CAMERA_LENS; это уже другая область.

Значит таблица линз, которую видит HAL, приходит из **другого** источника,
и в сыром разделе её нет.

### Гипотеза, которую стоит проверить

`LensInitTable` с 4 записями может приходить из `nv_lens_main` через
`libnvram.so` — но там ID записаны в каком-то не-2-байтовом виде, либо
в `nvdata`. Стоит:

1. Найти в `nv_lens_main` (22528 байт) смещение таблицы: первые 64 байта —
   заголовок, дальше идут значения 0x0f, 0x1e, 0x2d, 0x41… (шаг 0x0f) —
   похоже на таблицу моментов съёмки. Дальше искать 4 пары ID.
2. Сравнить `nv_lens_main` (nikel 7.1.2) с тем, что ожидает 8.1: в
   `libcam.hal3a.v3.nvram.so` есть строка
   `NvramDrv [Lens] NVRAM data version = %d; F/W data version = %d`, то есть
   сверка версий.

Если таблица лежит в `nv_lens_main` — её можно поправить (раздел `nvcfg`
смонтирован **rw**), подставив `0x30c8` вместо `0x0230`.

---

## 3. Мелочи, замеченные по дороге

- Ядро ищет `Search Motor Name` — это драйвер `MAINAF` перебирает имена.
  Список из 4 имён (AK7371AF, BU6424AF, BU6429AF, BU63165AF) — это
  доступные моторы в **этом** ядре, значит BU63165AF в списке есть и
  выбирается он.
- В `libcam.hal3a.v3.so` строки с именами моторов: `GAF001AF GAF002AF
  GAF008AF GAF009AF MAIN2AF SUB2AF`. В `libcameracustom.so` (shift-vendor):
  `BU63165AF DW9715AF DW9763AF`. То есть имена есть в обоих, вопрос только
  в выборе по таблице.
- Второй AI вставил в систему патч `[nikel-cam]` в libcameracustom.so:
  ```
  [nikel-cam] S5K3L8 found: write id 0x5a, id 0x30c8, module id 0xff
  [nikel-cam] S5K3L8 not at write id 0x5a (read 0x0)
  [nikel-cam] OV13853 check at write id 0x6c: id 0x0 (no answer)
  ```
  То есть перебор сенсоров уже есть, и S5K3L8 находится. Удалённая
  проверка фронтальной камеры (OV13853) — не отвечает.

---

## 4. Безопасный эксперимент (сделать на устройстве)

`/android/vendor/nvcfg` смонтирован **rw** (`ext4 rw,nosuid,nodev,noatime...`),
поэтому таблицу линз можно править прямо на устройстве. Порядок:

```bash
# 1. найти смещение таблицы в nv_lens_main
python3 - <<'EOF'
d=open("/android/vendor/nvcfg/camera/nv_lens_main","rb").read()
for i in range(0, len(d)-4, 2):
    a=int.from_bytes(d[i:i+2],"little"); b=int.from_bytes(d[i+2:i+4],"little")
    if a==0x0230 and b==0x6316: print("пара @", i)
EOF

# 2. если найдено - заменить 0x0230 -> 0x30c8 (оба 2 байта, LE, без сдвига)
#    и перезапустить HAL
```

Перед правкой сделать копию файла. Если после правки в логе появится
`LensMCU[LensInitTable-1][SensorId]0x30c8,[LensId]0x6316` и
`Set Motor Name : BU63165AF` — автофокус заработает.
