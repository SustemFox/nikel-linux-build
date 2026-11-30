#!/bin/bash
# Halium 9 kernel for Xiaomi Redmi Note 4 MTK (nikel, MT6797), burnutec path.
#
#   base:    UBports kernel-shift-mt6797, branch halium-9.0 (SHIFT 3.18.60 + UBports Halium changes)
#   overlay: burnutec/Redmi-Note-4-nikel-on-Lineage-Os-15.1 (android_kernel_xiaomi_nikel: kernel/ + 0001..0014)
#   then:    patches/halium/*.patch, burnutec's defconfig switches, config/halium-nikel.fragment
#
# Usage: scripts/build-halium-kernel.sh   (run from the repo root; x86_64 Linux host)
# Env:   WORK (default ./work), JOBS, LCM (optional CONFIG_CUSTOM_KERNEL_LCM override),
#        KERNEL_REF / OVERLAY_REF (commits to pin), LOCALVERSION
# Output: $WORK/out/Image.gz-dtb, $WORK/out/build.log, $WORK/out/config, $WORK/out/check-kernel-config.txt
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${WORK:-$REPO/work}"
JOBS="${JOBS:-$(nproc)}"
KERNEL_GIT=https://gitlab.com/ubports/porting/community-ports/android9/shift6m/kernel-shift-mt6797.git
KERNEL_BRANCH=halium-9.0
KERNEL_REF="${KERNEL_REF:-3c9dfd39bd0dfde70f5580716cc836e8d1600ab2}"   # 2025-10-18, verified: all 14 burnutec patches apply
OVERLAY_GIT=https://github.com/burnutec/Redmi-Note-4-nikel-on-Lineage-Os-15.1
OVERLAY_REF="${OVERLAY_REF:-731346f52548ce271f908a3b598039a25be4c22f}" # 2026-11-14 (V17)
TC1_GIT=https://github.com/rockchip-android/gcc-linaro-6.3.1-2017.05-x86_64_aarch64-linux-gnu
TC2_GIT=https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9
CHECK_URL=https://raw.githubusercontent.com/Halium/halium-boot/halium-9.0/check-kernel-config

K=$WORK/kernel; OV=$WORK/overlay; TC=$WORK/toolchain; OUT=$WORK/out
mkdir -p "$WORK" "$OUT"
export GIT_TERMINAL_PROMPT=0
step() { echo; echo "=== $* ==="; }

fetch_ref() {   # dir url branch ref
    if [ ! -d "$1/.git" ]; then
        git init -q "$1"; git -C "$1" remote add origin "$2"
    fi
    git -C "$1" fetch -q --depth 1 origin "$4" 2>/dev/null || {
        echo "commit $4 not fetchable directly, using branch $3"; git -C "$1" fetch -q --depth 1 origin "$3"; }
    git -C "$1" checkout -q -f FETCH_HEAD
    git -C "$1" clean -qfdx
    echo "$(basename "$1"): $(git -C "$1" log -1 --format='%H %ci %s')"
}

step "1/6 sources"
fetch_ref "$K" "$KERNEL_GIT" "$KERNEL_BRANCH" "$KERNEL_REF"
fetch_ref "$OV" "$OVERLAY_GIT" main "$OVERLAY_REF"

step "2/6 toolchain (same order as burnutec: Linaro 6.3.1, then AOSP GCC 4.9)"
CROSS=""
[ -x "$TC/linaro/bin/aarch64-linux-gnu-gcc" ] || git clone -q --depth 1 "$TC1_GIT" "$TC/linaro" || true
if "$TC/linaro/bin/aarch64-linux-gnu-gcc" --version >/dev/null 2>&1; then
    CROSS="$TC/linaro/bin/aarch64-linux-gnu-"
else
    [ -x "$TC/aosp/bin/aarch64-linux-android-gcc" ] || git clone -q --depth 1 -b pie-release "$TC2_GIT" "$TC/aosp"
    CROSS="$TC/aosp/bin/aarch64-linux-android-"
fi
echo "Using: $(${CROSS}gcc --version | head -1)"

step "3/6 nikel overlay + patches"
cd "$K"
cp -r "$OV/android_kernel_xiaomi_nikel/kernel/." .
for P in "$OV"/android_kernel_xiaomi_nikel/0*.patch "$REPO"/patches/halium/*.patch; do
    [ -f "$P" ] || continue
    if git apply --check "$P" 2>/dev/null; then git apply "$P"; echo "applied: $(basename "$P")"
    elif git apply -R --check "$P" 2>/dev/null; then echo "already in place: $(basename "$P")"
    else echo "PATCH DID NOT APPLY: $P"; git apply --check -v "$P" || true; exit 1; fi
done
# AppArmor 3 backport for 3.18 (UBports, replaces security/apparmor): needed for D-Bus/unix
# peer labels; without it media-hub gets an empty label and crashes (camera, video).
AA_REF="${AA_REF:-fc8d163c4e552f26576c1d72281cbc03667a8e14}"
if [ "${APPARMOR_BACKPORT:-1}" = 1 ]; then
    curl -sfL "https://raw.githubusercontent.com/ubports/apparmor-backports-ut/$AA_REF/apparmor-3.18.tar.bz2" -o "$WORK/aa318.tbz"
    # the .tar.bz2 in that repo is actually a plain tar; let tar auto-detect, extract aside first
    rm -rf "$WORK/aa318" && mkdir -p "$WORK/aa318" && tar xf "$WORK/aa318.tbz" -C "$WORK/aa318"
    [ -f "$WORK/aa318/apparmor/Kconfig" ] || { echo "apparmor backport: bad archive"; exit 1; }
    rm -rf security/apparmor && mv "$WORK/aa318/apparmor" security/ && echo "applied: apparmor-3.18 backport ($AA_REF)"
fi
# dtc host fix for GCC 10+ (already present in halium-9.0, kept for safety)
sed -i 's/^YYLTYPE yylloc;/extern YYLTYPE yylloc;/' scripts/dtc/dtc-lexer.lex.c_shipped
# burnutec's defconfig switches (nikel_setup_and_build.sh, nikel_off)
DEF=arch/arm64/configs/nikel_defconfig
for o in USB_XHCI_MTK USB_MTK_DUALMODE MTK_TINYSYS_SCP_SUPPORT; do
    sed -i "s/^CONFIG_$o=y/# CONFIG_$o is not set/" "$DEF"
done
if [ -n "${LCM:-}" ]; then
    sed -i "s/^CONFIG_CUSTOM_KERNEL_LCM=.*/CONFIG_CUSTOM_KERNEL_LCM=\"$LCM\"/" "$DEF"
fi
# MediaTek scripts sometimes call plain 'python'
mkdir -p "$WORK/bin"; command -v python >/dev/null || ln -sf "$(command -v python3)" "$WORK/bin/python"
export PATH="$WORK/bin:$PATH"

step "4/6 config: nikel_defconfig + halium-nikel.fragment"
export ARCH=arm64 CROSS_COMPILE="$CROSS"
GCC_MAJOR=$(${CROSS}gcc -dumpversion | cut -d. -f1)
if [ "$GCC_MAJOR" -ge 6 ]; then
    export KCFLAGS="-Wno-misleading-indentation -Wno-tautological-compare -Wno-unused-const-variable -Wno-shift-negative-value -Wno-nonnull-compare -Wno-bool-compare"
fi
make O=out nikel_defconfig >/dev/null
KCONFIG_CONFIG=out/.config scripts/kconfig/merge_config.sh -m -O out out/.config "$REPO/config/halium-nikel.fragment" >/dev/null
make O=out olddefconfig >/dev/null
[ -n "${LOCALVERSION:-}" ] && scripts/config --file out/.config --set-str CONFIG_LOCALVERSION "$LOCALVERSION"
echo "-- fragment options that did not stick:"
grep -E '^(CONFIG_[A-Z0-9_]+=|# CONFIG_)' "$REPO/config/halium-nikel.fragment" \
  | sed -E 's/^# (CONFIG_[A-Z0-9_]+) is not set/\1=n/' | while IFS= read -r l; do
    o=${l%%=*}; w=${l#*=}; g=$(grep -E "^$o=" out/.config | cut -d= -f2- || true); [ -z "$g" ] && g=n
    [ "$g" = "$w" ] || echo "  $o want=$w got=$g"; done
grep -E '^CONFIG_(CUSTOM_KERNEL_LCM|ARCH_MTK_PROJECT|BUILD_ARM64_APPENDED_DTB_IMAGE_NAMES)=' out/.config
cp out/.config "$OUT/config"
curl -sfL "$CHECK_URL" -o "$WORK/check-kernel-config" && \
  bash "$WORK/check-kernel-config" out/.config 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > "$OUT/check-kernel-config.txt" || true

step "5/6 build"
rm -f out/arch/arm64/boot/Image.gz-dtb
set +e
make O=out -j"$JOBS" 2>&1 | tee "$OUT/build.log" | grep -E "error:|Error [0-9]|undefined reference|Image.gz-dtb"
rc=${PIPESTATUS[0]}
set -e

step "6/6 result"
if [ "$rc" -eq 0 ] && [ -f out/arch/arm64/boot/Image.gz-dtb ]; then
    cp out/arch/arm64/boot/Image.gz-dtb "$OUT/"
    ls -l "$OUT/Image.gz-dtb"
    cp out/System.map "$OUT/" 2>/dev/null || true
    cp out/vmlinux "$OUT/" 2>/dev/null || true
    if [ -n "${INSTALL_MOD_PATH:-}" ]; then
        mkdir -p "$INSTALL_MOD_PATH"
        make O=out INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH="$(realpath "$INSTALL_MOD_PATH")" modules_install >/dev/null
        find "$INSTALL_MOD_PATH" -name '*.ko' | sed 's/^/  module: /'
    fi
    echo "BUILD OK"
else
    echo "BUILD FAILED (make rc=$rc), see $OUT/build.log"; exit 1
fi
