# Диагноз камеры на nikel: полный разбор (2026-12-01)

Проверено на живом устройстве. Ядро `Tue Dec 1 06:35:51 UTC 2026`, vendor от SHIFT6m 8.1.

---

## Коротко

Камера **не показывает изображение**, потому что 3A-движок (`libcam.hal3a.v3.so`)
падает с `abort()` при первой попытке обновить ISP-профиль. Причина — в NVRAM:
калибровочные данные камеры лежат в разделах, записанных под **los 15.1 (nikel)**,
а HAL мы запускаем от **SHIFT6m 8.1**, и он ожидает другую схему LID.

Это **не** проблема ядра и **не** проблема CAM_CAL-драйвера.

Цепочка отказа:

```
нет NVRAM-калибровки 3A/shading
  -> setIspPregain(): R = 0, G = 0, B = 0          (нулевое усиление = чёрный кадр)
  -> tsfSetRatoTblChg Error(0x80000005)            (нет таблицы затенения)
  -> Hal3ARawImp::postCommand -> abort()           (3A-движок валится)
  -> camerahalserver умирает
  -> клиент получает DEAD_OBJECT                   (minimediaservice падает)
  -> видоискатель пустой
```

---

## Доказательства

### 1. Где именно падает

```
F/DEBUG: #09 libcam.hal3a.v3.so (Hal3ARawImp::postCommand(ECmd_T, ParamIspProfile_T const*)+1068)
F/DEBUG: #10 libcam.hal3a.v3.so (Hal3AFlowCtrl::postCommand+222)
F/DEBUG: #11 libcam.hal3a.v3.so (Hal3AFlowCtrl::doUpdateCmd+168)
F/DEBUG: #12 libcam.hal3a.v3.so (Thread3AImp::onThreadLoop(void*)+584)
```

Перед падением:

```
E/isp_mgr_rpg: setIspPregain(): R = 0, G = 0, B = 0, pregain(512)
E/tsf_rto2: [tsfSetRatoTblChg] Error(0x80000005): MTKTSF_FEATURE_SET_TBL_CHANGE
```

`CamCal` тут ни при чём — он лишь сообщает об отсутствии данных.

### 2. Версии NVRAM: калибровки нет

```
D/nvbuf_util: readRamVersion nvRamId=0 ver : isp=0,3a=0,sh=0,lens=33,pl=0,stb=0,tsf=0,geo=0,feature=0
```

Прочитана **только** линза (`lens=33`), всё остальное — ноль, то есть
`readDefaultData`. Это и есть отсутствие калибровки 3A/затенения/ISP.

Откуда берётся `lens=33`: `/vendor/nvcfg/camera/nv_version_main` содержит
`00 00 21` = 33, а `/vendor/nvcfg/camera/nv_lens_main` (22528 байт) — сама
линза. **Линза в порядке, остальное отсутствует.**

### 3. Где данные должны лежать

`/vendor/nvdata/APCFG/APRDCL/FILE_VER` (ожидаемый список файлов NVRAM):

```
CAMERA_Para  CAMERA_3A  CAMERA_SHADING  CAMERA_DEFECT  CAMERA_SENSOR
CAMERA_LENS  CAMERA_VERSION  CAMERA_FEATURE  CAMERA_GEOMETRY
CAMERA_SHADING2..12  CAMERA_PLINE1..12  CAMERA_AF  CAMERA_FLASH_CALIBRATION
```

Фактически в `/vendor/nvdata/APCFG/APRDEB/` лежит **5 файлов**:

```
BT_Addr  GPS  OMADM_USB  WIFI  WIFI_CUSTOM
```

Ни одного `CAMERA_*`. `find /android/vendor/nvdata -name 'CAMERA*'` — пусто.

### 4. Почему nvram_daemon не развернул данные

`nvram_daemon` (vendor 8.1, oneshot) должен распаковать `AllFile` в отдельные
файлы `APCFG/APRDEB/`. Он падает:

```
NVRAM: Total nvram Lid number is error !!!
exit=1
```

Это видно в логах прошлых попыток на телефоне: `/userdata/nvd-run.log`,
`/userdata/nvd-strace.log`. Ручной запуск `/vendor/bin/nvram_daemon` —
та же ошибка, файлов `CAMERA_*` не появляется.

Механизм: `nvram_daemon` сверяет число LID в разделе с тем, что ожидает
vendor, и при несовпадении выходит. То есть **число/состав LID в разделах
nikel не совпадает с тем, что ждёт HAL от SHIFT6m.**

Уже пробовали обойти через урезанный fstab (`/userdata/fstab.nvram-min`,
bind поверх `/android/vendor/etc/fstab.mt6797`) — не помогло, ошибка не в fstab.

### 5. Данные физически есть, но не в нужном виде

`AllFile` (1 947 586 байт) содержит 34 записи `CAMERA_*` — это **таблица имён**
(LID), начиная со смещения 936, шаг 74 байта на запись:

```
@  936  CAMERA_P
@ 1010  CAMERA_3A
@ 1084  CAMERA_SHADING
...
@ 4340  CAMERA_AF
@ 4414  CAMERA_FLASH_CALIBRATION
```

Тот же формат в сыром разделе `nvram` (`/dev/mmcblk0p18`, 5 МБ) — записи
`CAMERA_3A` и т.д. идут подряд с шагом 74.

Рядом, в этом же разделе, `BT_Addr` @237 содержит **реальные данные**
(`0120777e7f...`), а записи `CAMERA_*` — только имена с нулями.

Вывод: разделы `nvcfg`/`nvdata`/`nvram` записаны **los 15.1 для nikel**,
где схема LID другая (и, судя по нулям, заводской калибровки 3A там тоже
нет — она в другом разделе, например `protect_f`/`protect_s`).

Бэкапы разделов есть: `/userdata/nv-backup-20261130/`
(`nvcfg.img`, `nvdata.img`, `nvram.img`, `proinfo.img`, `protect1.img`, `protect2.img`).

### 6. HAL ищет не те символы

```
W/HalSensorList: constructCustStaticMetadata_PROJECT_TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW not found
W/HalSensorList: constructCustStaticMetadata_PROJECT_TUNING_3A_COMMON not found
```

В vendor от SHIFT6m есть только `DEVICE_`-варианты:

```
constructCustStaticMetadata_DEVICE_TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW
constructCustStaticMetadata_DEVICE_TUNING_3A_COMMON
constructCustStaticMetadata_DEVICE_SENSOR_SENSOR_DRVNAME_S5K3L8_MIPI_RAW
...
```

`PROJECT_TUNING_*` — **ноль** в обеих библиотеках
(`libcam.halsensor.so`, `libmtkcam_metastore.so`). То есть префикс
`PROJECT_` ожидает проектной tuning-библиотеки, которой в vendor SHIFT6m
просто нет. `libcameracustom.so` (20 МБ) содержит 30 строк про S5K3L8, но
`constructCustStaticMetadata` в ней **ноль** — она отвечает за другое
(PD-калибровки, `PD_S5K3L8MIPIRAW`).

Отдельно: **в стоковом vendor nikel 7.1.2** (`/userdata/nikel-vendor/lib64/`)
есть `libcameracustom.so` (20 917 768 байт, md5 `5a2e9b79...`) и полный
набор `libcam.hal3a.v3.so`, `libcam.halsensor.so`, `libcam.hal3a.v3.nvram.so`,
`libcamalgo.so`, `libcamdrv_tuning_mgr.so`, `libn3d3a.so`. md5 отличается от
shift-версии (`715c78a4...`).

### 7. Сенсор и линза определены верно

```
D/CAM_CUS_MSDK: SensorId == pstSensorInitFunc[1].SensorId=30c8      (S5K3L8)
D/LensMCU: LensMCU[LensInitTable-1][SensorId]0x0230,[LensId]0x6316
```

Сенсор S5K3L8 (0x30c8) на месте, таблица линз тоже. Ядро собрано с
`CONFIG_CUSTOM_KERNEL_IMGSENSOR="s5k3l8_mipi_raw s5k5e8yx_mipi_raw nikel_slot"`.

### 8. Автофокус — отдельная проблема

```
[AFthread] MAINAF [AF_SetMotorName] Set Motor Name : Dummy
[AFthread] MAINAF [AF_SetMotorName] Search Motor Name : AK7371AF
[AFthread] MAINAF [AF_SetMotorName] Search Motor Name : BU6424AF
... (20 имён, ни одно не найдено)
```

Драйвер перебирает имена моторов и не находит ни одного. В ядре собраны
`BU63165AF`, `AD5820AF`, `DW9718AF`, `DW9714AF`, `DW9715AF`, `LC898212XDAF`.
Но сам HAL просит `LensId=0x6316` — это **BU63165AF** (0x6316 = BU63165!).

То есть таблица линз указывает на BU63165AF, а драйвер ищет `BU63165AF`
(в списке `Search Motor Name` его нет — там `BU63165AF` есть, но порядок
перебора идёт по `Set Motor Name : Dummy`, то есть выбора не произошло).

Требуется проверить `CONFIG_MTK_LENS_BU63165AF_SUPPORT` + `MTK_LENS` и
то, что HAL реально шлёт имя мотора. Это отдельная задача (#3).

---

## Что уже исключено

| гипотеза | вердикт |
|---|---|
| Нужен драйвер CAM_CAL в ядре | **нет** — EEPROM на nikel отсутствует, `nikel_defconfig` его выключает; включение ломало картинку (откачено, `c4da91f`) |
| Права на `/dev/CAM_CAL_DRV` | не при чём — `open()` проходил, HAL падал на ioctl-чтении |
| `nvram_daemon` не запущен | запускается, но падает с `Total nvram Lid number is error` |
| Обход `debug.lsc_mgr.enable=0` | не помогает — сбой глубже, в 3A-движке |
| `hw-probe` покажет проблему | нет — MediaTek-устройства не видны через sysfs-классы |
| Tuning-символы для S5K3L8 | есть, но с префиксом `DEVICE_`, а HAL ищет `PROJECT_` |

---

## Направления решения

### A. Vendor от nikel вместо SHIFT6m (самое перспективное)

Стоковый vendor nikel (7.1.2) уже лежит в `/userdata/nikel-vendor/` и содержит
полный камерный стек под nikel: `libcameracustom.so` (20 МБ), `libcam.hal3a.v3.so`,
`libcam.halsensor.so`, `libcamalgo.so`, `libcamdrv_tuning_mgr.so`, `libn3d3a.so`.
Проблема: у него API 7.1, а контейнер — Halium 9 / 8.1 HAL.

Варианты: взять из nikel-Vendor **только** камерные библиотеки 3A/tuning и
подложить поверх shift-vendor, либо найти Android 9/10 прошивку nikel
(LineageOS 17+ / MIUI 11+) и взять vendor оттуда — там и NVRAM, и HAL
согласованы между собой.

### B. Разобраться с NVRAM

Записи `CAMERA_*` в разделе `nvram` есть, но файлов в `APRDEL` нет, а
`nvram_daemon` упирается в несовпадение числа LID. Варианты:
- понять, где именно заводская калибровка (вероятно `protect_f`/`protect_s`
  или `nvcfg/sensor`, оба каталога сейчас **пустые**);
- проверить `protect1.img`/`protect2.img` из бэкапа на наличие CAMERA-данных;
- если калибровки нет нигде — генерировать её нечем, и нужен путь A.

### C. Прописать `PROJECT_TUNING`-символы

Нужна библиотека, экспортирующая
`constructCustStaticMetadata_PROJECT_TUNING_3A_SENSOR_DRVNAME_S5K3L8_MIPI_RAW`
и `..._PROJECT_TUNING_3A_COMMON`. В дереве SHIFT6m таких нет вообще.
Возможно, они генерируются из `libcameracustom.so` конкретного проекта —
если взять версию от nikel-проекта, символы появятся.

### D. Обойти 3A через конфиг HAL

Если 3A-движок умеет работать без калибровки (через `project.tuning` /
`vendor.debug.mtkcam`-пропсы), можно попробовать отключить именно 3A, а не LSC.
Список пропсов HAL: `lxc-attach -n android -- /system/bin/getprop | grep -i mtkcam`.

---

## Полезные команды

```bash
# что реально есть в NVRAM (ожидаемый список)
cat /android/vendor/nvdata/APCFG/APRDCL/FILE_VER | strings -n 6 | grep CAMERA

# что реально лежит
ls /android/vendor/nvdata/APCFG/APRDEB/

# версии калибровок от HAL
lxc-attach -n android -- /system/bin/logcat -d | grep readRamVersion

# почему nvram_daemon падает
cat /userdata/nvd-run.log
cat /userdata/nvd-strace.log

# бэкап разделов NVRAM
ls -la /userdata/nv-backup-20261130/
```

## Бэкапы на устройстве

```
/userdata/boot-backup-20261130.img
/userdata/boot-backup-20261130-1104.img
/userdata/boot-backup-20261201-1104.img
/userdata/boot-backup-20261201-1144.img
/userdata/boot-pre-550db1b.img
/userdata/boot-pre-5e9f082.img
/userdata/nv-backup-20261130/{nvcfg,nvdata,nvram,proinfo,protect1,protect2}.img
```

---

## ОБХОД НАЙДЕН И РАБОТАЕТ: отключить LSC

`nikel-camera-fixups.service` ставит три пропса **до** старта контейнера:

```
debug.lsc_mgr.enable = 0
debug.lsc_mgr.manual_tsf = 0
persist.debug.lsc_mgr.enable = 0
```

С ними 3A-движок перестаёт применять отсутствующие таблицы затенения, и
**превью работает**: видно изображение с камеры (проверено на телефоне,
кадр снят через `mirscreencast`). Картинка тёмная и шумная — это и есть
отсутствие калибровки, но она настоящая.

До обхода:

```
E/isp_mgr_rpg: setIspPregain(): R = 0, G = 0, B = 0
E/tsf_rto2: [tsfSetRatoTblChg] Error(0x80000005)
F/DEBUG: Hal3ARawImp::postCommand -> abort()   (3A-движок)
F/HidlStatus: DEAD_OBJECT
```

После обхода — падений нет, `camerahalserver` живёт стабильно.

Обход **переживает перезагрузку**: `/etc/systemd/system` на устройстве это
bind-mount `/userdata/system-data/etc/systemd/system`, то есть persistent.
Проверено ребутом.

### Установка вручную (если оверлей ещё не в образе)

```bash
sudo tee /etc/systemd/system/nikel-camera-fixups.service >/dev/null <<'EOF'
[Unit]
Description=nikel: camera workarounds (no 3A calibration in NVRAM)
After=local-fs.target
Before=lxc@android.service
RequiresMountsFor=/userdata

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'P="lxc-attach -n android -- /system/bin/setprop"; $P debug.lsc_mgr.enable 0; $P debug.lsc_mgr.manual_tsf 0; $P persist.debug.lsc_mgr.enable 0'

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable nikel-camera-fixups.service
sudo systemctl start nikel-camera-fixups.service
```

### Что осталось

Обход убирает аварийное падение, но не даёт нормального качества:
нужна сама калибровка 3A/shading/ISP. Пути — в разделе «Направления
решения» выше; главный кандидат — стоковый vendor nikel или прошивка
Android 9+ под nikel, где HAL и NVRAM согласованы между собой.

---

## Уточнение: несовместимость схем NVRAM 7.1.2 и 8.1

Подробно — `docs/camera-nvram-layout.md`. Коротко: nikel 7.1.2 и SHIFT6m 8.1
используют **разные механизма калибровки камеры** (EEPROM/CamCal против
NVRAM/tuning), а разделы на телефоне записаны 7.1.2-камерой, тогда как HAL
от 8.1 ждёт свою схему LID.

Проверено: проектного tuning (`PROJECT_TUNING`) нет ни в vendor от SHIFT6m,
ни в system-части его OTA (проверено на устройстве, релиз
`shift6m-system-cam.tar.zst`); данные `CAMERA_3A` в разделах физически
пустые (33 ненулевых байта из 200 после имени — только заголовок записи);
в `protect1`/`protect2` калибровки тоже нет.

Значит нужен /vendor 8.1 **от nikel** (LineageOS 15.1) и, вероятно,
NVRAM-разделы от него же.
