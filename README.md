# os-boost

All-in-one **MakuTweaker-style** interactive system tweaker, junk cleaner, and software setup toolkit for **Windows** (Windows 7 32-bit x86 through Windows 11 x64/ARM64) and **Linux** (**Ubuntu**, **Debian**, **Linux Mint**, and **Arch Linux**) — in **one single repository**.

> Looking for macOS? See our companion repo **[mac-boost](https://github.com/ASVBEL/mac-boost)**.

## Pick Your OS / Выбери свою ОС

### Windows (Windows 7 x86/x64, 8, 8.1, 10, 11)

Double-click **`boost.bat`** (or `windows\run.bat`), or run in PowerShell (compatible with **PowerShell 2.0, 5.1, and 7+**):

```powershell
git clone https://github.com/ASVBEL/os-boost.git
cd os-boost
.\boost.bat                                                      # interactive OS launcher
.\windows\win-boost.ps1                                          # auto-detect OS & arch
.\windows\win-boost.ps1 -DryRun -Preset Developer                # preview without changes
.\windows\win-boost.ps1 -DryRun -SimOS Win7 -SimArch x86 -Preset Full  # preview Win 7 32-bit
.\windows\win-boost.ps1 -Restore                                 # exact rollback
```

### Linux (Ubuntu, Debian, Linux Mint, Arch Linux)

```bash
git clone https://github.com/ASVBEL/os-boost.git
cd os-boost
./boost.sh                                      # pick distro or auto-detect
./linux/linux-boost.sh --dry-run --preset developer
./linux/linux-boost.sh --preset cleanup --yes
./linux/linux-boost.sh --restore                # exact rollback
```

## Что внутри (RU)

- **Один репозиторий под все ОС:** выбираешь свою систему (или скрипт определяет её сам) и отмечаешь галочками `[x]` / `[ ]` только то, что хочешь сделать со своим компьютером. Ничего не запускается без твоего выбора.
- **Умная совместимость под Windows 7 (32-bit x86 / 64-bit x64) → Windows 11:**
  - Работает даже на встроенном в Windows 7 **PowerShell 2.0** (а также на PS 5.1 и 7+).
  - Неподходящие твики (например, контекстное меню Windows 11 или твики Windows 10) автоматически помечаются `[N/A]` и не ломают старую ОС.
  - На Windows 10/11 программы ставятся через `winget` с учётом разрядности; на Windows 7/8/8.1 (32-bit и 64-bit) подбираются совместимые официальные установщики (VC++ Redistributable, 7-Zip, Notepad++, VLC, Git 2.46.2, Python 3.8.10 x86/x64), а несовместимые современные программы безопасно пропускаются.
- **Linux (Ubuntu, Debian, Linux Mint, Arch Linux):** автоопределение по `/etc/os-release` (`apt` / `pacman`), очистка кэшей, журналов и миниатюр, установка библиотек и инструментов разработчика, оптимизация через отдельный файл `/etc/sysctl.d/99-linux-boost.conf`, алиасы в `~/.bashrc` / `~/.zshrc` строго в маркерном блоке и твики GNOME/Cinnamon.
- **Безопасный откат (`--restore` / `-Restore`):** исходный снимок (baseline) создаётся **один раз** и не перезаписывается повторными запусками; откат возвращает только те ключи реестра, параметры git/gsettings, sysctl-файл и маркерный блок, которые менял скрипт.

## Repository Layout

| Path | Purpose |
| --- | --- |
| `boost.bat` | Windows root launcher (auto-detect or preview any Windows version) |
| `boost.sh` | Linux root launcher (auto-detect or choose Ubuntu / Debian / Mint / Arch) |
| `windows/` | [win-boost](windows/README.md) — Windows 7 x86/x64 → Windows 11 tweaker, uninstaller & tests |
| `linux/` | [linux-boost](linux/README.md) — Ubuntu / Debian / Mint / Arch tweaker, uninstaller & tests |

## Testing

```bash
./linux/tests/test_linux_boost.sh          # 50 sandbox tests (Ubuntu, Debian, Mint, Arch)
python3 windows/tests/test_win_boost.py    # PowerShell 2.0/5.1/7+ syntax & OS/Arch matrix verifier
```

On Windows:

```powershell
.\windows\tests\Test-WinBoost.ps1
```

## License

MIT — see [LICENSE](LICENSE).
