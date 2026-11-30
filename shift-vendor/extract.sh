#!/bin/bash
# Pull /vendor out of an official SHIFT6m ShiftOS OTA (same mt6797 kernel ABI as
# kernel-shift-mt6797) and pack the graphics/HAL part for the nikel Halium 9 container.
set -euo pipefail
URL="$1"; OUT="${2:-out}"
mkdir -p "$OUT" w && cd w
curl -sfL -o ota.zip "$URL"; sha256sum ota.zip
unzip -l ota.zip | grep -vE "META-INF/(com/android/metadata|CERT)" | head -40
if unzip -l ota.zip | grep -q payload.bin; then
  unzip -o -q ota.zip payload.bin
  pip install -q protobuf==3.20.3 bsdiff4 brotli zstandard >/dev/null
  git clone -q --depth 1 https://github.com/vm03/payload_dumper pd; pip install -q -r pd/requirements.txt >/dev/null || true
  python3 pd/payload_dumper.py --images vendor,system payload.bin >/dev/null; mv output/vendor.img vendor.img; mv output/system.img system.img
else
  unzip -o -q ota.zip 'vendor.*' 'system.*' || true
  git clone -q --depth 1 https://github.com/xpirt/sdat2img s2i
  [ -f vendor.new.dat.br ] && brotli -d -f vendor.new.dat.br
  python3 s2i/sdat2img.py vendor.transfer.list vendor.new.dat vendor.img >/dev/null
fi
file vendor.img
mkdir -p v && sudo mount -o ro,loop vendor.img v || { simg2img vendor.img vendor.raw.img && sudo mount -o ro,loop vendor.raw.img v; }
echo "== build.prop"; grep -hE "^ro\.(vendor\.)?build\.(version\.(release|sdk)|fingerprint|id)=" v/build.prop v/default.prop 2>/dev/null || true
echo "== hw"; ls v/lib64/hw | head -80
echo "== egl"; ls -la v/lib64/egl v/etc/vintf/manifest.xml v/manifest.xml 2>/dev/null || true
grep -hE "<name>android.hardware.graphics" v/manifest.xml v/etc/vintf/manifest.xml 2>/dev/null | sort -u || true
echo "== bin"; ls v/bin/hw 2>/dev/null | head -60
# Android 8.1 VNDK-SP from the same OTA's system: the Halium 9 GSI ships a vndk-sp-26
# that lacks 8.1 HIDL internals (gBnMap, hidl_binder_death_recipient), so the vendor
# HALs need the genuine 8.1 copies next to them.
mkdir -p s && sudo mount -o ro,loop system.img s
SR=s; [ -d s/system/lib64 ] && SR=s/system
echo "== vndk-sp"; ls $SR/lib64/vndk-sp | head -60
mkdir -p vndksp/lib64 vndksp/lib vndksp/vndk/lib64 vndksp/vndk/lib
sudo cp -a $SR/lib64/vndk-sp/. vndksp/lib64/; sudo cp -a $SR/lib/vndk-sp/. vndksp/lib/
# full 8.1 VNDK too (HIDL interface libs such as android.hardware.power@1.0)
ls -d $SR/lib64/vndk* || true
VD=""; for d in vndk vndk-27 vndk-26; do [ -d $SR/lib64/$d ] && { VD=$d; break; }; done
if [ -n "$VD" ]; then sudo cp -a $SR/lib64/$VD/. vndksp/vndk/lib64/; sudo cp -a $SR/lib/$VD/. vndksp/vndk/lib/
else  # 8.1 without a separate vndk dir: take the HIDL interface libs from lib/lib64
  sudo cp -a $SR/lib64/android.hardware.*.so $SR/lib64/android.hidl.*.so $SR/lib64/vendor.*.so vndksp/vndk/lib64/ 2>/dev/null || true
  sudo cp -a $SR/lib/android.hardware.*.so $SR/lib/android.hidl.*.so $SR/lib/vendor.*.so vndksp/vndk/lib/ 2>/dev/null || true
fi
echo "== vndk count"; ls vndksp/vndk/lib64 | wc -l
sudo tar -C v -cf - . | zstd -19 -T0 > "../$OUT/shift6m-vendor.tar.zst"
sudo tar -C vndksp -cf - . | zstd -19 -T0 > "../$OUT/shift6m-vndk-sp.tar.zst"
ls -la "../$OUT"
