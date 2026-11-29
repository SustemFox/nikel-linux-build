#!/bin/sh
# nikel test fallback: usb-moded is the normal owner of USB modes. Only if after ~60 s
# no rndis0/usb0 exists do we force RNDIS ourselves, keeping ffs (adb) when possible.
# Phone IP 10.15.19.82/24; PC side: 10.15.19.100/24 if DHCP does not come up.
A=/sys/class/android_usb/android0
up() { for n in rndis0 usb0; do ip link show $n >/dev/null 2>&1 && { echo $n; return 0; }; done; return 1; }
for i in $(seq 1 60); do N=$(up) && break; sleep 1; done
if [ -z "$N" ] && [ -d "$A" ]; then
  echo "nikel-usbnet: usb-moded gave no rndis ($(cat $A/functions)), forcing" > /dev/kmsg
  echo 0 > $A/enable
  echo rndis,ffs > $A/functions 2>/dev/null || echo rndis > $A/functions
  echo 1 > $A/enable || { echo 0 > $A/enable; echo rndis > $A/functions; echo 1 > $A/enable; }
  for i in $(seq 1 20); do N=$(up) && break; sleep 1; done
fi
[ -n "$N" ] || { echo "nikel-usbnet: no rndis0/usb0" > /dev/kmsg; exit 0; }
ip -4 addr show $N | grep -q inet || ip addr add 10.15.19.82/24 dev $N
ip link set $N up
echo "nikel-usbnet: $N up, functions=$(cat $A/functions 2>/dev/null)" > /dev/kmsg
