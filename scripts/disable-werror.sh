#!/bin/bash
# В vendor-Makefile'ах дерева MediaTek 3.18 включён -Werror
# (subdir-ccflags-y += -Werror). Эта версия gcc ругается на maybe-uninitialized
# и подобное в проприетарном коде (Wi-Fi/сеть/ядро).
# Для порта это не блокер: предупреждения оставляем, но не роняем сборку.
# Флаг через KCFLAGS не помогает: subdir-ccflags-y подставляется после него,
# поэтому -Werror снимаем прямо из Makefile'ов.
#
# Использование: disable-werror.sh <корень дерева>
set -u
ROOT="${1:-.}"
cd "$ROOT" || exit 1

n=0
while IFS= read -r mk; do
  if grep -q -- '-Werror' "$mk"; then
    sed -i 's/-Werror//g' "$mk"
    n=$((n + 1))
  fi
done < <(find drivers arch/arm64 -name Makefile 2>/dev/null)

echo "Обработано Makefile-ов с -Werror: $n"
