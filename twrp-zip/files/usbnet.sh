#!/bin/sh
# nikel screenless test: keep USB RNDIS + SSH alive without a screen.
#
# usb-moded owns USB modes on Ubuntu Touch. We set mode=developer_mode
# (95-nikel.ini) which gives rndis + 10.15.19.82 + udhcpd + usb-moded-ssh
# (sshd on 8022). This script is the safety net: if usb-moded fails again
# (it did: "mtp gadget driver failed to initialize"), or if it later resets
# the gadget and drops our netdev, we re-assert RNDIS ourselves and run
# dhcpd so the PC still gets an address.
#
# Phone: 10.15.19.82/24 on rndis0|usb0, DHCP pool 10.15.19.100-254.
# PC: if DHCP does not come up, set static 10.15.19.100/24 on the new adapter.
# SSH: 10.15.19.82 port 22 (ssh.service) and 8022 (usb-moded-ssh).
A=/sys/class/android_usb/android0
LOG=/var/log/nikel-usb.log
IP=10.15.19.82
MISSES_BEFORE_FORCE=3

log() {
    msg="$(date -u +%H:%M:%S) nikel-usbnet: $*"
    echo "$msg" >> "$LOG" 2>/dev/null
    echo "nikel-usbnet: $*" > /dev/kmsg 2>/dev/null
}

up() { for n in rndis0 usb0; do ip link show $n >/dev/null 2>&1 && { echo $n; return 0; }; done; return 1; }

force() {
    # enable=0 -> functions -> enable=1. Keep ffs (adb) when the gadget accepts
    # it, so a failed RNDIS does not also cost us the only other channel.
    echo 0 > $A/enable 2>/dev/null
    if ! echo rndis,ffs > $A/functions 2>/dev/null; then
        echo rndis > $A/functions 2>/dev/null
    fi
    echo 1 > $A/enable 2>/dev/null
    log "forced functions=$(cat $A/functions 2>/dev/null)"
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
        echo "idVendor:  $(cat $A/idVendor 2>/dev/null)  idProduct: $(cat $A/idProduct 2>/dev/null)"
        echo "--- /sys/class/net ---"; ls /sys/class/net
        echo "--- ip addr ---"; ip addr
        echo "--- ip route ---"; ip route
        echo "--- udc ---"; ls /sys/class/udc 2>/dev/null
        echo "--- usb-moded state ---"; cat /run/usb-moded/* 2>/dev/null | head -20
        echo "--- sshd listening ---"; ss -ltnp 2>/dev/null | grep -E ':22|:8022'
        echo "--- dmesg usb ---"; dmesg | grep -iE "usb|rndis|gadget|udc|musb|xhci" | tail -80
    } > /var/log/nikel-state.log 2>&1
}

log "start, functions=$(cat $A/functions 2>/dev/null) enable=$(cat $A/enable 2>/dev/null)"

# 1. give usb-moded ~30 s to bring RNDIS up by itself (developer_mode should)
for i in $(seq 1 30); do N=$(up) && break; sleep 1; done
if [ -n "$N" ]; then
    log "usb-moded brought up $N by itself"
fi

# 2. supervise
misses=0
last_state=""
while :; do
    N=$(up)
    if [ -n "$N" ]; then
        misses=0
        ip -4 addr show "$N" 2>/dev/null | grep -q "inet $IP/" || ip addr add $IP/24 dev "$N" 2>/dev/null
        ip link set "$N" up 2>/dev/null
        start_dhcpd "$N"
        cur="$N $(cat $A/functions 2>/dev/null)"
        if [ "$cur" != "$last_state" ]; then
            log "ok: $cur"
            dump_state
            last_state="$cur"
        fi
    else
        misses=$((misses + 1))
        if [ "$misses" -ge "$MISSES_BEFORE_FORCE" ]; then
            log "no netdev for ${misses} checks (functions=$(cat $A/functions 2>/dev/null)), re-forcing"
            force
            misses=0
            sleep 8
        fi
    fi
    sleep 15
done
