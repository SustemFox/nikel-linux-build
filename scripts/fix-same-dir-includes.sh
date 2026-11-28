#!/bin/bash
# В дереве MediaTek 3.18 встречаются include вида #include <x.h>, где x.h лежит
# в ТОМ ЖЕ каталоге. Угловые скобки ищут только по -I (каталога файла там нет),
# поэтому такие include не резолвятся. Кавычки ищут сначала относительно
# каталога файла — это и есть исходный замысел авторов.
# Каталоги Mali (gpu/gpu_mali) исключены: там одноимённые заголовки в разных
# вариантах выбираются через -I, и замена на кавычки взяла бы не тот вариант.
# Использование: fix-same-dir-includes.sh <путь к дереву ядра>
set -u
ROOT="${1:-.}"
cd "$ROOT" || exit 1

changed_incs=0
LIST=$(mktemp)

find drivers/misc/mediatek/base drivers/misc/mediatek/gpio drivers/misc/mediatek/video \
     drivers/misc/mediatek/i2c drivers/misc/mediatek/power drivers/misc/mediatek/hibcore \
     drivers/misc/mediatek/nand drivers/misc/mediatek/dum-char drivers/misc/mediatek/sync \
     drivers/misc/mediatek/include drivers/video drivers/mmc/host/mediatek \
     drivers/touchscreen drivers/input drivers/i2c drivers/power \
     \( -name '*.c' -o -name '*.h' \) 2>/dev/null > "$LIST"

while IFS= read -r f; do
  [ -f "$f" ] || continue
  d=$(dirname "$f")
  targets=$(grep -o '#include <[A-Za-z0-9_]*\.h>' "$f" 2>/dev/null \
           | sed 's/#include <//; s/>//' | sort -u)
  [ -z "$targets" ] && continue
  for h in $targets; do
    [ -f "$d/$h" ] || continue
    n=$(grep -c "#include <$h>" "$f" 2>/dev/null)
    [ "$n" -eq 0 ] && continue
    sed -i "s|#include <$h>|#include \"$h\"|g" "$f"
    changed_incs=$((changed_incs + n))
    echo "  $f -> $h"
  done
done < "$LIST"
rm -f "$LIST"

echo "ИТОГО: конвертировано include-ов: $changed_incs"
