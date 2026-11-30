#!/bin/sh
# nikel: bind the SHIFT6m Android 8.1 VNDK (extracted by shift-vendor/extract.sh
# to /userdata) over the empty vndk dirs of the Halium 9 GSI system image.
# The 8.1 vendor blobs (gralloc, hwcomposer, Mali, audio) link against these.
# Runs from nikel-vndk.service, before the Android container starts.
set -u
bind() {
    src=$1; dst=$2
    if [ ! -d "$src" ]; then echo "skip: $src missing"; return 0; fi
    if [ ! -d "$dst" ]; then echo "skip: no mount point $dst"; return 0; fi
    if mountpoint -q "$dst"; then echo "already mounted: $dst"; return 0; fi
    mount --bind "$src" "$dst" && echo "bound $src -> $dst"
}
bind /userdata/shift-vndk-sp/lib64 /android/system/lib64/vndk-sp-26
bind /userdata/shift-vndk-sp/lib   /android/system/lib/vndk-sp-26
bind /userdata/shift-vndk26/lib64  /android/system/lib64/vndk-26
bind /userdata/shift-vndk26/lib    /android/system/lib/vndk-26
exit 0
