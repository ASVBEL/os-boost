<#
.SYNOPSIS
    Native PowerShell test suite for win-boost (runs on Windows PS 2.0, 5.1, and 7+).
#>
$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir
$winBoost = Join-Path $rootDir "win-boost.ps1"
$uninstall = Join-Path $rootDir "uninstall.ps1"

$pass = 0
$fail = 0

function Assert-True {
    param([bool]$Cond, [string]$Msg)
    if ($Cond) {
        Write-Host "  [PASS] $Msg" -ForegroundColor Green
        $script:pass++
    } else {
        Write-Host "  [FAIL] $Msg" -ForegroundColor Red
        $script:fail++
    }
}

$matrix = @(
    @{ OS = "Win7";  Arch = "x86" },
    @{ OS = "Win7";  Arch = "x64" },
    @{ OS = "Win81"; Arch = "x64" },
    @{ OS = "Win10"; Arch = "x64" },
    @{ OS = "Win11"; Arch = "x64" }
)

Write-Host "=== Testing OS/Arch dry-run matrix ==="
foreach ($m in $matrix) {
    $out = (& $winBoost -DryRun -SimOS $m.OS -SimArch $m.Arch -Preset Full -NonInteractive | Out-String)
    Assert-True ($LASTEXITCODE -eq 0) ("DryRun Full preset exits 0 on {0} {1}" -f $m.OS, $m.Arch)
    Assert-True ($out -match "failed=0") ("DryRun Full preset has failed=0 on {0} {1}" -f $m.OS, $m.Arch)
    if ($m.OS -eq "Win7" -and $m.Arch -eq "x86") {
        Assert-True ($out -match "python-3.8.10.exe") "Win7 x86 selects 32-bit Python 3.8.10"
        Assert-True ($out -notmatch "ui_classic_menu") "Win7 x86 gates out Win 11 classic context menu"
        Assert-True ($out -notmatch "app_powertoys") "Win7 x86 gates out 64-bit PowerToys"
    }
    if ($m.OS -eq "Win11") {
        Assert-True ($out -match "winget install") "Win11 uses winget"
        Assert-True ($out -match "InprocServer32") "Win11 includes classic context menu"
    }
}

Write-Host "=== Testing uninstall.ps1 path guard ==="
$env:WIN_BOOST_STATE_DIR = "C:\Windows\System32"
& $uninstall -Purge -DryRun | Out-Null
Assert-True ($LASTEXITCODE -ne 0) "uninstall.ps1 refuses path outside USERPROFILE"
$env:WIN_BOOST_STATE_DIR = $null

Write-Host ("`n=== RESULT: PASS={0} FAIL={1} ===" -f $pass, $fail)
if ($fail -gt 0) { exit 1 } else { exit 0 }
