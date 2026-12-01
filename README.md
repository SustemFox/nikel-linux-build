# nikel-linux-build

Ubuntu Touch 24.04 (Halium 9) для Redmi Note 4X MTK (Xiaomi nikel, MT6797 / Helio X20).
Сборка только в GitHub Actions. Подробная история — [HANDOFF.md](HANDOFF.md).

**Установка с нуля:** [docs/INSTALL.md](docs/INSTALL.md).

## Статус на 2026-12-01 (ветка ut-nikel, 3ec3845)

| Что | Состояние |
|---|---|
| Загрузка UT 24.04 (ядро SHIFT 3.18 halium-9.0) | работает |
| Lomiri, дисплей, тач, подсветка | работает |
| Wi‑Fi, USB-сеть (RNDIS) + SSH | работает |
| Libertine | работает |
| Модем / RIL | ril_0/ril_1 Online, звонки не проверены |
| Bluetooth | hci0 поднимается, с устройством не проверено |
| Камера задняя (S5K3L8) | превью есть, качество плохое: нет OTP (CAM_CAL включён в 3ec3845, не проверен), нет автофокуса |
| Камера фронтальная | не определяется |
| Отпечаток (FPC1145) | не работает, biometryd замаскирован |
| Звук, GPS, NFC, SD/OTG | не проверены |
| apparmor.service | failed, не разобран |

### Камера — что сделано
- `CONFIG_MTK_MRDUMP_KEY` выключен (550db1b): EINT29 = GPIO29 (PDN sub-камеры) вызывал KEY_RESTART и выключение.
- `android.hidl.memory@1.0-impl.so` 8.1 из OTA SHIFT6m → `/android/vendor/lib{,64}/hw/` (Pie-версия падала на ABI libc++). shift-vendor кладёт его в shift6m-system-cam.tar.zst (lib*/hw); при установке скопировать в /userdata/shift-vendor/lib*/hw. В TWRP-zip vendor пока не входит (issue).
- Runtime-обход до проверки CAM_CAL: `setprop debug.lsc_mgr.enable 0`, `debug.lsc_mgr.manual_tsf 0` (иначе HAL падает в TsfCore).

## Источники

| Что | Откуда | Куда |
|---|---|---|
| Ядро | UBports `kernel-shift-mt6797`, ветка halium-9.0 — https://gitlab.com/ubports/porting/community-ports/android9/shift6m/kernel-shift-mt6797.git | boot.img (`build-ut.yml`) |
| Конфиг ядра | `config/halium-nikel.fragment` (этот репо) поверх defconfig SHIFT | ядро |
| Оверлей nikel (DT, LCM и т.п.) | https://github.com/burnutec/Redmi-Note-4-nikel-on-Lineage-Os-15.1 | ядро |
| Тулчейн | AOSP `aarch64-linux-android-4.9` (pie-release), Linaro 6.3.1 (rockchip-android) | сборка ядра |
| Проверка конфига | Halium `check-kernel-config` (halium-boot, halium-9.0) | CI |
| Vendor + VNDK 8.1 | OTA SHIFT6m `SHIFT6M.SOS.2.1.L.20250221-RELEASE-LIGHT-OTA.zip` (https://downloads.shiftphones.com/builds/) через `shift-vendor/extract.sh` (payload_dumper vm03, sdat2img xpirt) | `/var/lib/lxc/android/vendor`, `vndk-sp-26` |
| Rootfs UT | UBports 24.04 (`build-ut.yml`, вход rootfs) | system |
| AppArmor | `ubports/apparmor-backports-ut` | rootfs |
| mkbootimg | AOSP `platform/system/tools/mkbootimg` | boot.img |

Обновление — новым rootfs/boot из GitHub Actions (TWRP-zip), OTA нет.
