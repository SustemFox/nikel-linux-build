#!/usr/bin/env python3
"""
В дереве MediaTek 3.18 vendor-заголовки подключаются как #include <x.h> или
#include "x.h", где x.h — голое имя без пути. Такие include не резолвятся:
  - <...> ищется ТОЛЬКО по -I
  - "..." ищется сначала относительно каталога файла, затем по -I
Файлы разбросаны по каталогам MediaTek (mt-plat/mach/, base/power/, mmc/host/...),
и нужный -I в подкаталогах не прописан.

Правило (узкое, чтобы не трогать ядро):
  1) заголовок есть в стандартных -I ядра (include/, arch/arm64/include/, ...)
     -> не трогаем
  2) заголовок лежит в каталоге самого файла -> ставим "x.h"
  3) иначе ищем x.h по дереву; если найден РОВНО ОДИН -> относительный путь
  4) несколько кандидатов -> не трогаем (выбор варианта задаёт -I)

Обрабатываются только файлы в drivers/ и arch/ (vendor-код ядра).
Каталоги Mali исключены: одноимённые заголовки вариантов выбираются через -I.

Запуск: fix-include-paths.py <корень дерева>
"""
import os, re, sys

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
os.chdir(root)

INC_RE = re.compile(r'#include\s+([<"])([A-Za-z0-9_]+\.h)([>"])')
SKIP_DIRS = ("drivers/misc/mediatek/gpu/gpu_mali",)
# стандартные -I ядра: там лежат системные заголовки, их не трогаем
STD_DIRS = ("include", "arch/arm64/include", "include/generated",
            "arch/arm64/include/generated", "scripts/dtc/include")

index = {}
for dirpath, dirnames, filenames in os.walk("."):
    if any(dirpath.startswith(s) for s in SKIP_DIRS):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith(".h"):
            index.setdefault(fn, []).append(os.path.normpath(os.path.join(dirpath, fn)))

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

targets = []
for dirpath, dirnames, filenames in os.walk("."):
    if any(dirpath.startswith(s) for s in SKIP_DIRS):
        dirnames[:] = []
        continue
    rel = dirpath.lstrip("./")
    if not (rel.startswith("drivers/") or rel.startswith("arch/")):
        dirnames[:] = []
        continue
    for fn in filenames:
        if fn.endswith((".c", ".h")):
            targets.append(os.path.normpath(os.path.join(dirpath, fn)))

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
    for m in set(INC_RE.findall(src)):
        op, header, cl = m
        if "/" in header:
            continue
        # 1) системный заголовок — не трогаем
        if any(os.path.isfile(os.path.join(d, header)) for d in STD_DIRS):
            continue
        local = os.path.join(os.path.dirname(path), header)
        if os.path.isfile(local):
            new = '"%s"' % header
        else:
            cands = index.get(header, [])
            if len(cands) != 1:
                if len(cands) > 1:
                    ambiguous.add(header)
                continue
            new = '"%s"' % relquote(path, cands[0])
        old = "#include <%s>" % header
        if old in out:
            out = out.replace(old, "#include " + new)
            changed_incs += 1
            file_changed = True

    if file_changed:
        with open(path, "w", errors="surrogateescape") as f:
            f.write(out)
        changed_files += 1

print("Исправлено include-ов: %d в %d файлах" % (changed_incs, changed_files))
if ambiguous:
    print("Неоднозначные (нужен -I): %s" % ", ".join(sorted(ambiguous)))
