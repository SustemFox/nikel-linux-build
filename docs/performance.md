# Производительность UT на nikel (замеры 2026-11-30, ядро 3.18.60 halium)

## Что было видно на живом телефоне

| Симптом | Причина | Исправление |
|---|---|---|
| `[PBM] (C/G)=2763,0 => (D/L/M1/M3/F/C/G)=1255,171,3000,0,0,300,0` | PBM держит модему MD1 3000 мВт (MD1_MAX_PW), модем под UT не стартует и никто не снимает резерв. CPU получает только нижнюю границу 300 мВт, GPU 1 мВт | `patches/halium/0005` — `switch_md1 = 0` по умолчанию (CCCI сам ставит 1, когда модем реально включается) |
| GPU limit index 6 = 238 МГц из 700 | следствие PBM; `gpufreq_limited_pbm_ignore=1` не снимал уже выставленный лимит; чтение файла печатало метку `g_limited_oc_ignore_state` (копипаст, обработчик записи был правильный) | `0006` — при ignore=1 лимит сбрасывается + уведомление GPU DVFS; метка исправлена |
| `/proc/ppm/policy/dlpt_limit` = 306 → CPU 481 МГц на зарядке при 60% | PPM DLPT-политика применяет бюджет PBM | `0007` — DLPT-политика PPM выключена по умолчанию (`echo 5 1 > /proc/ppm/policy_status` включает) |
| HICA в `LL_ONLY`, `hica_is_limit_big_freq=1` | нет Android perfservice/power HAL | `0007` — `fix_power_state = 4L_LL`, `hica_is_limit_big_freq = 0` (`echo -1 > /proc/ppm/policy/hica_power_state` вернёт алгоритм HICA) |
| `[DLPT_POWER_OFF_EN] run` каждые 10 с | `DLPT_POWER_OFF_THD = 100` → проверка всегда; ребут только если PMIC дважды увидел Vbat < 3.1 В | `0008` — лог в BAT_LOG_FULL; при подключённой зарядке ребут не делается (без зарядки — как было) |
| ~80 строк dmesg/с | регистровые дампы на `-ENOSYS` (glibc пробует rseq 293 / statx 291 в каждом процессе), `_cpufreq_set_locked()` (в mt_cpufreq.c `#define DEBUG 1`), `ccmni_ioctl unknown ioctl cmd=8b07` (Qt bearer), PBM/PPM | `0009` + `0005`/`0007`; дампы ENOSYS можно вернуть `echo 2 > /proc/sys/debug/exception-trace` |
| `CONFIG_DEBUG_SPINLOCK=y` | временная диагностика misc_mtx | выключен в `config/halium-nikel.fragment` (SCHED_DEBUG оставлен) |
| interactive: L-кластер 1846↔325 МГц каждые 100 мс | стоковые твики (hispeed=max, min_sample_time 80 мс) | `nikel-cpu-tune.service` (`/etc/default/nikel-cpu-tune`) |

## Userspace (ut/overlay)

Юниты лежат в `/usr/lib/systemd/system` (включены симлинками в
`multi-user.target.wants`): `/etc/systemd/system` на телефоне — persistent-путь из
`/data/system-data`, новые файлы образа туда не попадают.

- `nikel-vendor.service` — `/userdata/shift-vendor` → `/android/vendor` (как на телефоне;
  копия в `/etc/systemd/system` на текущем телефоне имеет приоритет — содержимое то же).
- `nikel-vndk.service` (`/usr/libexec/nikel/vndk-mounts.sh`): `/userdata/shift-vndk-sp/{lib,lib64}` →
  `/android/system/{lib,lib64}/vndk-sp-26`, `/userdata/shift-vndk26/{lib,lib64}` →
  `/android/system/{lib,lib64}/vndk-26`. До старта контейнера, пропускает уже смонтированное.
- `nikel-android-hals.service` — `ctl.start` для `configstore-hal-1-0`, `gralloc-2-0`,
  `hwcomposer-2-1` и `power-hal-1-1` (MediaTek power HAL; выключается
  `NIKEL_POWER_HAL=0` в `/etc/default/nikel-android-services`). Before=lightdm.
- `nikel-wifi.service` — `wmt_loader` (если нет `/dev/stpwmt`), ~5 с, `wmt_launcher`,
  ожидание `/dev/wmtWifi`, `echo 1 > /dev/wmtWifi` до появления `wlan0`.
  Before=lightdm.service (lomiri-indicator-network не видит wlan0, появившийся после его
  старта); если сессия уже запущена — скрипт делает `systemctl --user restart
  lomiri-indicator-network` для каждого пользователя. TimeoutStartSec=90s.
- `device-hacks` больше не висит вечно на `service.nvram_init`/`service.wcn.driver.ready`.
- pulseaudio: drop-in `nikel-vndk26.conf` ставит `HYBRIS_LD_LIBRARY_PATH` с vndk-26/vndk-sp-26
  перед `/system/lib64` (ICU 58 для libxml2 из vndk-26, `android::CallStack` в libutils 8.1).
  **Не проверено на устройстве.**

## Что проверить после прошивки

```bash
dmesg | grep -c .                     # было ~80 строк/с
dmesg | grep 'PBM\] (C/G)'            # не должно быть M1=3000
cat /proc/ppm/policy_status | grep DLPT       # disabled
cat /proc/ppm/policy/hica_power_state        # 4L_LL
cat /proc/gpufreq/gpufreq_var_dump | grep -i limit
systemctl status nikel-vendor nikel-vndk nikel-android-hals nikel-wifi nikel-cpu-tune device-hacks
ip link show wlan0
systemctl --user status pulseaudio
```
