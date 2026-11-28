#!/bin/bash
# Ubuntu Touch (Halium 9 GSI) images for nikel from a prebuilt kernel.
# Usage (from repo root): KERNEL=work/out/Image.gz-dtb MODULES=work/modules ut/build-ut.sh [out-dir]
#   KERNEL   Image.gz-dtb from scripts/build-halium-kernel.sh
#   MODULES  optional INSTALL_MOD_PATH with lib/modules/<ver>
#   UT_IMAGE_SIZE  ubuntu.img size (default 4096M; nikel system partition is 3 GiB)
#   ONLY_BOOT=1    stop after boot.img + device tarball
# Out: boot.img (flash to 'recovery'), device_nikel.tar.xz, ubuntu.img.zst
set -xe
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UT="$REPO/ut"
OUT="$(realpath -m "${1:-$REPO/out}")"
W="$(realpath -m "${WORK:-$REPO/work}")/ut"
TOOLS_REF="${TOOLS_REF:-d1df556bd7ee4ba2c16eb4bb8e7d029b14833e60}"   # halium-generic-adaptation-build-tools main, 2026-11
KERNEL="$(realpath "${KERNEL:-$REPO/work/out/Image.gz-dtb}")"
mkdir -p "$OUT" "$W"
TMPDOWN="$W/downloads"; TMP="$W/tmp"
rm -rf "$TMP"; mkdir -p "$TMPDOWN" "$TMP/system" "$TMP/partitions"

# deviceinfo (+ optional size override) in a scratch dir that also holds overlay/
STAGE="$W/stage"; rm -rf "$STAGE"; mkdir -p "$STAGE"
cp "$UT/deviceinfo" "$STAGE/deviceinfo"; cp -a "$UT/overlay" "$STAGE/overlay"
[ -n "${UT_IMAGE_SIZE:-}" ] && sed -i "s/^deviceinfo_system_partition_size=.*/deviceinfo_system_partition_size=\"$UT_IMAGE_SIZE\"/" "$STAGE/deviceinfo"
[ -n "${UT_RELEASE:-}" ] && sed -i "s/^deviceinfo_ubuntu_touch_release=.*/deviceinfo_ubuntu_touch_release=\"$UT_RELEASE\"/" "$STAGE/deviceinfo"
cat "$STAGE/deviceinfo"

# build tools
if [ ! -d "$STAGE/build/.git" ]; then
  git clone -q https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools.git "$STAGE/build"
  git -C "$STAGE/build" checkout -q "$TOOLS_REF" || echo "WARN: $TOOLS_REF not found, using main"
fi
cd "$TMPDOWN"
[ -d android_system_tools_mkbootimg ] || git clone -q --depth 1 -b lineage-20.0 https://github.com/LineageOS/android_system_tools_mkbootimg
[ -f halium-boot-ramdisk.img ] || curl -fL --retry 3 -o halium-boot-ramdisk.img \
  https://github.com/halium/initramfs-tools-halium/releases/download/dynparts/initrd.img-touch-arm64
mkdir -p KERNEL_OBJ/arch/arm64/boot; cp "$KERNEL" KERNEL_OBJ/arch/arm64/boot/Image.gz-dtb

if [ -n "${MODULES:-}" ] && [ -d "$MODULES/lib/modules" ]; then
  mkdir -p "$TMP/system/lib"; cp -a "$MODULES/lib/modules" "$TMP/system/lib/"
  find "$TMP/system/lib/modules" -maxdepth 2 \( -name build -o -name source \) -type l -delete
fi

cd "$STAGE"
./build/make-bootimage.sh "$TMPDOWN" "$TMPDOWN/KERNEL_OBJ" "$TMPDOWN/halium-boot-ramdisk.img" \
    "$TMP/partitions/boot.img" "$TMP/system"
sz=$(stat -c %s "$TMP/partitions/boot.img"); echo "boot.img: $sz bytes"
[ "$sz" -le 16777216 ] || { echo "boot.img > 16 MiB, does not fit nikel recovery"; exit 1; }
./build/build-tarball-mainline.sh nikel "$OUT" "$TMP" usrmerge
cp "$TMP/partitions/boot.img" "$OUT/boot.img"
[ "${ONLY_BOOT:-}" = 1 ] && exit 0

# rootfs: latest UBports android9plus rootfs + Halium 9 GSI tarball + our device tarball
rm -rf "$W/ota"
./build/prepare-fake-ota.sh "$OUT/device_nikel.tar.xz" "$W/ota"
./build/system-image-from-ota.sh "$W/ota/ubuntu_command" "$OUT"
rm -rf "$W/ota" "$OUT/system.img"
mv "$OUT/rootfs.img" "$OUT/ubuntu.img"
e2fsck -fn "$OUT/ubuntu.img" || true
echo "ubuntu.img min size (resize2fs -P, 4k blocks):"; resize2fs -P "$OUT/ubuntu.img" 2>&1 | tail -1
dumpe2fs -h "$OUT/ubuntu.img" 2>/dev/null | grep -E "Block count|Free blocks|Block size"
zstd -T0 -10 --rm "$OUT/ubuntu.img"
ls -l "$OUT"
