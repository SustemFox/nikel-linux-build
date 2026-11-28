#!/usr/bin/env python3
"""
Чинит include-ошибки сборки ядра, разбирая сам build.log.

gcc пишет:
  <файл>:<стр>:<кол>: fatal error: <заголовок>.h: No such file or directory
а перед этим - строка компиляции:
  CC      <каталог сборки>/<путь к .o>
и после - цель make:
  make[N]: *** [scripts/Makefile.build:258: <путь к .o>] Error 1

Ключевое: каталог, из которого идёт компиляция, - это префикс ДО "/./"
в пути .o (например "drivers/.../ext_disp/mt6797/./../extd_multi_control.o"
компилируется из "drivers/.../ext_disp/mt6797"). Именно туда и нужен -I
с каталогом заголовка: quoted include ищет относительно каталога
ВКЛЮЧАЮЩЕГО файла, а не каталога сборки.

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
CC_RE = re.compile(r'\bCC\s+(?P<obj>\S+\.o)\s*$')
OBJ_RE = re.compile(r'make\[\d+\]: \*\*\* \[scripts/Makefile\.build:\d+:\s*(?P<obj>[^\]]+\.o)\] Error')

def norm(p):
    while p.startswith("./"):
        p = p[2:]
    return os.path.normpath(p)

def under(d, r):
    return d == r or d.startswith(r + os.sep)

def build_dir(objpath):
    """Каталог, из которого компилируется объект.
    "a/b/mt6797/./../x.o" -> "a/b/mt6797" (префикс до /./)
    "a/b/x.o"             -> "a/b"
    """
    p = objpath.strip()
    i = p.find("/./")
    if i != -1:
        return norm(p[:i])
    return os.path.dirname(norm(p))

try:
    txt = open(log, errors="replace").read()
except OSError:
    print("нет лога:", log)
    sys.exit(0)

lines = txt.splitlines()

# для каждой строки с fatal error ищем nearest CC (каталог сборки)
need = collections.defaultdict(set)   # каталог сборки -> заголовки
missing = set()
last_cc = None
for i, line in enumerate(lines):
    cm = CC_RE.search(line)
    if cm:
        last_cc = build_dir(cm.group("obj"))
    m = ERR_RE.search(line)
    if not m:
        continue
    hd = m.group("hd")
    if "/" in hd:
        continue
    d = None
    # ищем CC непосредственно перед ошибкой (в пределах 5 строк)
    for j in range(i - 1, max(-1, i - 6), -1):
        cm = CC_RE.search(lines[j])
        if cm:
            d = build_dir(cm.group("obj"))
            break
    if d is None:
        d = last_cc
    if d is None:
        # запасной вариант: цель make
        for j in range(i, min(i + 40, len(lines))):
            om = OBJ_RE.search(lines[j])
            if om:
                d = build_dir(om.group("obj"))
                break
    if d:
        need[d].add(hd)

# --- индекс заголовков ---
hdr_dirs = collections.defaultdict(list)
for dirpath, dirnames, filenames in os.walk("."):
    dd = norm(dirpath)
    if any(under(dd, s) for s in SKIP_DIRS):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith(".h"):
            hdr_dirs[fn].append(dd)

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

def nearest_makefile_dir(d):
    """Каталог компиляции не обязан иметь свой Makefile: подкаталоги
    (например videox/, dispsys/) собираются из Makefile'а родителя.
    Тогда -I нужно класть в ближайшего предка с Makefile'ом."""
    p = d
    while p and p != ".":
        if os.path.isfile(os.path.join(p, "Makefile")):
            return p
        p = os.path.dirname(p)
    return None

changed = 0
for d, hds in sorted(need.items()):
    mk = os.path.join(d, "Makefile")
    if not os.path.isfile(mk):
        # ищем ближайшего родителя с Makefile'ом
        parent = nearest_makefile_dir(os.path.dirname(d))
        if parent:
            mk = os.path.join(parent, "Makefile")
            d = parent
        else:
            print("  (нет Makefile для %s) для %s" % (d, ", ".join(sorted(hds))))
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
    print("  %s: +%d -I (%s)" % (d, len(add), ", ".join(add)))

print("ИТОГО: Makefile-ов изменено %d" % changed)
if missing:
    print("Заголовки не найдены в дереве: %s" % ", ".join(sorted(missing)))
