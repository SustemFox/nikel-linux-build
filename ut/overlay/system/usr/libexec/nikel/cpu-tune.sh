#!/bin/sh
# nikel: runtime CPU tuning for Ubuntu Touch (no Android perfservice here).
# Settings: /etc/default/nikel-cpu-tune (NIKEL_CPU_TUNE=0 turns it all off).
set -u
NIKEL_CPU_TUNE=1
# MTK exposes one interactive sysfs directory, but its tunables have been
# observed returning different values between reads. Pin writes and readbacks
# to each online CPU to test/update the active CPU clusters independently.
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

w() { [ -w "$2" ] && { printf '%s\n' "$1" > "$2" 2>/dev/null && echo "$2 = $1" || echo "failed: $2"; }; }

write_interactive() {
    value=$1
    path=$2
    [ -w "$path" ] || return 0

    if ! command -v taskset >/dev/null 2>&1; then
        echo "warning: taskset unavailable; writing $path once (per-cluster update not guaranteed)"
        w "$value" "$path"
        return 0
    fi

    found=0
    for cpu_path in /sys/devices/system/cpu/cpu[0-9]*; do
        [ -d "$cpu_path" ] || continue
        cpu=${cpu_path##*cpu}
        case "$cpu" in ''|*[!0-9]*) continue ;; esac
        if [ "$cpu" -ne 0 ]; then
            [ "$(cat "$cpu_path/online" 2>/dev/null)" = 1 ] || continue
        fi
        found=1
        if taskset -c "$cpu" sh -c 'printf "%s\n" "$1" > "$2"' sh "$value" "$path"; then
            actual=$(taskset -c "$cpu" sh -c 'cat "$1"' sh "$path" 2>/dev/null)
            if [ "$actual" = "$value" ]; then
                echo "$path = $value (cpu$cpu, verified)"
            else
                echo "warning: $path readback on cpu$cpu: '$actual' (expected '$value')"
            fi
        else
            echo "failed: $path (cpu$cpu)"
        fi
    done

    if [ "$found" -eq 0 ]; then
        echo "warning: no online CPUs found; writing $path once"
        w "$value" "$path"
    fi
}

G=/sys/devices/system/cpu/cpufreq/interactive
if [ -d "$G" ]; then
    write_interactive "$IA_HISPEED_FREQ"        "$G/hispeed_freq"
    write_interactive "$IA_GO_HISPEED_LOAD"     "$G/go_hispeed_load"
    write_interactive "$IA_ABOVE_HISPEED_DELAY" "$G/above_hispeed_delay"
    write_interactive "$IA_TARGET_LOADS"        "$G/target_loads"
    write_interactive "$IA_MIN_SAMPLE_TIME"     "$G/min_sample_time"
    write_interactive "$IA_TIMER_RATE"          "$G/timer_rate"
fi

if [ "$PPM_FALLBACK" = 1 ] && [ -d /proc/ppm ]; then
    w "5 0" /proc/ppm/policy_status                    # PPM DLPT policy off
    w 3     /proc/ppm/policy/hica_power_state          # 4L_LL
    w 0     /proc/ppm/policy/hica_is_limit_big_freq
fi
exit 0
