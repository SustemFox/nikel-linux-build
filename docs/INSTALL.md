# Установка Ubuntu Touch на Redmi Note 4 MTK (nikel) с нуля

> Статус: схема собрана по тестовому телефону; полностью с нуля ещё не проверялась (issue #7).
> Если что-то не так — пишите в issue.

## Что нужно
- Телефон с разблокированным загрузчиком и TWRP.
- Для ручного способа: ПК с `adb` и `zstd` (Linux: `apt install adb zstd`; Windows: `zstd.exe` с github.com/facebook/zstd/releases).
- Последние релизы (вкладка Releases):
  - `ut-nikel-<run>-rN` → `ut-nikel-twrp-<run>.zip` (полный) или `ut-nikel-bootonly-<run>.zip` (только boot, если rootfs уже стоит);
  - `shift6m-vendor-<run>` (новее 2026-12-02) → `shift6m-vendor-twrp.zip` (автоматически) или три `*.tar.zst` (вручную).

Внимание: полный zip перезаписывает `/data/ubuntu.img` — всё, что было настроено внутри Ubuntu, пропадёт. `/data/media` (внутренняя память) не трогается.

## 1. Прошивка zip (TWRP)
1. TWRP → Install → `ut-nikel-twrp-<run>.zip`.
   Zip сам делает бэкап boot в `/sdcard/ut-nikel-boot-backup.img`, кладёт `/data/ubuntu.img` и шьёт boot.
2. Пока не перезагружайтесь — дальше vendor.

## 2а. Vendor — автоматически (рекомендуется)
Сразу после шага 1, в том же TWRP: Install → `shift6m-vendor-twrp.zip`.
Он раскладывает vendor, VNDK и hidl.memory по `/data` и в конце пишет «Готово». ПК не нужен.
Повторная прошивка безопасна (старые копии заменяются).

## 2б. Vendor — вручную (TWRP, по adb)
То же самое руками, если zip не сработал.
На ПК распакуйте zstd в обычный tar (в TWRP zstd обычно нет):
```
zstd -d shift6m-vendor.tar.zst     -o vendor.tar
zstd -d shift6m-vndk-sp.tar.zst    -o vndk.tar
zstd -d shift6m-system-cam.tar.zst -o syscam.tar
adb push vendor.tar vndk.tar syscam.tar /data/
```
Дальше `adb shell` в TWRP (`/data` в TWRP = `/userdata` в Ubuntu Touch):
```
cd /data
rm -rf shift-vendor shift-vndk-sp shift-vndk26 nikel-syscam
mkdir shift-vendor shift-vndk-sp nikel-syscam
tar -xf vendor.tar -C shift-vendor
tar -xf vndk.tar   -C shift-vndk-sp
mv shift-vndk-sp/vndk shift-vndk26          # lib64/ и lib/ для vndk-26
tar -xf syscam.tar -C nikel-syscam
# 8.1 hidl.memory для камеры (Pie-версия падает, превью чёрное)
cp nikel-syscam/lib64/hw/android.hidl.memory@1.0-impl.so shift-vendor/lib64/hw/
cp nikel-syscam/lib/hw/android.hidl.memory@1.0-impl.so   shift-vendor/lib/hw/
rm -f vendor.tar vndk.tar syscam.tar
ls shift-vendor/lib64/egl/libGLES_mali.so shift-vndk-sp/lib64 shift-vndk26/lib64 >/dev/null && echo OK
```
Должно напечатать `OK`.

## 3. Первая загрузка
Reboot → System. Первая загрузка длинная: мастер Lomiri может появиться через 2–5 минут.

Что делается само (сервисы `nikel-*` из образа):
- `nikel-vendor` — проверяет `/userdata/shift-vendor/lib64/egl/libGLES_mali.so`, правит vendor (`vendor-fixups.sh`) и биндит его в `/android/vendor`;
- `nikel-vndk` — биндит `/userdata/shift-vndk-sp` и `/userdata/shift-vndk26` поверх vndk-sp-26 / vndk-26;
- `nikel-android-hals` — запускает gralloc, hwcomposer, configstore, pq-2-0;
- `nikel-camera-fixups`, `nikel-camcal-link` — props и ссылка CAM_CAL для камеры;
- `nikel-nvdata`, `nikel-wifi`, `nikel-cpu-tune`, `nikel-writable`.

## Проверка
```
systemctl --failed          # ожидаемо: только apparmor.service
ls /android/vendor/lib64/egl
nmcli dev                   # wlan0
```

## Откат
TWRP → Install Image → `/sdcard/ut-nikel-boot-backup.img` → Boot.

## Известное
- Калибровка камеры не применяется (кадр есть, качество низкое) — #2.
- Плавность: в простое онлайн 2 ядра из 10 (HPS), разбирается — #7.
- AppArmor-сервис падает при загрузке.
- Звонки/SIM не проверялись.
