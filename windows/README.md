# win-boost (Windows 7 x86/x64 → Windows 11)

Part of **[os-boost](https://github.com/ASVBEL/os-boost)**.

MakuTweaker-style interactive system tweaker, junk cleaner, and software setup tool for **Windows 7 (32-bit x86 & 64-bit x64), Windows 8, Windows 8.1, Windows 10, and Windows 11 (x86 / x64 / ARM64)**.

- **PowerShell 2.0–7+ compatible** — runs on stock Windows 7 SP1 (PowerShell 2.0), Windows 8/8.1, Windows 10/11 (PowerShell 5.1), and PowerShell 7+.
- **Smart OS & Architecture Gating** — detects your Windows version and CPU architecture (`x86`, `x64`, `ARM64`), marks unsupported tweaks as `[N/A]`, and picks OS- and arch-compatible installers automatically.
- **Exact one-time baseline & restore** — saves original registry values (and power plan GUID) **once** to `%USERPROFILE%\.win-boost\baseline.tsv` and attempts a Windows System Restore point when elevated.

## Quick start

Double-click `run.bat` (or root `boost.bat`) or run from PowerShell:

```powershell
.\win-boost.ps1                                                # interactive menu
.\win-boost.ps1 -DryRun -Preset Developer                      # preview on current OS
.\win-boost.ps1 -DryRun -SimOS Win7 -SimArch x86 -Preset Full  # preview Win 7 32-bit
.\win-boost.ps1 -Preset Cleanup -NonInteractive                # apply cleanup preset
.\win-boost.ps1 -Restore                                       # restore original baseline
```

## Compatibility Matrix

| Feature / Category | Win 7 (x86/x64) | Win 8 / 8.1 (x86/x64) | Win 10 (x86/x64/ARM64) | Win 11 (x64/ARM64) |
| --- | :---: | :---: | :---: | :---: |
| **C1. Junk & Cache Cleanup** | Yes | Yes | Yes | Yes |
| **C2. Privacy & Debloat** | N/A | N/A | Yes | Yes |
| **C3. Explorer & UI** (Extensions, Hidden files, Sticky Keys) | Yes | Yes | Yes | Yes |
| **C3. Dark Mode** | N/A | N/A | Yes | Yes |
| **C3. Classic Context Menu & Taskbar Widgets/Chat** | N/A | N/A | N/A | Yes |
| **C4. Performance** (High Performance plan, MenuShowDelay) | Yes | Yes | Yes | Yes |
| **C4. Disable GameDVR** | N/A | N/A | Yes | Yes |
| **C5. Apps & Libraries** | Legacy official x86/x64 installers | Legacy official x86/x64 installers | `winget` (arch-aware) | `winget` (arch-aware) |

### Software & Library Versions by OS

- **Windows 10 / 11:** installs via `winget` with `--architecture x86|x64|arm64`: VC++ Redistributable, 7-Zip, Notepad++, VLC, Git, Python 3.12, Node.js LTS, VS Code, Windows Terminal, PowerToys (64-bit only).
- **Windows 7 / 8 / 8.1 (x86 & x64):** uses curated official **x86/x64** installers that work on Win 7 SP1+: VC++ 2015–2022 Redistributable, 7-Zip 24.09, Notepad++ 8.6.9, VLC 3.0.21, Git 2.46.2, Python 3.8.10 (last official Win 7 Python 3 release). Modern-only tools (Node.js LTS, VS Code, Windows Terminal, PowerToys) are marked `[N/A]`.

> **Windows 7 PowerShell 2.0 note:** uses only PS 2.0-compatible syntax and .NET APIs. For HTTPS downloads on Windows 7 SP1, ensure Microsoft's TLS 1.2 update (**KB3140245**) is installed.

## Testing

- On Windows (PowerShell 2.0 / 5.1 / 7+): `.\tests\Test-WinBoost.ps1`
- Cross-platform static PS 2.0/5.1/7+ verifier: `python3 tests/test_win_boost.py`
