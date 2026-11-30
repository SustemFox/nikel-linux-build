#!/bin/sh
# Mount MTK NVRAM partitions where the vendor init expects them.
O=noatime,nosuid,nodev,noauto_da_alloc,barrier=1
m() { # partlabel mountpoint extra-opts
    d=/dev/disk/by-partlabel/$1
    [ -e "$d" ] || { echo "nvdata: $1 missing"; return 0; }
    mountpoint -q "$2" && return 0
    mkdir -p "$2" 2>/dev/null
    mount -t ext4 -o "$O$3" "$d" "$2" || echo "nvdata: mount $1 failed"
}
m nvcfg    /android/vendor/nvcfg     ,commit=1,nodelalloc
m nvdata   /android/vendor/nvdata    ,discard
m protect1 /android/vendor/protect_f ,commit=1,nodelalloc
m protect2 /android/vendor/protect_s ,commit=1,nodelalloc

# nvram_daemon (vendor 8.1, static fs_mgr) copies the vendor fstab into
# /vendor/nvdata and parses it back; with the full fstab.mt6797 that parse fails
# ("Error updating for slotselect" -> exit 1, service.nvram_init never Ready).
# A fstab with only the NVRAM partitions parses fine, so bind that over it.
F=/android/vendor/etc/fstab.mt6797
if [ -f "$F" ] && ! mountpoint -q "$F"; then
    grep -E 'by-name/(nvcfg|nvdata|protect1|protect2|nvram|proinfo)[[:space:]]' "$F" > /run/nikel-fstab.nvram
    [ -s /run/nikel-fstab.nvram ] && mount --bind /run/nikel-fstab.nvram "$F"
fi

# bluebinder needs /var/lib/bluetooth/board-address, otherwise hci0 comes up
# with a placeholder address. MTK keeps it in nvdata (first 6 bytes of BT_Addr).
A=/android/vendor/nvdata/APCFG/APRDEB/BT_Addr
if [ -f "$A" ]; then
    addr=$(od -An -tx1 -N6 "$A" | tr -s ' ' | sed 's/^ //; s/ /:/g' | tr a-f A-F)
    case "$addr" in ??:??:??:??:??:??)
        [ "$addr" != "00:00:00:00:00:00" ] && mkdir -p /var/lib/bluetooth && echo "$addr" > /var/lib/bluetooth/board-address ;;
    esac
fi
exit 0
