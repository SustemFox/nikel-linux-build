#!/bin/sh
# nikel screenless test: snapshot the kernel log early, into a file.
#
# Why: /sys/fs/pstore/console-ramoops is only ~64 KB and holds the TAIL of the
# last boot. On the failed boot the earliest entry was already at t=8.3 s, so
# the USB controller probe (which runs in the first seconds) was never captured.
# This unit runs as early as the rootfs is writable and dumps the full ring
# buffer to /var/log/nikel-dmesg-early.log, which survives because it lives on
# /data/ubuntu.img.
#
# Deliberately does NOT clear the ring (no `dmesg -c`): pstore must keep working.

OUT=/var/log/nikel-dmesg-early.log

{
    echo "=== nikel early log $(date -u 2>/dev/null) ==="
    echo "--- /proc/cmdline ---"
    cat /proc/cmdline 2>/dev/null
    echo
    echo "--- dmesg (full ring) ---"
    dmesg 2>/dev/null
    echo
    echo "--- /sys/class/udc ---"
    ls /sys/class/udc 2>/dev/null || echo "(empty or missing)"
    echo
    echo "--- /sys/class/android_usb/android0/functions ---"
    cat /sys/class/android_usb/android0/functions 2>/dev/null || echo "(missing)"
    echo
    echo "--- /sys/class/net ---"
    ls /sys/class/net 2>/dev/null
} > "$OUT" 2>&1

exit 0
