# linux-boost

MakuTweaker-style interactive system tweaker, junk cleaner, and developer setup script for **Ubuntu**, **Debian**, **Linux Mint**, and **Arch Linux**.

- Auto-detects your distro from `/etc/os-release` (`apt` vs `pacman`) or accepts `--distro`.
- **Interactive toggle menu** with `[x]` / `[ ]` checkboxes — nothing runs without your explicit selection.
- **Safe baseline & restore**: saves your original pre-tweaker state **once** under `~/.linux-boost/baseline/` (never overwritten by re-runs) and restores only what `linux-boost` changed.

## Quick start

```bash
git clone https://github.com/ASVBEL/linux-boost.git
cd linux-boost
./linux-boost.sh                              # interactive MakuTweaker-style menu
./linux-boost.sh --dry-run --preset developer # preview without changing anything
./linux-boost.sh --preset cleanup --yes       # run cleanup preset
./linux-boost.sh --restore                    # restore original baseline
```

## Быстрый старт (RU)

```bash
git clone https://github.com/ASVBEL/linux-boost.git
cd linux-boost
./linux-boost.sh
```

Запуск без флагов открывает интерактивное меню с чекбоксами `[x]` / `[ ]`: можно включать и выключать отдельные пункты, целые категории (`c1`–`c4`) или пресеты (`p cleanup`, `p minimal`, `p developer`, `p full`, `p none`). Ничего не выполняется без твоего явного выбора.

- **Очистка мусора и кэшей:** кэш пакетного менеджера (`apt-get clean` + `autoremove` / `pacman -Sc`), опциональная очистка осиротевших пакетов (выключена по умолчанию), очистка логов `journalctl --vacuum-time=7d`, кэш миниатюр (`~/.cache/thumbnails`), опциональная очистка корзины (выключена по умолчанию).
- **Библиотеки и инструменты разработчика:** `git`, `curl`, `wget`, `unzip`, `jq`, `build-essential` / `base-devel`, `ripgrep`, `fd-find` / `fd`, `fzf`, `htop`, `tmux`, `python3`, `nodejs`.
- **Оптимизация системы:** `vm.swappiness=10` и `fs.inotify.max_user_watches=524288` в отдельном файле `/etc/sysctl.d/99-linux-boost.conf`, включение `fstrim.timer` для SSD.
- **Оболочка и рабочий стол:** алиасы и история в `~/.bashrc` / `~/.zshrc` строго внутри маркерного блока (`# >>> linux-boost >>>` ... `# <<< linux-boost <<<`), аккуратные настройки `git` и опциональные твики GNOME/Cinnamon через `gsettings`.

## Categories & Presets

| Category | Items |
| --- | --- |
| **C1. Junk & Cache Cleanup** | Package cache, orphan packages (opt-in), `journalctl` vacuum (7d), thumbnail cache, user Trash (opt-in) |
| **C2. Libraries & Dev Tools** | Core CLI (`git`, `curl`, `wget`, `unzip`, `jq`), build toolchain, `ripgrep`/`fd`/`fzf`, `htop`/`tmux`, Python 3, Node.js |
| **C3. System Optimization** | `vm.swappiness=10`, `fs.inotify.max_user_watches=524288` (`/etc/sysctl.d/99-linux-boost.conf`), `fstrim.timer` |
| **C4. Shell & Desktop UX** | Marker-blocked `~/.bashrc`/`~/.zshrc` aliases & history, `git` defaults, GNOME/Cinnamon `gsettings` tweaks |

Presets: `cleanup`, `minimal`, `developer`, `full`, `none`.
Destructive/opt-in items (`clean_orphans`, `clean_trash`) stay **OFF by default** in presets unless explicitly selected.

## CLI Options

| Flag | Description |
| --- | --- |
| `--preset <name>` | Apply a preset (`cleanup`, `minimal`, `developer`, `full`, `none`) |
| `--items <list>` | Comma-separated item numbers or IDs (e.g. `1,4,12` or `clean_thumbnails,opt_swappiness`) |
| `--dry-run` | Print every command without changing anything |
| `--yes` | Skip confirmation prompt |
| `--restore` | Restore original pre-tweaker baseline |
| `--status` | Show detected distro, baseline status, and active tweaks |
| `--distro <name>` | Override distro detection (`ubuntu`, `debian`, `mint`, `arch`) |

## Safety & Restore

- **Baseline created once:** re-running `linux-boost` never overwrites `~/.linux-boost/baseline/`, so `--restore` always returns to your true pre-tweaker state.
- **Scoped edits:** sysctl changes live only in `/etc/sysctl.d/99-linux-boost.conf`; shell rc edits live only inside `# >>> linux-boost >>>` ... `# <<< linux-boost <<<` so your own lines are never touched.
- **Accurate counters:** every run prints `succeeded / skipped / failed` and exits non-zero if any selected step fails.
- **Safe uninstall:** `./uninstall.sh` validates target paths before removing anything; pass `--purge` to also remove `~/.linux-boost`.

## Testing

Run the automated sandbox test suite (simulates Ubuntu, Debian, Mint, and Arch with mocked system binaries):

```bash
./tests/test_linux_boost.sh
```

## License

MIT — see [LICENSE](LICENSE).
