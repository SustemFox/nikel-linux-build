#!/usr/bin/env python3
"""
Генерирует общий файл с -I путями к vendor-заголовкам дерева MediaTek 3.18.

Зачем: ALPS-дерево собиралось системой mk, которая передавала сотни -I.
В kernel- сборке их нет, и часть заголовков не резолвится.

Как безопасно: путь добавляется ТОЛЬКО если имя заголовка уникально во всём
vendor-дереве. Иначе есть риск, что общий -I подхватит не тот файл
(cmdq_core.h есть в cmdq/hv1 и cmdq/v2, aa_fsm.h - в wlan/gen2 и gen3,
bmt.h - в nand/v1 и v2, и т.д.). Такие случаи чинит точечный фиксер по логу.

Запуск: gen-vendor-paths.py <корень дерева> [out.mk]
"""
import os, sys, collections

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
out_rel = sys.argv[2] if len(sys.argv) > 2 else "vendor-paths.mk"
os.chdir(root)

ROOTS = (
    "drivers/misc/mediatek", "drivers/mmc/host/mediatek",
    "drivers/input/touchscreen/mediatek", "drivers/input/fingerprint",
    "drivers/spi/mediatek", "drivers/pinctrl/mediatek",
    "drivers/watchdog/mediatek", "drivers/uart/mediatek",
    "drivers/mtd/mediatek", "drivers/thermal/mediatek",
    "drivers/memory/mediatek", "drivers/usb/2701_xhci",
    "drivers/char/mediatek", "drivers/i2c/busses", "drivers/video/mediatek",
)
# каталоги с одноимёнными заголовками разных вариантов - исключаем целиком,
# их чинит точечный фиксер
SKIP = (
    "drivers/misc/mediatek/gpu/gpu_mali",
    "drivers/misc/mediatek/connectivity/wlan/gen2",
    "drivers/misc/mediatek/connectivity/wlan/gen3/common",
)

def norm(p):
    while p.startswith("./"):
        p = p[2:]
    return os.path.normpath(p)

def under(d, roots):
    return any(d == r or d.startswith(r + "/") for r in roots)

# 1) собрать все заголовки: имя -> каталоги
where = collections.defaultdict(set)
dir_hdrs = collections.defaultdict(set)
for r in ROOTS:
    if not os.path.isdir(r):
        continue
    for dp, dn, fn in os.walk(r):
        d = norm(dp)
        if any(d == s or d.startswith(s + "/") for s in SKIP):
            dn[:] = []
            continue
        for f in fn:
            if f.endswith(".h"):
                where[f].add(d)
                dir_hdrs[d].add(f)

# 2) каталог берём, только если ВСЕ его заголовки уникальны
good_dirs = set()
for d, hdrs in dir_hdrs.items():
    if all(len(where[h]) == 1 for h in hdrs):
        good_dirs.add(d)

# 3) писать
with open(out_rel, "w") as f:
    f.write("# Сгенерировано scripts/gen-vendor-paths.py - не редактировать руками.\n")
    f.write("# Пути к vendor-заголовкам MediaTek (ALPS 3.18), где имя заголовка\n")
    f.write("# уникально. Конфликтные имена чинит scripts/fix-from-build-log.py.\n")
    for d in sorted(good_dirs):
        f.write("KBUILD_CFLAGS += -I$(srctree)/%s\n" % d)

# 4) подключить в корневой Makefile
inc_line = "-include $(srctree)/%s\n" % out_rel
mk = "Makefile"
if os.path.isfile(mk):
    txt = open(mk, errors="replace").read()
    if out_rel not in txt:
        # Вставляем в САМОЕ НАЧАЛО файла: в корневом Makefile идёт
        # "KBUILD_CFLAGS += ... \" с продолжением, и вставка в середину
        # разрывает перенос -> "recipe commences before first target".
        marker = ("# vendor-заголовки MediaTek (пути сгенерированы)\n"
                  "# файл подключается первым, чтобы -I действовали везде\n")
        out = marker + inc_line + "\n" + txt
        open(mk, "w", errors="replace").write(out)
        print("Makefile: подключён %s (в начало)" % out_rel)

print("Каталогов всего: %d, без конфликтов имён: %d -> %s" % (len(dir_hdrs), len(good_dirs), out_rel))
