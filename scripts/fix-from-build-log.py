#!/usr/bin/env python3
"""
Чинит include-ошибки сборки ядра, разбирая сам build.log.

gcc пишет:
  <файл>:<стр>:<кол>: fatal error: <заголовок>.h: No such file or directory
а make следом — цель, где собирался этот .c:
  make[N]: *** [scripts/Makefile.build:258: <каталог>/<файл>.o] Error 1

По этим данным понятно, чего не хватает: заголовок лежит в каталоге C дерева,
а компилировался код в каталоге D. Quoted include ищет относительно каталога
ВКЛЮЧАЮЩЕГО файла, поэтому нужен -I C в Makefile'е каталога D.

Скрипт не трогает исходники - только дописывает -I в Makefile'ы.

Запуск: fix-from-build-log.py <корень дерева> <build.log>
"""
import os, re, sys, collections

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
log = sys.argv[2] if len(sys.argv) > 2 else "build.log"
os.chdir(root)

PLATFORM = "mt6797"
PROJECT = "nikel"
SKIP_DIRS = ("drivers/misc/mediatek/gpu/gpu_mali",)

ERR_RE = re.compile(r'fatal error:\s*(?P<hd>[^\s:]+):\s*No such file or directory')
OBJ_RE = re.compile(r'make\[\d+\]: \*\*\* \[scripts/Makefile\.build:\d+:\s*(?P<obj>[^\]]+\.o)\] Error')

def norm(p):
    while p.startswith("./"):
        p = p[2:]
    return os.path.normpath(p)

def under(d, r):
    return d == r or d.startswith(r + os.sep)

try:
    txt = open(log, errors="replace").read()
except OSError:
    print("нет лога:", log)
    sys.exit(0)

# --- пары (заголовок, каталог сборки): fatal error -> ближайшая цель make ---
need = collections.defaultdict(set)
missing = set()
lines = txt.splitlines()
for i, line in enumerate(lines):
    m = ERR_RE.search(line)
    if not m:
        continue
    hd = m.group("hd")
    if "/" in hd:
        continue                      # явный путь - разбираемся отдельно
    obj = None
    for j in range(i + 1, min(i + 40, len(lines))):
        om = OBJ_RE.search(lines[j])
        if om:
            obj = om.group("obj")
            break
    if not obj:
        continue
    need[os.path.dirname(norm(obj))].add(hd)

# --- индекс заголовков ---
hdr_dirs = collections.defaultdict(list)
for dirpath, dirnames, filenames in os.walk("."):
    d = norm(dirpath)
    if any(under(d, s) for s in SKIP_DIRS):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith(".h"):
            hdr_dirs[fn].append(d)

def pick(hd):
    cands = hdr_dirs.get(os.path.basename(hd), [])
    if not cands:
        return None
    def score(d):
        parts = d.split(os.sep)
        plat = 0 if (PLATFORM in parts or PROJECT in parts) else 1
        return (plat, len(parts), d)
    return sorted(cands, key=score)[0]

def read(p):
    try:
        return open(p, errors="replace").read()
    except OSError:
        return ""

changed = 0
for d, hds in sorted(need.items()):
    mk = os.path.join(d, "Makefile")
    if not os.path.isfile(mk):
        continue
    txt = read(mk)
    have = {norm(e.replace("$(srctree)", ".")) for e in re.findall(r'-I(\S+)', txt)}
    add = []
    for hd in sorted(hds):
        c = pick(hd)
        if not c:
            missing.add(hd)
            continue
        if c in have:
            continue
        add.append(c)
        have.add(c)
    if not add:
        continue
    raw = txt.splitlines()
    pos = 0
    i = 0
    while i < len(raw):
        if "ccflags" in raw[i]:
            j = i
            while raw[j].rstrip().endswith("\\") and j + 1 < len(raw):
                j += 1
            pos = j + 1
        i += 1
    lines_out = "ccflags-y += " + " \\\n             ".join("-I$(srctree)/" + c for c in add) + "\n"
    head = "\n".join(raw[:pos])
    tail = "\n".join(raw[pos:])
    out = head + "\n" + lines_out + tail + ("\n" if txt.endswith("\n") else "")
    with open(mk, "w", errors="replace") as f:
        f.write(out)
    changed += 1
    print("  %s: +%d -I" % (d, len(add)))

print("ИТОГО: Makefile-ов изменено %d" % changed)
if missing:
    print("Заголовки не найдены в дереве: %s" % ", ".join(sorted(missing)))
