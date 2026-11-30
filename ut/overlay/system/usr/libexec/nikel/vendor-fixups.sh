#!/bin/sh
# nikel: idempotent fixes to the SHIFT6m 8.1 vendor in /userdata/shift-vendor (run before it is bound).
# 1) Speaker: nikel's AW8738 takes its input from MT6351 line-out (LOL), so the HAL's
#    ext_speaker_output path must also switch Speaker_Amp_Switch (which enables LOL).
# 2) Light HAL: SHIFT's service opens the ktd2037 notification-LED chip (not on nikel) and
#    exits, so the screen brightness never works. Point those paths at /dev/null.
V=/userdata/shift-vendor
X=$V/etc/audio_device.xml
if [ -f "$X" ] && ! grep -q 'nikel: LOL' "$X"; then
    [ -f /userdata/audio_device.xml.orig ] || cp "$X" /userdata/audio_device.xml.orig
    sed -i '/<path name="ext_speaker_output" value="turnon">/a\        <!-- nikel: LOL feeds AW8738 -->\n        <kctl name="Speaker_Amp_Switch" value="On" />' "$X"
    sed -i '/<path name="ext_speaker_output" value="turnoff">/{n;a\        <kctl name="Speaker_Amp_Switch" value="Off" />
}' "$X"
fi
L=$V/bin/hw/android.hardware.light@2.0-service-shift
if [ -f "$L" ] && grep -q ktd2037 "$L"; then
    [ -f /userdata/light-service-shift.orig ] || cp "$L" /userdata/light-service-shift.orig
    python3 - "$L" <<'PY'
import sys
p = sys.argv[1]; d = open(p, 'rb').read()
for n in (b'brightness', b'flash_mode', b'flash_period'):
    old = b'/sys/devices/soc/11007000.i2c/i2c-0/0-0030/ktd2037/' + n
    d = d.replace(old, b'/dev/null'.ljust(len(old), b'\0'))
open(p, 'wb').write(d)
PY
fi
M=$V/manifest.xml
R=$V/etc/init/android.hardware.media.omx@1.0-service.rc
# 3) Media OMX: SHIFT's omx@1.0-service needs API-27 libstagefright_omx/libmedia_omx that the
#    GSI does not ship. If the 8.1 libs (from SHIFT6M.SOS.2.1.L.20250221 OTA) are in
#    $V/lib/omx81, point the service at them; otherwise hide the HAL from the manifest so
#    clients (media-hub, telephony-service-handler) do not wait for IOmxStore forever.
if [ -f "$V/lib/omx81/libstagefright_omx.so" ] && [ -f "$R" ]; then
    grep -q 'LD_LIBRARY_PATH /vendor/lib/omx81' "$R" || \
        sed -i '/^service mediacodec /a\    setenv LD_LIBRARY_PATH /vendor/lib/omx81' "$R"
    if ! grep -q 'android.hardware.media.omx' "$M" && [ -f /userdata/vendor-manifest.xml.orig ]; then
        cp /userdata/vendor-manifest.xml.orig "$M"
    fi
elif [ -f "$M" ] && grep -q 'android.hardware.media.omx' "$M"; then
    [ -f /userdata/vendor-manifest.xml.orig ] || cp "$M" /userdata/vendor-manifest.xml.orig
    python3 - "$M" <<'PY2'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r'[ \t]*<hal format="hidl">\s*<name>android\.hardware\.media\.omx</name>.*?</hal>\n?', '', s, flags=re.S)
open(p, 'w').write(s)
PY2
fi
exit 0
