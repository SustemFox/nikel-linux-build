# Патчи ядра (ветка ut-nikel)

Применяются по порядку имён `scripts/build-halium-kernel.sh` (шаг 3/6) поверх
`kernel-shift-mt6797` @ `3c9dfd39bd0dfde70f5580716cc836e8d1600ab2`
(ветка `halium-9.0`) плюс overlay burnutec.

Скрипт делает `git apply --check`; если патч уже применён, он это распознаёт
(`git apply -R --check`), иначе сборка падает с `PATCH DID NOT APPLY`.

| Патч | Что делает |
|---|---|
| 0001 | `mt_usb`: работа без battery framework |
| 0002 | `xhci`: include `bq24296.h` |
| 0003 | `mtu3d`: `mediatek,usb3` в нижнем регистре |
| 0004 | `misc`: отказ от повторного `misc_register` (self-loop в `misc_list`) |
| 0005 | PBM: без резерва 3000 мВт под модем |
| 0006 | gpufreq: сброс лимита при `pbm_ignore` |
| 0007 | PPM: DLPT off, HICA `4L_LL`, снятие потолка big |
| 0008 | батарея: не выключаться по DLPT на зарядке |
| 0009 | тишина printk |
| 0011 | HPS mt6797: тишина hotplug-логирования |
| 0012 | Bluetooth: обход MWS |
| 0013 | CAM_CAL: S5K3L8 EEPROM `0xB0` |
| 0014 | `cpufreq_interactive`: автоматические MTK tunables считаются для своей policy |

## Нумерация

Номера **0010 и 0014+ заняты историей**: 0010 был отброшен при переработке
(его задачу закрыл 0004), поэтому в списке пропуск. `0014` появился позже
остальных и лежит отдельно от нумерации burnutec-оверлея (`0*.patch` из
`android_kernel_xiaomi_nikel`).

Ссылки на патчи в комментариях кода и в `config/halium-nikel.fragment`
должны указывать на существующие файлы — при перенумерации правьте и их.
