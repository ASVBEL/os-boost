#!/usr/bin/env python3
"""
Static PowerShell 2.0 / 5.1 / 7+ syntax, compatibility, and OS/Arch gating matrix verifier
for win-boost (runs on Linux/macOS/Windows without requiring pwsh).
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WIN_BOOST = os.path.join(ROOT, "win-boost.ps1")
UNINSTALL = os.path.join(ROOT, "uninstall.ps1")
RUN_BAT = os.path.join(ROOT, "run.bat")
TEST_PS1 = os.path.join(ROOT, "tests", "Test-WinBoost.ps1")

PASS = 0
FAIL = 0


def check(cond: bool, msg: str) -> None:
    global PASS, FAIL
    if cond:
        print(f"  [PASS] {msg}")
        PASS += 1
    else:
        print(f"  [FAIL] {msg}", file=sys.stderr)
        FAIL += 1


def strip_ps_comments_and_strings(src: str) -> str:
    src = re.sub(r"<#.*?#>", "", src, flags=re.S)
    out = []
    i = 0
    n = len(src)
    in_sq = False
    in_dq = False
    while i < n:
        ch = src[i]
        if in_sq:
            if ch == "'":
                if i + 1 < n and src[i + 1] == "'":
                    i += 2
                    continue
                in_sq = False
            i += 1
        elif in_dq:
            if ch == "`" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_dq = False
            i += 1
        else:
            if ch == "#":
                while i < n and src[i] != "\n":
                    i += 1
                continue
            if ch == "'":
                in_sq = True
                i += 1
                continue
            if ch == '"':
                in_dq = True
                i += 1
                continue
            out.append(ch)
            i += 1
    check(not in_sq and not in_dq, "No unterminated single/double quotes")
    return "".join(out)


def check_balanced(code: str, name: str) -> None:
    stack = []
    pairs = {")": "(", "}": "{", "]": "["}
    for ch in code:
        if ch in "({[":
            stack.append(ch)
        elif ch in ")}]":
            if not stack or stack[-1] != pairs[ch]:
                check(False, f"{name}: unbalanced delimiter '{ch}'")
                return
            stack.pop()
    check(len(stack) == 0, f"{name}: all (), {{}}, [] delimiters balanced")


def check_ps2_compat(code: str, name: str) -> None:
    forbidden = [
        (r"\[PSCustomObject\]", "[PSCustomObject] literal (PS 3.0+ only)"),
        (r"\bConvertFrom-Json\b|\bConvertTo-Json\b", "ConvertFrom/To-Json (PS 3.0+ only)"),
        (r"\bInvoke-WebRequest\b", "Invoke-WebRequest (PS 3.0+ only)"),
        (r"-notin\b|-in\b", "-in / -notin operator (PS 3.0+ only)"),
        (r"\?\?=?|&&|\|\|", "PS 7-only operator (??, ??=, &&, ||)"),
        (r"ForEach-Object\s+-Parallel", "ForEach-Object -Parallel (PS 7+ only)"),
    ]
    for pat, desc in forbidden:
        check(re.search(pat, code) is None, f"{name}: no {desc}")


def main() -> int:
    print("=== 1. PowerShell 2.0/5.1/7+ static syntax & delimiter checks ===")
    for path in (WIN_BOOST, UNINSTALL, TEST_PS1):
        with open(path, "r", encoding="utf-8") as f:
            raw = f.read()
        code = strip_ps_comments_and_strings(raw)
        check_balanced(code, os.path.basename(path))
        check_ps2_compat(code, os.path.basename(path))

    with open(WIN_BOOST, "r", encoding="utf-8") as f:
        wb = f.read()
    with open(UNINSTALL, "r", encoding="utf-8") as f:
        un = f.read()
    with open(RUN_BAT, "r", encoding="utf-8") as f:
        bat = f.read()

    print("=== 2. Required flags, OS/Arch detection & safety checks ===")
    for flag in ("$DryRun", "$Preset", "$Restore", "$Status", "$NonInteractive", "$SimOS", "$SimArch"):
        check(flag in wb, f"win-boost.ps1 declares {flag}")
    check("-ExecutionPolicy Bypass" in bat, "run.bat passes -ExecutionPolicy Bypass")
    check("Test-BaselineHasEntry" in wb, "baseline-once guard prevents overwrite on re-runs")
    check("Checkpoint-Computer" in wb, "attempts System Restore point when elevated")
    check("Test-UwpProtected" in wb, "UWP removal enforces protected core blocklist")
    for protected in ("Microsoft.WindowsStore", "Microsoft.SecHealthUI", "Microsoft.DesktopAppInstaller"):
        check(protected in wb, f"UWP blocklist protects {protected}")
    check("Test-SafeUserPath" in un, "uninstall.ps1 validates target path inside USERPROFILE")

    print("=== 3. Parse TweakItems and verify OS/Arch gating matrix ===")
    item_re = re.compile(
        r'New-TweakItem\s+"([^"]+)"\s+(\d+)\s+"([^"]+)"\s+"([^"]+)"\s+@\(([^)]+)\)\s+\$(true|false)\s+\$(true|false)'
    )
    items = []
    for m in item_re.finditer(wb):
        arches = [a.strip().strip('"') for a in m.group(5).split(",")]
        items.append({
            "id": m.group(1),
            "cat": int(m.group(2)),
            "min_os": m.group(4),
            "arches": arches,
            "admin": m.group(6) == "true",
            "opt_in": m.group(7) == "true",
        })
    check(len(items) == 30, f"parsed all 30 tweak items (got {len(items)})")

    ranks = {"Win7": 61, "Win8": 62, "Win81": 63, "Win10": 100, "Win11": 110}

    def supported(os_code: str, arch: str):
        return {
            it["id"] for it in items
            if ranks[os_code] >= ranks[it["min_os"]] and arch in it["arches"]
        }

    win7_x86 = supported("Win7", "x86")
    win7_x64 = supported("Win7", "x64")
    win81_x64 = supported("Win81", "x64")
    win10_x64 = supported("Win10", "x64")
    win11_x64 = supported("Win11", "x64")
    win10_x86 = supported("Win10", "x86")

    check("clean_user_temp" in win7_x86 and "ui_file_ext" in win7_x86 and "app_python" in win7_x86,
          "Win7 x86 includes universal cleanup, explorer & legacy-compatible apps")
    check("priv_telemetry" not in win7_x86 and "ui_dark_mode" not in win7_x86 and "app_vscode" not in win7_x86,
          "Win7 x86 gates out Win 10/11-only tweaks and modern-only apps")
    check("ui_classic_menu" not in win10_x64 and "ui_taskbar_clean" not in win10_x64,
          "Win10 x64 gates out Win 11-only tweaks")
    check("ui_classic_menu" in win11_x64 and "ui_taskbar_clean" in win11_x64,
          "Win11 x64 enables Win 11 tweaks")
    check("app_powertoys" not in win10_x86 and "app_powertoys" in win10_x64,
          "PowerToys gated to 64-bit only (x64/ARM64)")
    check(win7_x86 == win7_x64 == win81_x64,
          "Win7 x86, Win7 x64, and Win8.1 x64 have consistent legacy tweak gating")

    opt_ins = {it["id"] for it in items if it["opt_in"]}
    check(opt_ins == {"clean_wu_cache", "priv_uwp_bloat"},
          f"optional destructive items off by default: {sorted(opt_ins)}")

    print("=== 4. Verify legacy x86/x64 URLs for Win 7 apps ===")
    for app_id in ("app_vcredist", "app_7zip", "app_notepadpp", "app_vlc", "app_git", "app_python"):
        check(f'"{app_id}"' in wb, f"AppCatalog defines {app_id}")
    check("python-3.8.10.exe" in wb and "python-3.8.10-amd64.exe" in wb,
          "Python legacy catalog provides both x86 and x64 Win7 installers")
    check("vc_redist.x86.exe" in wb and "vc_redist.x64.exe" in wb,
          "VC++ Redistributable provides both x86 and x64 installers")

    print(f"\n=== TEST RESULT: PASS={PASS} FAIL={FAIL} ===")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
