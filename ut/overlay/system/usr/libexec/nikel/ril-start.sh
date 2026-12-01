#!/bin/sh
# Stock MIUI /system carried the MTK telephony props and started the RIL
# chain from its own init scripts; the generic Halium system image does not.
# Without ro.boot.opt_md1_support gsm0710muxd falls back to /dev/ttyUSB1 and
# exits, mtkrild never gets /dev/radio/pttycmd*, and ofono sees no modem.
# Values match MT6797 ULWCTG builds (md1 postfix 1_ulwctg_n, ECCCI C2K).
P=""
for i in $(seq 1 60); do
    P=$(lxc-info -n android -p -H 2>/dev/null)
    [ -n "$P" ] && [ -S /proc/$P/root/dev/socket/property_service ] && break
    sleep 1
done
[ -n "$P" ] || exit 1
E="nsenter -t $P -m -u -i -n -p --"
gp() { $E /system/bin/getprop "$1"; }
sp() { [ -z "$(gp "$1")" ] && $E /system/bin/setprop "$1" "$2"; }

sp ro.boot.opt_using_default 1
sp ro.boot.opt_md1_support 12
sp ro.boot.opt_md3_support 2
sp ro.boot.opt_c2k_lte_mode 2
sp ro.boot.opt_c2k_support 1
sp ro.boot.opt_eccci_c2k 1
sp ro.boot.opt_lte_support 1
sp ro.boot.opt_irat_support 1
sp ro.mtk_protocol1_rat_config C/Lf/Lt/W/T/G
sp ro.mtk_c2k_support 1
sp ro.mtk_lte_support 1
sp ro.mtk_enable_md1 1
sp ro.mtk_enable_md3 1

# RIL needs NVRAM restored first (nikel-nvdata + nvram_daemon).
# The wait for /dev/radio/pttycmd1 takes ~20 s; it used to run in the foreground
# and blocked nikel-ril.service (Before=ofono.service), delaying
# graphical.target by ~30 s. ofono retries the modem on its own, so the whole
# modem-start chain runs in the background now.
(
    for i in $(seq 1 90); do
        [ "$(gp service.nvram_init)" = "Ready" ] && break
        sleep 1
    done
    $E /system/bin/setprop ctl.start gsm0710muxd
    for i in $(seq 1 20); do
        [ -e /proc/$P/root/dev/radio/pttycmd1 ] && break
        sleep 1
    done
    $E /system/bin/setprop ril.mtk 1
    $E /system/bin/setprop ril.rilproxy 1
) >/var/log/nikel-ril-bg.log 2>&1 &
exit 0
