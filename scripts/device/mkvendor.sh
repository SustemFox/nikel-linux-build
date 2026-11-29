#!/bin/sh
# Build /vendor for the Halium 9 container on nikel from the stock Android
# partition.
#
# Why this exists: the GSI (android-rootfs.img) ships only Android 9 EGL
# *loaders* - no Mali driver, no gralloc, no hwcomposer. Those live in the
# stock `system` partition (/dev/disk/by-partlabel/system, Android 7.1.2), so
# they have to be copied out and handed to the container.
#
# Run as root on the device. Idempotent: re-running just refreshes the copy.
#
#   sudo sh scripts/device/mkvendor.sh
#
# Then mount it into the container (this is not done automatically yet):
#   sudo mount --bind /var/lib/lxc/android/vendor /android/vendor

set -e

P27=/dev/disk/by-partlabel/system
MNT=/mnt/p27
V=/var/lib/lxc/android/vendor

[ "$(id -u)" = "0" ] || { echo "нужен root" >&2; exit 1; }
[ -e "$P27" ] || { echo "нет $P27" >&2; exit 1; }

echo "== монтирую стоковый system =="
mkdir -p "$MNT"
if ! mountpoint -q "$MNT"; then
    mount -o ro "$P27" "$MNT"
fi

if [ ! -f "$MNT/build.prop" ]; then
    echo "в $P27 нет build.prop - это не system" >&2
    exit 1
fi
echo "версия стока: $(grep -E '^ro.build.version.(release|sdk)=' "$MNT/build.prop" | tr '\n' ' ')"

echo "== копирую библиотеки =="
mkdir -p "$V/lib64"
# everything: 420 files, 190 MB. The graphics HALs pull in a long tail of MTK
# libraries (libdpframework -> libpqservice -> libxlog, ...), so copying the
# whole lib64 is simpler and safer than tracking the closure by hand.
cp -a "$MNT/lib64/." "$V/lib64/" 2>/dev/null || true

echo "== проверяю ключевые файлы =="
missing=0
for f in lib64/hw/gralloc.mt6797.so \
         lib64/hw/hwcomposer.mt6797.so \
         lib64/egl/libGLES_mali.so \
         lib64/libxlog.so \
         lib64/libdpframework.so; do
    if [ -f "$V/$f" ]; then
        echo "  OK   $f"
    else
        echo "  MISS $f"
        missing=$((missing + 1))
    fi
done

echo "== итог =="
echo "  файлов: $(ls "$V/lib64"/*.so 2>/dev/null | wc -l)"
echo "  размер: $(du -sh "$V" 2>/dev/null | awk '{print $1}')"

if [ "$missing" -gt 0 ]; then
    echo "ВНИМАНИЕ: не хватает $missing файлов" >&2
    exit 1
fi

echo
echo "Готово. Дальше:"
echo "  sudo sh scripts/device/patch_libpqservice.py   # если ещё не патчен"
echo "  sudo mount --bind $V /android/vendor"
