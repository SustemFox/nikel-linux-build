# Как в Ubuntu Touch реально ставится софт (официально)

**2026-12-01.** Разбор по официальной документации UBports и проверка на
устройстве. Исправляет мои предыдущие ошибочные выводы.

---

## Три механизма, и `apt` в корень не входит ни в один

Из [документации UBports по Libertine](https://docs.ubports.com/en/latest/userguide/dailyuse/libertine.html):

> «Another challenge is that Ubuntu Touch system updates are released as OTA
> images. As a consequence of this the root filesystem is read-only. Libertine
> provides a container with a read-write filesystem to allow installation of
> regular Linux desktop applications.»

| механизм | назначение | команда |
|---|---|---|
| **system-image** | OTA, заменяет корень целиком | `system-image-cli` |
| **click** | приложения в песочнице AppArmor | через OpenStore |
| **libertine** | десктопный софт, `apt` внутри контейнера | `libertine-container-manager` |

`/etc/system-image/writable-paths` — 65 записей bind-монтирований из
`/userdata`, и строки `/` там **нет намеренно**. Это и есть причина `ro`.

---

## Официальные команды (проверено на устройстве)

### Установка

```bash
libertine-container-manager install-package -i noble -p <пакет>
```

Внутри используется **`fakeroot`**, а не настоящий root — это видно в
`ChrootContainer.py`:

```python
self.apt_command_prefix = 'fakeroot ' + self.apt_command_prefix
self.dpkg_command_prefix = 'fakeroot ' + self.dpkg_command_prefix
```

Поэтому `exec -c "apt-get install ..."` **не работает** — падает с
`dpkg: запрошенная операция требует привилегий суперпользователя`. Работает
только `install-package` (или `exec` с явным `fakeroot`).

### Запуск установленного

```bash
libertine-launch -i noble <команда>
```

Проверено: `libertine-launch -i noble /usr/bin/jq --version` → `jq-1.7`.

**Важно:** запускать от пользователя `phablet`, не от root. От root
`libertine-launch` пишет `Нет контейнера с номером 'noble'`, потому что
читает `ContainersConfig.json` из домашнего каталога другого пользователя.

### Шелл внутри контейнера

```bash
libertine-container-manager exec -i noble -c "/bin/bash"
```

Даёт root в контейнере, но без смонтированных Documents/Music/… и без TMPDIR
— документация прямо предупреждает, что это «не полностью настроенный
контейнер». Для установки пакетов не годится (см. про `fakeroot` выше).

---

## Чего я наделал зря

### 1. Обёртка `apt` → Libertine (откачена)

Я сделал симлинк `/usr/local/bin/apt` на скрипт, транслирующий
`apt install` в `libertine-container-manager`. **Это самодеятельность**, в
оригинале такого нет. Убрано.

Почему плохо: ломает ожидания (пакет ставится, но команды нет в `PATH`),
не следует официальной модели, и требует root для правки владельцев
контейнера, что противоречит идее Libertine (он работает под `phablet`).

### 2. `NIKEL_WRITABLE` — оставлен `0`

Официальный UT держит корень `ro`. Это правильно.

### 3. Официальный маркер `/userdata/.writable_image`

Я думал, что он переключает режим. **Проверено: его никто не читает.** В
системе нет ни одного скрипта или бинарника, который бы его обрабатывал
(грепал по всем `.sh`, `.py`, `.service` — пусто). `lxc-android-config`
читает другой маркер — `.writable_device_image`, и он про `/android`, а не
про корень UT.

Так что упоминания в старых Release Notes про `touch /userdata/.writable_image`
относятся к старым сборкам, а не к 24.04.

---

## Что реально сломано в этой сборке (и починено)

| проблема | симптом | причина |
|---|---|---|
| `args.type` | `AttributeError` на любой подкоманде | читается на верхнем уровне, а `--type` только у `create` |
| права apt | `open (13: Permission denied)` | `archives/partial` принадлежит `uid 42` (`_apt`), контейнер работает от `32011` |
| DNS | `Temporary failure resolving` | в контейнере нет `resolv.conf` |
| застрявший статус | «пакет уже установлен» при пустом dpkg | запись `installing` не чистится после сбоя |
| `libertine-launch` от root | «нет контейнера noble» | читает конфиг из чужого `HOME` |

Первые четыре чинит `ut/overlay/system/usr/libexec/nikel/libertine-fixups.sh`.
Пятое — просто не надо запускать от root.

---

## Итог: как правильно

```bash
# установить (от phablet, не от root)
libertine-container-manager install-package -i noble -p mc

# запустить
libertine-launch -i noble /usr/bin/mc

# или добавить алиас в ~/.bash_aliases, как советует документация:
alias mc='libertine-launch -i noble mc'
```

Пакеты живут в `~/.cache/libertine-container/noble/rootfs/` на `/userdata`
(44 ГБ), корень остаётся нетронутым и заменяемым при OTA.


---

## Сверка образа с устройством (2026-12-01 18:20)

### Ядро: прошивать не нужно

| | md5 конфига |
|---|---|
| устройство | `255fde578d46d794b6ec4a2557f2086e` |
| сборка 37 | `255fde578d46d794b6ec4a2557f2086e` |

Совпадает. Размер ядра отличается на 2 байта (8927175 против 8927177) — это
разница в строке версии/времени сборки, не в коде. Все правки ядра
(`CAM_CAL` off, HPS, `reset_eth_ioctl`) уже стоят на устройстве.

### `ubuntu.img` не затрагивает `/home`

Проверено `findmnt`:

```
/        -> /dev/loop0                                  (образ)
/home    -> /dev/mmcblk0p29[/user-data]                 (bind, ВЫЖИВЕТ)
/opt/click.ubuntu.com -> /dev/mmcblk0p29[/system-data/...]  (bind, ВЫЖИВЕТ)
/etc/writable         -> /dev/mmcblk0p29[/system-data/...]  (bind, ВЫЖИВЕТ)
```

То есть переустановка `ubuntu.img` **не уничтожает** Libertine-контейнер
(2 ГБ) и click-приложения. Ранее я писал обратное — это была ошибка.

### Что было сделано вместо переустановки

Накатил недостающие файлы из `device_nikel.tar.xz` (сборка 37) прямо в
систему, `mount -o remount,rw /` → установка → `remount,ro`:

```
/usr/libexec/nikel/libertine-fixups.sh              0755, 2331 B
/usr/lib/systemd/system/nikel-libertine-fixups.service  0644, 1318 B
.../multi-user.target.wants/nikel-libertine-fixups.service  -> симлинк
```

Проверено:

| проверка | результат |
|---|---|
| `systemctl is-enabled` | `enabled` |
| после перезагрузки | `active`, лог `libertine-fixups: done` |
| `getattr(args, 'type'` в LCM | применён |
| `partial` владелец | `32011:32011` |
| `resolv.conf` в контейнере | на месте |
| `install-package -i noble -p unzip` | установился |
| `libertine-launch -i noble /usr/bin/unzip -v` | `UnZip 6.00` |
| `/` | `ro` |
| `NIKEL_WRITABLE` | `0` |
| HAL камеры | жив |

### Когда всё же переустанавливать образ

Когда появится настоящая причина — например ядро с исправлением калибровки
камеры. Ради двух файлов оверлея 8 ГБ трафика и лишний риск не нужны.
