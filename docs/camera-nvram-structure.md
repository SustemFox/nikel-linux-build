# Камера: структура NVRAM вскрыта (2026-12-01 16:00)

Продолжение. Главное — **найдена точная структура таблицы версий NVRAM**, и
доказано, почему подделка данных убивает HAL.

---

## 1. `nv_version_main` — таблица версий, раскрыта экспериментом

Файл 80 байт, читается как массив `u32`. В оригинале там был единственный
ненулевой байт:

```
hex: 0000000000000000000000000000000000002100...
                                       ^^^^ byte[18] = 0x21 = 33
```

И лог показывал `lens=33`. Маркерный эксперимент (записал `u32[i] = 0x100+i`)
дал точную раскладку:

```
readRamVersion: isp=256,3a=0,sh=259,lens=0,pl=262,stb=0,tsf=265,geo=0,feature=268
```

Отсюда:

| поле | где | проверено |
|---|---|---|
| `isp` | `u32[0]` (offset 0) | 256 = 0x100 ✓ |
| `shading` | `u32[3]` (offset 12) | 259 = 0x103 ✓ |
| `pline` | `u32[6]` (offset 24) | 262 = 0x106 ✓ |
| `tsf` | `u32[9]` (offset 36) | 265 = 0x109 ✓ |
| `feature` | `u32[12]` (offset 48) | 268 = 0x10C ✓ |
| `lens` | **`byte[18]`** | 0x21 = 33 ✓ (не u32!) |

`3a`, `strobe`, `geo` не сдвинулись (остались 0) — значит они лежат в других
слотах, которые маркеры не задели; по аналогии с шагом 3 это `u32[1]`,
`u32[7]`, `u32[10]`.

**Важное:** `lens` читается как **один байт** из смещения 18, а не как u32.
Поэтому `u32[4] = 0x00210000` давало `lens=33` (младший значащий байт
попадает в 18 при little-endian).

---

## 2. HAL читает из двух мест, и `debug/` тоже рабочее

```
/vendor/nvcfg/camera/nv_<type>_main
/vendor/nvcfg/camera/debug/nv_<type>_main
```

Лог `nvbuf_util.cpp fname = vendor/nvcfg/camera/debug/nv_shading,_main_read`
расшифровывается как: сначала пробуется `debug/nv_shading`, потом
`debug/nv_shading_main`. Суффиксы из бинаря: `_main`, `_sub`, `_main_sec`,
`_sub_sec` (выбор по `deviceID`: main = 1, sub = 2).

`*_read` в конце имени — это HAL **сам пишет** debug-дамп прочитанной
структуры. То есть если файлов нет, HAL создаёт `nv_<type>_main_read` с
пустыми структурами.

---

## 3. Права доступа имеют значение

HAL работает **не от root**:

```
Uid: 1047  Gid: 1005  Groups: 1000 1003 1004 1006 1013 1015 1026
```

Файлы, созданные под root с правами `0644`, дают в логе:

```
E nvbuf_util.cppMError: ln=876: fopen fail
```

С `0666` (или владельцем `1047:1005`) `fopen fail` исчезает. Штатные файлы
`nv_lens_main` и `nv_version_main` имеют `-rw-rw-rw-` — не случайно.

---

## 4. Почему подделка данных ХУЖЕ отсутствия файлов

Проверено на живом устройстве. Если положить файлы с правильной версией
(`v=1`, совпадает с `vTar=1`), HAL их принимает:

```
NvramDrv checkDataVersionNew v=1 vTar=1     <- версия совпала, дефолт НЕ берётся
```

и даже `ERR_NO_SHADING` пропадает. **Но** внутри структур — нули, и HAL
падает целиком:

```
E CameraProviderManager: Transaction error opening camera device 0 ...
  Status(EX_TRANSACTION_FAILED): 'DEAD_OBJECT'
E CameraProviderManager: setUpVendorTags: ... 'DEAD_OBJECT'
pidof camerahalserver -> пусто (МЁРТВ)
```

То есть при `v=0` HAL берёт безопасные дефолты и превью работает (плохое,
но работает); при `v=1` с мусором — падает. **Это объясняет провал
`09ea0a3` с `CONFIG_MTK_CAM_CAL`.**

Откат проверен: `nv_version_main` восстановлен из `/data/nv_version_main.orig`
(md5 `6e9eecaa...`), `nv_lens_main` — из `/data/nv_lens_main.bak`
(md5 `26a62a40...`), HAL поднялся, `readRamVersion` вернулся к
`isp=0,3a=0,sh=0,lens=33,pl=0,stb=0,tsf=0`.

---

## 5. Что это даёт

До сих пор считалось, что нужен «/vendor 8.1 от nikel» и что калибровка
недостижима. Теперь известно **точное место**, куда её класть, и точный
формат ключей:

```
/vendor/nvcfg/camera/nv_version_main   (80 B)  <- версии, раскладка выше
/vendor/nvcfg/camera/nv_3a_main        (31748 B по дампу HAL)
/vendor/nvcfg/camera/nv_shading_main   (1050652 B)
/vendor/nvcfg/camera/nv_isp_main       (489632 B)
/vendor/nvcfg/camera/nv_pline_main     (336868 B)
/vendor/nvcfg/camera/nv_tsf_main       (70520 B)
/vendor/nvcfg/camera/nv_strobe_main    (5120 B)
```

Размеры — из дампов, которые HAL сам создал как `*_read`. Это **настоящие
размеры его структур**, а не догадки.

Осталось добыть **содержимое** этих структур. Источники:
1. `/dev/CAM_CAL_DRV` (EEPROM модуля) — на шине I2C адресов `0xB0`/`0xA0` нет;
2. NVRAM-раздел от прошивки, где камера nikel работала с 8.1-HAL.

Второго публично не существует. Первое требует включить
`CONFIG_MTK_CAM_CAL` с драйвером, который реально ответит на I2C — и тогда
`CamCalCamCal` сам заполнит структуры.

---

## 6. Безопасный порядок дальнейших попыток

1. Всегда бэкапить `nv_version_main` и `nv_lens_main` в `/data` (раздел
   `nvcfg` смонтирован rw, испортить легко).
2. Никогда не класть файлы с `v=vTar`, если содержимое — нули: HAL упадёт.
   Либо оставлять `v=0` (дефолты), либо класть реальные данные.
3. Проверять после каждого шага: `pidof camerahalserver` и
   `grep DEAD_OBJECT`.
4. Права ставить `0666`, владельца `1047:1005`.

---

## 7. Сводка текущего состояния (после отката)

```
readRamVersion: isp=0,3a=0,sh=0,lens=33,pl=0,stb=0,tsf=0,geo=0,feature=0
camerahalserver: жив
nvcfg: только nv_lens_main + nv_version_main (оригиналы, md5 совпадают)
APCFG/APRDEB: только BT_Addr, GPS, OMADM_USB, WIFI, WIFI_CUSTOM
```

Превью работает за счёт обхода LSC (`debug.lsc_mgr.enable=0`), качество
плохое — калибровки 3A по-прежнему нет.
