#!/bin/sh
# nikel screenless: bring up USB networking so the PC can reach sshd.
#
# Findings from the 11:24 boot (nikel-usb.log, nikel-state.log):
#   - /sys/class/udc already lists "musb-hdrc": the MUSB/SSUSB gadget
#     controller is up and android_usb binds. The kernel side is fine.
#   - functions=rndis,ffs with enable=1 produced NO rndis0/usb0.
#   - the host did enumerate something: USB\VID_0BB4&PID_0001 with
#     compatible IDs USB\Class_02&SubClass_06&Prot_00, i.e. CDC-ECM.
#     Windows has no built-in ECM driver, so the device sat at code 28
#     ("no driver installed") and never became a network adapter.
#
# Why ECM: rndis_function_bind_config() only rewrites the descriptors to the
# RNDIS/Wireless class when the per-function "wceis" flag is set; the default
# is 0, which leaves the CDC-ECM-ish defaults in place. Setting wceis=1 makes
# the IAD/interface 0xE0/0x01/0x03, which Windows auto-detects as
# "Remote NDIS Compatible Device" and installs on its own.
#
# Also dropped: ffs (adb). adbd never starts on this port, so putting ffs in
# the function list only risks failing the whole bind. RNDIS is what we need.
A=/sys/class/android_usb/android0
WCEIS=/sys/class/android_usb/f_rndis/wceis
LOG=/var/log/nikel-usb.log
IP=10.15.19.82

log() {
    msg="$(date -u +%H:%M:%S) nikel-usbnet: $*"
    echo "$msg" >> "$LOG" 2>/dev/null
    echo "nikel-usbnet: $*" > /dev/kmsg 2>/dev/null
}

up() { for n in rndis0 usb0; do ip link show $n >/dev/null 2>&1 && { echo $n; return 0; }; done; return 1; }

find_wceis() {
    # be tolerant about where the function device landed
    for p in /sys/class/android_usb/f_rndis/wceis \
             /sys/class/android_usb/android0/f_rndis/wceis \
             /sys/devices/virtual/android_usb/f_rndis/wceis; do
        [ -e "$p" ] && { echo "$p"; return 0; }
    done
    return 1
}

force() {
    W=$(find_wceis)
    if [ -n "$W" ]; then
        echo 0 > $A/enable 2>/dev/null
        echo "" > $A/functions 2>/dev/null
        # wceis must be set before the bind, the descriptors are built there
        echo 1 > "$W" 2>/dev/null
        log "wceis=$W set to $(cat "$W" 2>/dev/null)"
    else
        log "WARNING: wceis attribute not found, gadget will stay CDC-ECM"
    fi
    echo 0 > $A/enable 2>/dev/null
    echo rndis > $A/functions 2>/dev/null
    echo 1 > $A/enable 2>/dev/null
    log "forced functions=$(cat $A/functions 2>/dev/null) enable=$(cat $A/enable 2>/dev/null)"
}

start_dhcpd() {
    [ -x /usr/sbin/dhcpd ] || return 0
    [ -f /etc/hybris-usb/dhcpd.conf ] || return 0
    pidof dhcpd >/dev/null 2>&1 && return 0
    mkdir -p /run/hybris-usb
    touch /run/hybris-usb/dhcpd4.leases
    /usr/sbin/dhcpd -4 -q -cf /etc/hybris-usb/dhcpd.conf \
        -pf /run/hybris-usb/dhcpd4.pid \
        -lf /run/hybris-usb/dhcpd4.leases "$1" >> "$LOG" 2>&1
    log "dhcpd on $1: $(pidof dhcpd >/dev/null 2>&1 && echo running || echo FAILED)"
}

dump_state() {
    {
        echo "=== $(date -u) ==="
        echo "functions: $(cat $A/functions 2>/dev/null)"
        echo "enable:    $(cat $A/enable 2>/dev/null)"
        echo "wceis:     $(cat /sys/class/android_usb/f_rndis/wceis 2>/dev/null)"
        echo "--- /sys/class/udc ---"; ls /sys/class/udc 2>/dev/null
        echo "--- /sys/class/net ---"; ls /sys/class/net
        echo "--- ip addr rndis0/usb0 ---"; ip addr show rndis0 2>/dev/null; ip addr show usb0 2>/dev/null
        echo "--- dmesg usb ---"; dmesg | grep -iE "usb|rndis|gadget|udc|musb" | tail -60
    } > /var/log/nikel-state.log 2>&1
}

log "start, functions=$(cat $A/functions 2>/dev/null) enable=$(cat $A/enable 2>/dev/null)"

# usb-moded gets a short window, then we take over
for i in $(seq 1 20); do N=$(up) && break; sleep 1; done
[ -n "$N" ] && log "usb-moded brought up $N by itself"
[ -z "$N" ] && force

misses=0
last=""
while :; do
    N=$(up)
    if [ -n "$N" ]; then
        misses=0
        ip -4 addr show "$N" 2>/dev/null | grep -q "inet $IP/" || ip addr add $IP/24 dev "$N" 2>/dev/null
        ip link set "$N" up 2>/dev/null
        start_dhcpd "$N"
        cur="$N $(cat $A/functions 2>/dev/null)"
        if [ "$cur" != "$last" ]; then
            log "ok: $cur"
            dump_state
            last="$cur"
        fi
    else
        misses=$((misses + 1))
        if [ "$misses" -ge 3 ]; then
            force
            dump_state
            misses=0
            sleep 8
        fi
    fi
    sleep 15
done
