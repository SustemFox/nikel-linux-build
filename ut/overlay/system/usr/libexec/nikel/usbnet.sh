#!/bin/sh
# nikel test helper: force USB RNDIS + SSH so the phone is reachable without a screen.
# IP 10.15.19.82/24 on the phone, PC side: set 10.15.19.100/24 if DHCP does not come up.
A=/sys/class/android_usb/android0
if [ -d "$A" ]; then
  echo 0 > $A/enable
  echo 18D1 > $A/idVendor; echo D001 > $A/idProduct
  echo rndis > $A/functions
  echo 1 > $A/enable
fi
for i in $(seq 1 20); do
  for n in rndis0 usb0; do
    if ip link show $n >/dev/null 2>&1; then
      ip addr add 10.15.19.82/24 dev $n 2>/dev/null; ip link set $n up
      command -v dnsmasq >/dev/null && dnsmasq -i $n -z --dhcp-range=10.15.19.100,10.15.19.120,1h --port=0 2>/dev/null
      echo "nikel-usbnet: $n up" > /dev/kmsg
      exit 0
    fi
  done
  sleep 1
done
echo "nikel-usbnet: no rndis0/usb0" > /dev/kmsg
