#!/bin/sh
# nikel screenless test: snapshot the kernel ring buffer to a persistent file.
#
# Why: /sys/fs/pstore/console-ramoops keeps only ~64 KB of the boot TAIL, and
# /var/log is a tmpfs that is wiped on reboot. The USB and GPU controller probes
# happen in the first seconds, so both are lost unless copied out while the
# system is alive. This writes to /home/phablet, which lives on /data.
#
# Does NOT clear the ring (no `dmesg -c`), so pstore keeps working.

OUT=/home/phablet/nikel-dmesg-early.log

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
    echo
    echo "--- GPU ---"
    cat /proc/mali/utilization 2>/dev/null || echo "(no /proc/mali)"
    ls -l /dev/mali0 2>/dev/null
    echo
    echo "--- framebuffer ---"
    cat /sys/class/graphics/fb0/virtual_size 2>/dev/null
    cat /sys/class/leds/lcd-backlight/brightness 2>/dev/null
} > "$OUT" 2>&1

chown 32011:32011 "$OUT" 2>/dev/null
chmod 644 "$OUT" 2>/dev/null
exit 0
