#!/bin/sh
# nikel: start Android services that the container's init leaves stopped under
# Ubuntu Touch. Uses init's own service definitions (ctl.start), so the
# services run with the uid/gid/caps from the vendor .rc files.
#
#   android-services.sh hals   graphics HALs (+ MediaTek power HAL), stop spinning vendor services
#   android-services.sh wifi   WMT loader/launcher, then switch Wi-Fi on
#
# Settings: /etc/default/nikel-android-services
set -u
NIKEL_GRAPHICS_HALS="configstore-hal-1-0 gralloc-2-0 hwcomposer-2-1 pq-2-0"
NIKEL_POWER_HAL=1            # power-hal-1-1 (vendor.mediatek.hardware.power@1.1)
NIKEL_WIFI=1
# vendor services that only spin (no TEE/fingerprint on nikel): stopped after the HALs.
# pq-2-0 must run: without it the composer asks init for IPictureQuality ~230 times a second.
NIKEL_STOP_SERVICES="teei_daemon fps_hal ipsec_mon keymaster-3-0 wifi_hal_legacy"
[ -f /etc/default/nikel-android-services ] && . /etc/default/nikel-android-services

aprop()  { lxc-attach -n android -- /system/bin/getprop "$@" 2>/dev/null; }
asetp()  { lxc-attach -n android -- /system/bin/setprop "$@"; }
wait_path() {   # path seconds
    i=0; while [ ! -e "$1" ]; do
        i=$((i + 1)); [ "$i" -gt $(($2 * 5)) ] && return 1; sleep 0.2
    done
}
wait_android() {
    i=0; while [ -z "$(aprop ro.build.version.sdk)" ]; do
        i=$((i + 1)); [ "$i" -gt 120 ] && { echo "android container not answering"; return 1; }
        sleep 1
    done
}
start_svc() {
    st=$(aprop "init.svc.$1")
    if [ "$st" = running ]; then echo "$1: already running"; return 0; fi
    echo "$1: ctl.start (state '${st:-undefined}')"
    asetp ctl.start "$1"
}

do_hals() {
    for s in $NIKEL_GRAPHICS_HALS; do start_svc "$s"; done
    [ "$NIKEL_POWER_HAL" = 1 ] && start_svc power-hal-1-1
    for s in $NIKEL_STOP_SERVICES; do echo "$s: ctl.stop"; asetp ctl.stop "$s"; done
    sleep 2
    for s in $NIKEL_GRAPHICS_HALS power-hal-1-1; do echo "$s: $(aprop init.svc.$s)"; done
}

do_wifi() {
    [ "$NIKEL_WIFI" = 1 ] || { echo "wifi disabled in /etc/default/nikel-android-services"; return 0; }
    if [ ! -e /dev/stpwmt ]; then
        start_svc wmt_loader
        wait_path /dev/stpwmt 20 || echo "WARN: /dev/stpwmt did not appear"
        sleep 5        # wmt_loader needs a moment before the launcher (tested by hand)
    fi
    start_svc wmt_launcher
    wait_path /dev/wmtWifi 30 || { echo "ERROR: /dev/wmtWifi did not appear"; return 1; }
    i=0
    while [ ! -e /sys/class/net/wlan0 ]; do
        echo 1 > /dev/wmtWifi 2>/dev/null || true
        i=$((i + 1)); [ "$i" -gt 15 ] && { echo "ERROR: wlan0 did not appear"; return 1; }
        sleep 2
    done
    asetp wifi.interface wlan0 || true
    echo "wlan0 is up"
    restart_indicator
}

# lomiri-indicator-network does not notice a wlan0 that appears after it
# started (no Wi-Fi list until it is restarted). Normally nikel-wifi.service
# runs before lightdm; if a session is already up (late wlan0, manual restart
# of the unit), restart the indicator in every running user manager.
restart_indicator() {
    for d in /run/user/*; do
        [ -d "$d" ] || continue
        u=$(id -nu "${d##*/}" 2>/dev/null) || continue
        if systemctl --user -M "$u@" is-active --quiet lomiri-indicator-network.service 2>/dev/null; then
            echo "restarting lomiri-indicator-network for $u"
            systemctl --user -M "$u@" restart lomiri-indicator-network.service || true
        fi
    done
}

wait_android || exit 1
case "${1:-}" in
    hals) do_hals ;;
    wifi) do_wifi ;;
    *) echo "usage: $0 hals|wifi"; exit 2 ;;
esac
