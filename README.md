# nikel-linux-build

Сборка Linux для Redmi Note 4X (Xiaomi nikel, MediaTek MT6797 / Helio X20).

Репозиторий **не хранит исходники ядра** — workflow сам клонирует публичные деревья.
Здесь лежат только workflow, конфиги и патчи.

| Workflow | Что делает |
|---|---|
| `build-3.18.yml` | downstream 3.18.22 (`Ruben1863/android_kernel_xiaomi_nikel`) + тулчейн `aarch64-linux-android-4.9` → `Image.gz`, dtb |
| `build-mainline.yml` | upstream `torvalds/linux` + fragment `config/mainline-nikel.fragment` → `Image`, dtb |

Оба запускаются вручную: **Actions → Build workflow → Run workflow**.

## Запуск из терминала

```bash
sh ~/skills/github/scripts/gh.sh runs <owner>/<repo>            # список запусков
sh ~/skills/github/scripts/gh.sh run <owner>/<repo> <id>          # статус
sh ~/skills/github/scripts/gh.sh logs <owner>/<repo> <id>         # лог
sh ~/skills/github/scripts/gh.sh artifact <owner>/<repo> <id> .   # забрать артефакты
```

## Известная проблема: панель

Фактическая панель — `rm67191` (1080×1920, DSI video). В downstream-дереве собирается
`nt35532_fhd_boe_vdo_lcm` — другой контроллер. Подробности в скилле `github`,
`references/nikel-build.md`.
