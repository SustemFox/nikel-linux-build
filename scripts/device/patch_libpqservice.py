#!/usr/bin/env python3
"""Patch libpqservice.so so it pulls in libxlog.so.

Why: the graphics stack on nikel is

    libGLES_mali -> libgpu_aux -> libdpframework -> libpqservice

and libpqservice references __xlog_buf_printf, which is *defined* by
libxlog.so but not listed in libpqservice's DT_NEEDED. On stock Android 7
something loaded libxlog globally; under libhybris nothing does, so the
linker dies with

    cannot locate symbol "__xlog_buf_printf" referenced by
    "/android/vendor/lib64/libpqservice.so"

Fix: the dynamic string table is completely full (no padding to extend into),
but it contains the SONAME string "libpqservice.so\\0" - exactly 16 bytes,
which is enough for "libxlog.so" plus NUL padding. Replace it in place and
turn the DT_SONAME entry into DT_NEEDED pointing at that offset.

The library is dlopen'd by soname from libdpframework, so losing its own
SONAME is harmless.

Usage (as root on the device):

    sudo python3 scripts/device/patch_libpqservice.py
    # or with explicit paths:
    sudo python3 scripts/device/patch_libpqservice.py <lib.so> [<backup>]

Result should be md5 0e7f572704b16856ceebe1dedc867626 for the stock nikel blob.
"""

import hashlib
import shutil
import struct
import sys

DEFAULT = "/var/lib/lxc/android/vendor/lib64/libpqservice.so"

DS_OFF, DS_SIZE = 0x20B0, 0x2A11   # .dynstr, from readelf -SW
DYN_OFF, DYN_SIZE = 0x1B820, 0x240  # .dynamic

DT_NEEDED = 1
DT_SONAME = 14

OLD = b"libpqservice.so\x00"        # 16 bytes, lives at dynstr+0x29fc
NEW = b"libxlog.so" + b"\x00" * 6   # 16 bytes, same length
SONAME_VAL = 0x29FC


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    backup = sys.argv[2] if len(sys.argv) > 2 else path + ".orig"

    with open(path, "rb") as f:
        data = bytearray(f.read())

    print(f"файл: {path} ({len(data)} байт)")

    # --- sanity: is this the blob we expect? ---
    abs_off = DS_OFF + SONAME_VAL
    if bytes(data[abs_off:abs_off + len(OLD)]) != OLD:
        found = bytes(data[abs_off:abs_off + 24])
        print(f"ОШИБКА: по смещению dynstr+0x{SONAME_VAL:x} ожидалось "
              f"{OLD!r}, а там {found!r}", file=sys.stderr)
        print("Похоже, файл уже пропатчен или это другая версия.", file=sys.stderr)
        return 1

    # --- find DT_SONAME ---
    soname_off = None
    for i in range(DYN_SIZE // 16):
        off = DYN_OFF + i * 16
        tag, val = struct.unpack("<QQ", data[off:off + 16])
        if tag == DT_SONAME:
            soname_off = off
            print(f"DT_SONAME найден в слоте {i}, offset 0x{val:x}")
            break

    if soname_off is None:
        print("ОШИБКА: DT_SONAME не найден", file=sys.stderr)
        return 1

    shutil.copy(path, backup)
    print(f"бэкап: {backup}")

    # --- replace the string ---
    data[abs_off:abs_off + len(NEW)] = NEW
    print(f"строка заменена: {OLD!r} -> {NEW!r}")

    # --- DT_SONAME -> DT_NEEDED ---
    data[soname_off:soname_off + 16] = struct.pack("<QQ", DT_NEEDED, SONAME_VAL)
    print(f"DT_SONAME -> DT_NEEDED(0x{SONAME_VAL:x})")

    with open(path, "wb") as f:
        f.write(bytes(data))

    md5 = hashlib.md5(bytes(data)).hexdigest()
    print(f"записано, md5 = {md5}")
    print("ожидалось для стокового блоба: 0e7f572704b16856ceebe1dedc867626")
    return 0


if __name__ == "__main__":
    sys.exit(main())
