#!/bin/sh
# Install the apt -> Libertine wrapper. Run as root at build or first boot.
#
# The rootfs of Ubuntu Touch is read-only by design: /etc/system-image/
# writable-paths lists 65 bind mounts and does not list "/", because the system
# image is meant to be replaceable wholesale by an OTA. So plain
# "apt install <pkg>" has nowhere to write - and it does not even fail, it
# prints a normal plan and silently does nothing.
#
# This installs a wrapper that translates package operations into Libertine
# calls on the noble container, which lives on /userdata:
#
#   apt install <pkg>   -> libertine-container-manager install-package
#   apt remove  <pkg>   -> libertine-container-manager remove-package
#   apt update/upgrade  -> libertine-container-manager update
#   everything else     -> real /usr/bin/apt (read-only queries are fine)
#
# It has to live in /etc/writable (the only rw place early in the boot, itself
# a bind mount of /userdata/system-data/etc/writable) and be reached through a
# symlink in /usr/local/bin, which comes before /usr/bin in PATH.
#
# Result is not a fully transparent "sudo apt install": installed binaries are
# NOT on the host PATH, you run them with
#     libertine-launch -i noble <command>
# or from the app grid. Everything else behaves like apt.

set -e
DIR=/etc/writable/bin
mkdir -p "$DIR"
cp "$(dirname "$0")/apt" "$DIR/apt"
chmod 755 "$DIR/apt"

# /usr/local/bin precedes /usr/bin in PATH, so these win over the real apt.
mount -o remount,rw / 2>/dev/null || true
ln -sf "$DIR/apt" /usr/local/bin/apt
ln -sf "$DIR/apt" /usr/local/bin/apt-get
mount -o remount,ro / 2>/dev/null || true

echo "apt wrapper installed; 'apt install <pkg>' now targets the Libertine container"
