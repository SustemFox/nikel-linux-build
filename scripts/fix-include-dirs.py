#!/usr/bin/env python3
"""
Дерево MediaTek 3.18 собрано ALPS-ом, где -I задаются вручную в каждом
Makefile. Часть vendor-заголовков при этом не резолвится: <...> ищется
ТОЛЬКО по -I, а "..." сначала от каталога включающего файла.

Скрипт моделирует резолв gcc и добавляет НЕХВАТАЮЩИЕ -I в Makefile'ы.
Исходники не трогает - уже работающее не ломается.

Модель:
  * единица компиляции - только .c, реально попадающие в сборку (obj-*)
  * -I каталога D = subdir-ccflags-y всех предков D (распространяется на
    поддерево) + ccflags-y самого D
  * <x.h> ищется только по этому -I
  * "x.h" - сначала каталог файла с include, затем по этому -I
  * -I действует на всю единицу компиляции (вложенные заголовки тоже)
  * если include не резолвится - ищем каталоги с таким заголовком и
    добавляем -I этого каталога в Makefile того, где компилируется файл

Запуск: fix-include-dirs.py <корень дерева>
"""
import os, re, sys

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
os.chdir(root)

PLATFORM = "mt6797"
PROJECT = "nikel"
SKIP_DIRS = ("drivers/misc/mediatek/gpu/gpu_mali",)
STD_DIRS = ("include", "include/uapi", "include/generated",
            "include/generated/uapi", "arch/arm64/include",
            "arch/arm64/include/generated", "arch/arm64/include/uapi",
            "scripts/dtc/include")

INC_RE = re.compile(r'#include\s+([<"])([^>"\n]+)([>"])')
OBJ_RE = re.compile(r'^\s*obj-[^\s]*\s*\+?=\s*(.*)$', re.M)
COMP_RE = re.compile(r'^\s*([A-Za-z0-9_./-]+)\s*([:+?]?=)\s*(.*)$', re.M)

def norm(p):
    while p.startswith("./"):
        p = p[2:]
    return os.path.normpath(p)

def under(d, root):
    return d == root or d.startswith(root + os.sep)

def subs(s):
    s = s.replace('$(subst ",,$(CONFIG_MTK_PLATFORM))', PLATFORM)
    s = s.replace('$(CONFIG_MTK_PLATFORM)', PLATFORM)
    s = s.replace('$(MTK_PLATFORM)', PLATFORM)
    s = s.replace('$(CONFIG_ARCH_MTK_PROJECT)', PROJECT)
    s = s.replace('$(ARCH_MTK_PROJECT)', PROJECT)
    s = s.replace('$(srctree)', '.')
    return s.strip().strip('"')

def read(p):
    try:
        return open(p, errors="replace").read()
    except OSError:
        return ""

def logical_lines(txt):
    """Склеивает продолжения строк (\\ в конце) - без этого теряются -I."""
    out, buf = [], ""
    for line in txt.splitlines():
        s = line.rstrip()
        if s.endswith("\\"):
            buf += s[:-1] + " "
            continue
        out.append(buf + s)
        buf = ""
    if buf:
        out.append(buf)
    return out

# ---- 1) собираемые .c по obj-* из Makefile'ов ----
# Анализируем только vendor-часть: именно оттуда приходят реальные ошибки.
# Ядровые каталоги (fs/, kernel/, lib/, net/) не трогаем - там include
# резолвятся штатными -I ядра и модель даёт ложные срабатывания.
VENDOR_ROOTS = ("drivers/misc/mediatek", "drivers/mmc/host/mediatek",
                "drivers/input/touchscreen/mediatek", "drivers/input/fingerprint",
                "drivers/video/mediatek", "arch/arm64/boot/dts")

def is_vendor(d):
    return any(under(d, r) for r in VENDOR_ROOTS)

def vendor_ancestor(d):
    """d - предок какого-либо vendor-корня (drivers, drivers/misc, ...).
    В такие каталоги спускаться нужно, иначе обход срежет всё поддерево."""
    return any(r == d or r.startswith(d + os.sep) for r in VENDOR_ROOTS)

built = set()
makefiles = {}
for dirpath, dirnames, filenames in os.walk("."):
    d = norm(dirpath)
    if d != "." and any(under(d, s) for s in SKIP_DIRS):
        dirnames[:] = []
        continue
    if d != "." and not (is_vendor(d) or vendor_ancestor(d)):
        dirnames[:] = []
        continue
    if "Makefile" in filenames and is_vendor(d):
        makefiles[d] = read(os.path.join(dirpath, "Makefile"))

for d, txt in makefiles.items():
    # obj-$(CONFIG_X) += a.o b.o   и   obj-$(CONFIG_X)-y := a.o
    for m in OBJ_RE.finditer(txt):
        for o in re.findall(r'([A-Za-z0-9_./-]+\.o)\b', m.group(1)):
            built.add(norm(os.path.join(d, o[:-2] + ".c")))

# ---- 2) -I по каталогам ----
subdir_flags, own_flags = {}, {}
for d, txt in makefiles.items():
    sd, ow = set(), set()
    for line in logical_lines(txt):
        m = re.match(r'^(subdir-)?ccflags-y\s*\+?=\s*(.*)$', line.strip())
        if not m:
            continue
        paths = set()
        for im in re.finditer(r'-I(\S+)', m.group(2)):
            p = subs(im.group(1))
            if p and not p.startswith("$"):
                paths.add(norm(p))
        (sd if m.group(1) else ow).update(paths)
    subdir_flags[d] = sd
    own_flags[d] = ow

def ancestors(d):
    out, p = [], norm(d)
    while True:
        out.append(p)
        if p in (".", ""):
            break
        p = os.path.dirname(p)
    return out

def effective_i(d):
    res = set(STD_DIRS)
    for a in ancestors(d):
        res |= subdir_flags.get(a, set())
    res |= own_flags.get(norm(d), set())
    return res

# ---- 3) индекс каталогов с заголовками ----
hdr_dirs = {}
for dirpath, dirnames, filenames in os.walk("."):
    d = norm(dirpath)
    if any(under(d, s) for s in SKIP_DIRS):
        dirnames[:] = []
        continue
    if d != "." and not (is_vendor(d) or vendor_ancestor(d)
                        or under(d, "include") or under(d, "arch/arm64/boot/dts")):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith(".h"):
            hdr_dirs.setdefault(fn, []).append(d)

# ---- 4) include всех файлов ----
incs = {}
for dirpath, dirnames, filenames in os.walk("."):
    d = norm(dirpath)
    if any(under(d, s) for s in SKIP_DIRS):
        dirnames[:] = []
        continue
    if d != "." and not (is_vendor(d) or vendor_ancestor(d)):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith((".c", ".h")):
            p = norm(os.path.join(dirpath, fn))
            incs[p] = [(m.group(1), m.group(2)) for m in INC_RE.finditer(read(p))]

def resolve(op, name, from_file, idirs):
    if op == '"':
        c = norm(os.path.join(os.path.dirname(from_file), name))
        if os.path.isfile(c):
            return c
    for d in idirs:
        c = norm(os.path.join(d, name))
        if os.path.isfile(c):
            return c
    return None

# ---- 5) обход единиц компиляции (только реально собираемые .c) ----
bad = {}
for src in sorted(built):
    if not os.path.isfile(src):
        continue
    d = os.path.dirname(src)
    idirs = effective_i(d)
    seen, stack = set(), [src]
    while stack:
        f = stack.pop()
        if f in seen:
            continue
        seen.add(f)
        for op, name in incs.get(f, ()):
            t = resolve(op, name, f, idirs)
            if t is None:
                bad.setdefault(d, {}).setdefault(name, set()).add(f)
            elif t.endswith((".c", ".h")):
                stack.append(t)

def pick(name):
    base = os.path.basename(name)
    cands = list(hdr_dirs.get(base, []))
    if name.count("/"):
        exact = [d for d in cands if os.path.isfile(norm(os.path.join(d, name)))]
        if exact:
            cands = exact
    if not cands:
        return None
    def score(d):
        parts = d.split(os.sep)
        plat = 0 if (PLATFORM in parts or PROJECT in parts) else 1
        return (plat, len(parts), d)
    return sorted(cands, key=score)[0]

changed_mk = added = 0
for d, names in sorted(bad.items()):
    mk = os.path.join(d, "Makefile")
    if not os.path.isfile(mk):
        continue
    txt = read(mk)
    existing = set(own_flags.get(d, set())) | set(subdir_flags.get(d, set()))
    add = []
    for name in sorted(names):
        cand = pick(name)
        if not cand or cand in existing:
            continue
        add.append(cand)
        existing.add(cand)
    if not add:
        continue
    # Вставляем ПОСЛЕ конца последнего логического ccflags-выражения.
    # Если вставить сразу после строки "ccflags-y += \\" - разорвётся
    # продолжение и make скажет "recipe commences before first target".
    raw_lines = txt.splitlines()
    insert_after = 0
    i = 0
    while i < len(raw_lines):
        if "ccflags" in raw_lines[i]:
            j = i
            while raw_lines[j].rstrip().endswith("\\") and j + 1 < len(raw_lines):
                j += 1
            insert_after = j + 1
        i += 1
    lines = "ccflags-y += " + " \\\n             ".join("-I$(srctree)/" + c for c in add) + "\n"
    head = "\n".join(raw_lines[:insert_after])
    tail = "\n".join(raw_lines[insert_after:])
    out = head + "\n" + lines + tail + ("\n" if txt.endswith("\n") else "")
    with open(mk, "w", errors="replace") as f:
        f.write(out)
    changed_mk += 1
    added += len(add)
    print("  %s: +%d -I" % (d, len(add)))

print("ИТОГО: Makefile-ов изменено %d, добавлено -I: %d" % (changed_mk, added))
print("Нерезолвящихся include: %d" % sum(len(v) for v in bad.values()))
