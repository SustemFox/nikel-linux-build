#!/usr/bin/env python3
"""
В дереве MediaTek 3.18 vendor-заголовки подключаются как #include <x.h> или
#include "x.h". Проблема в резолве:
  - <...> ищется ТОЛЬКО по -I (каталога файла там нет)
  - "..." ищется сначала относительно каталога файла, затем по -I
Заголовки разбросаны по каталогам MediaTek (mt-plat/mach/, base/power/,
mmc/host/...), и нужные -I в подкаталогах не прописаны.

Правила:
  1) имя с путём (например ../misc/...):
     - если относительно каталога файла такой путь существует -> ставим кавычки
  2) голое имя без пути:
     - если есть в стандартных -I ядра (include/, arch/arm64/include/, ...) -> не трогаем
     - если лежит в каталоге самого файла -> ставим кавычки
     - иначе ищем по дереву; если найден РОВНО ОДИН -> относительный путь в кавычках
     - несколько кандидатов -> не трогаем (выбор варианта задаёт -I)

Обрабатываются только файлы в drivers/ и arch/ (vendor-код ядра).
Каталоги Mali исключены: одноимённые заголовки вариантов выбираются через -I.

Запуск: fix-include-paths.py <корень дерева>
"""
import os, re, sys

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
os.chdir(root)

INC_RE = re.compile(r'#include\s+([<"])([^>"\n]+)([>"])')
SKIP_DIRS = ("drivers/misc/mediatek/gpu/gpu_mali",)
STD_DIRS = ("include", "arch/arm64/include", "include/generated",
            "arch/arm64/include/generated", "scripts/dtc/include")
VENDOR_ROOTS = ("drivers", "arch")

def norm(path):
    p = path
    while p.startswith("./"):
        p = p[2:]
    return os.path.normpath(p)

def in_vendor(path):
    rel = norm(path)
    return any(rel == r or rel.startswith(r + "/") for r in VENDOR_ROOTS)

def is_skipped(path):
    rel = norm(path)
    return any(rel == s or rel.startswith(s + "/") for s in SKIP_DIRS)

def relquote(from_file, target):
    fdir = os.path.dirname(os.path.abspath(from_file))
    tdir = os.path.dirname(os.path.abspath(target))
    common = os.path.commonpath([fdir, tdir])
    up = os.path.relpath(common, fdir)
    down = os.path.relpath(target, common)
    parts = [".."] * (len(up.split(os.sep)) if up not in (".", "") else 0)
    if down not in (".", ""):
        parts.append(down)
    return os.path.join(*parts) if parts else os.path.basename(target)

index = {}
for dirpath, dirnames, filenames in os.walk("."):
    if is_skipped(dirpath):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith(".h"):
            index.setdefault(fn, []).append(norm(os.path.join(dirpath, fn)))

targets = []
for dirpath, dirnames, filenames in os.walk("."):
    # на корне спускаемся внутрь, дальше режем только не-vendor каталоги
    if dirpath != "." and (is_skipped(dirpath) or not in_vendor(dirpath)):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith((".c", ".h")):
            targets.append(norm(os.path.join(dirpath, fn)))

changed_files = 0
changed_incs = 0
ambiguous = set()

for path in targets:
    try:
        with open(path, "r", errors="surrogateescape") as f:
            src = f.read()
    except OSError:
        continue
    if "#include" not in src:
        continue

    out = src
    file_changed = False
    for op, name, cl in set(INC_RE.findall(src)):
        if not name.endswith(".h"):
            continue
        local = os.path.join(os.path.dirname(path), name)
        if os.path.isfile(local):
            # резолвится относительно каталога файла -> нужны кавычки
            if op == "<":
                out = out.replace("#include <%s>" % name, '#include "%s"' % name)
                changed_incs += 1
                file_changed = True
            continue
        if "/" in name:
            continue  # путь не резолвится и неоднозначен
        if any(os.path.isfile(os.path.join(d, name)) for d in STD_DIRS):
            continue
        cands = index.get(name, [])
        if not cands:
            continue
        if len(cands) > 1:
            # несколько одноимённых заголовков: берём тот, чей путь ближе
            # к каталогу включающего файла (общий префикс), при равенстве -
            # с более коротким относительным путём
            fparts = norm(os.path.dirname(path)).split(os.sep)
            def score(c):
                cparts = os.path.dirname(c).split(os.sep)
                common = 0
                for a, b in zip(fparts, cparts):
                    if a != b:
                        break
                    common += 1
                rel = len(cparts) - common
                return (-common, rel, len(c))
            cands = sorted(cands, key=score)
            ambiguous.add("%s (%d кандидата)" % (name, len(cands)))
        new = '"%s"' % relquote(path, cands[0])
        for old in ("#include <%s>" % name, '#include "%s"' % name):
            if old in out:
                out = out.replace(old, "#include " + new)
                changed_incs += 1
                file_changed = True
                break

    if file_changed:
        with open(path, "w", errors="surrogateescape") as f:
            f.write(out)
        changed_files += 1

print("Исправлено include-ов: %d в %d файлах" % (changed_incs, changed_files))
if ambiguous:
    print("Неоднозначные (нужен -I): %s" % ", ".join(sorted(ambiguous)[:40]))
