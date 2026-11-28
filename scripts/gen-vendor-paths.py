#!/usr/bin/env python3
"""
Генерирует единый файл с -I путями ко всем vendor-заголовкам дерева MediaTek.

Проблема: ALPS-дерево (3.18) собиралось с ручным -I в каждом Makefile, и
часть заголовков нигде не прописана. Добавлять -I поштучно в сотни
Makefile'ов нереально. Но все эти заголовки лежат в известных каталогах
дерева - достаточно перечислить их в одном файле и подключить его
в корневом Makefile.

Скрипт:
  * обходит дерево, находит все каталоги с .h (кроме gpu_mali, где
    одноимённые заголовки вариантов выбираются через -I)
  * пишет <out> вида:  KBUILD_CFLAGS += -I<путь>
  * дописывает в корневой Makefile: -include $(srctree)/<out>

Запуск: gen-vendor-paths.py <корень дерева> [путь out.mk]
"""
import os, re, sys

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
out_rel = sys.argv[2] if len(sys.argv) > 2 else "vendor-paths.mk"
os.chdir(root)

# Область: только vendor-каталоги MediaTek. Если включить всё дерево,
# одноимённые заголовки (base.h в drivers/base и drivers/pnp, common.h,
# config.h и т.п.) начнут конфликтовать по порядку -I, и компиляция
# пойдёт не по тем файлам. Это уже ломало сборку.
INCLUDE_ROOTS = (
    "drivers/misc/mediatek",
    "drivers/mmc/host/mediatek",
    "drivers/input/touchscreen/mediatek",
    "drivers/input/fingerprint",
    "drivers/spi/mediatek",
    "drivers/pinctrl/mediatek",
    "drivers/watchdog/mediatek",
    "drivers/uart/mediatek",
    "drivers/mtd/mediatek",
    "drivers/thermal/mediatek",
    "drivers/memory/mediatek",
    "drivers/usb/2701_xhci",
    "drivers/char/mediatek",
    "drivers/i2c/busses",
    "drivers/video/mediatek",
)
# gpu_mali: одноимённые заголовки вариантов выбираются через -I
SKIP = (
    "drivers/misc/mediatek/gpu/gpu_mali",
    "drivers/misc/mediatek/gpu/gpu_mali/mali-EAC",
    "drivers/misc/mediatek/connectivity/wlan/gen3/os/linux/include",
)

# корневые Makefile'ы ядра - туда добавляем -include
TOP_MAKEFILES = ["Makefile"]

def norm(p):
    while p.startswith("./"):
        p = p[2:]
    return os.path.normpath(p)

dirs = []
for dirpath, dirnames, filenames in os.walk("."):
    d = norm(dirpath)
    if any(d == s or d.startswith(s + "/") for s in SKIP):
        dirnames[:] = []
        continue
    # на корне спускаемся внутрь; дальше режем не-vendor каталоги.
    # Промежуточные каталоги (drivers, drivers/misc, ...) резать нельзя -
    # иначе срежется всё поддерево.
    if d != "." and not (any(r == d or d.startswith(r + "/") for r in INCLUDE_ROOTS)
                        or any(r.startswith(d + "/") for r in INCLUDE_ROOTS)):
        dirnames[:] = []
        continue
    if not any(fn.endswith(".h") for fn in filenames):
        continue
    dirs.append(d)

dirs.sort(key=lambda p: (p.count("/"), p))

out_path = out_rel
with open(out_path, "w") as f:
    f.write("# Сгенерировано scripts/gen-vendor-paths.py - не редактировать руками.\n")
    f.write("# Пути ко всем vendor-заголовкам дерева MediaTek (ALPS 3.18).\n")
    f.write("# Нужны, потому что -I в исходных Makefile'ах неполные.\n")
    for d in dirs:
        # путь должен быть абсолютным: KBUILD_CFLAGS применяется в каталоге
        # компиляции, и относительный -I резолвился бы не туда
        f.write("KBUILD_CFLAGS += -I$(srctree)/%s\n" % d)

print("Каталогов с заголовками: %d -> %s" % (len(dirs), out_path))

# подключаем файл в корневые Makefile'ы
inc_line = "-include $(srctree)/%s\n" % out_rel
for mk in TOP_MAKEFILES:
    if not os.path.isfile(mk):
        continue
    txt = open(mk, errors="replace").read()
    if out_rel in txt:
        print("%s: уже подключён" % mk)
        continue
    # вставляем после строки "KBUILD_CFLAGS += ..." в начале файла
    m = re.search(r'^KBUILD_CFLAGS\s*\+?=.*$', txt, re.M)
    if m:
        pos = m.end()
        out = txt[:pos] + "\n\n# vendor-заголовки MediaTek (пути сгенерированы)\n" + inc_line + txt[pos:]
    else:
        # вставляем в самое начало - переменная должна быть определена до использования
        out = "# vendor-заголовки MediaTek (пути сгенерированы)\n" + inc_line + txt
    open(mk, "w", errors="replace").write(out)
    print("%s: подключён" % mk)
