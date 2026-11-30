#!/bin/sh
# nikel: runtime CPU tuning for Ubuntu Touch (no Android perfservice here).
# Settings: /etc/default/nikel-cpu-tune (NIKEL_CPU_TUNE=0 turns it all off).
set -u
NIKEL_CPU_TUNE=1
# interactive governor (one global set of tunables for all three clusters).
# Stock: hispeed 1846000, go_hispeed_load 99, min_sample_time 80000, target_loads 90
# -> the L cluster bounced 1846 <-> 325 MHz every 100 ms.
IA_HISPEED_FREQ=1274000
IA_GO_HISPEED_LOAD=85
IA_ABOVE_HISPEED_DELAY="20000 1274000:40000"
IA_TARGET_LOADS="75 1274000:85 1625000:95"
IA_MIN_SAMPLE_TIME=60000
IA_TIMER_RATE=20000
# Same defaults the patched kernel (patches/halium/0007) already has; written
# again so an older boot.img behaves the same with this rootfs.
PPM_FALLBACK=1
[ -f /etc/default/nikel-cpu-tune ] && . /etc/default/nikel-cpu-tune
[ "$NIKEL_CPU_TUNE" = 1 ] || exit 0

w() { [ -w "$2" ] && { echo "$1" > "$2" 2>/dev/null && echo "$2 = $1" || echo "failed: $2"; }; }

G=/sys/devices/system/cpu/cpufreq/interactive
if [ -d "$G" ]; then
    w "$IA_HISPEED_FREQ"        $G/hispeed_freq
    w "$IA_GO_HISPEED_LOAD"     $G/go_hispeed_load
    w "$IA_ABOVE_HISPEED_DELAY" $G/above_hispeed_delay
    w "$IA_TARGET_LOADS"        $G/target_loads
    w "$IA_MIN_SAMPLE_TIME"     $G/min_sample_time
    w "$IA_TIMER_RATE"          $G/timer_rate
fi

if [ "$PPM_FALLBACK" = 1 ] && [ -d /proc/ppm ]; then
    w "5 0" /proc/ppm/policy_status                    # PPM DLPT policy off
    w 3     /proc/ppm/policy/hica_power_state          # 4L_LL
    w 0     /proc/ppm/policy/hica_is_limit_big_freq
fi
exit 0
