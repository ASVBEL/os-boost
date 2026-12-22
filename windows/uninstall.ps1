<#
.SYNOPSIS
    Safe uninstaller for win-boost with strict path validation (PS 2.0-7+).
#>
param(
    [switch]$Purge,
    [switch]$DryRun,
    [switch]$Help
)

if ($Help) {
    Write-Host "Usage: .\uninstall.ps1 [-Purge] [-DryRun]"
    Write-Host "  -Purge   Remove %USERPROFILE%\.win-boost state, downloads & baseline"
    Write-Host "  -DryRun  Show what would be removed without deleting"
    exit 0
}

function Test-SafeUserPath {
    param([string]$Target, [string]$ProfileRoot)
    if ([string]::IsNullOrEmpty($ProfileRoot) -or $ProfileRoot.Length -lt 4) {
        Write-Host "[FAIL] Invalid USERPROFILE: '$ProfileRoot'" -ForegroundColor Red
        return $false
    }
    if ([string]::IsNullOrEmpty($Target) -or $Target -eq $ProfileRoot -or $Target -match "^[A-Za-z]:\\?$") {
        Write-Host "[FAIL] Refusing unsafe path: '$Target'" -ForegroundColor Red
        return $false
    }
    if ($Target -like "*..*") {
        Write-Host "[FAIL] Refusing path containing '..': '$Target'" -ForegroundColor Red
        return $false
    }
    $fullTarget = [System.IO.Path]::GetFullPath($Target).TrimEnd('\')
    $fullRoot   = [System.IO.Path]::GetFullPath($ProfileRoot).TrimEnd('\') + '\'
    if (-not $fullTarget.StartsWith($fullRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "[FAIL] Path '$fullTarget' is outside '$fullRoot'" -ForegroundColor Red
        return $false
    }
    return $true
}

$stateDir = if ($env:WIN_BOOST_STATE_DIR) { $env:WIN_BOOST_STATE_DIR } else { Join-Path $env:USERPROFILE ".win-boost" }

if (-not $Purge) {
    Write-Host "[INFO] State & baseline preserved at $stateDir (pass -Purge to remove)." -ForegroundColor Cyan
    exit 0
}

if (-not (Test-SafeUserPath -Target $stateDir -ProfileRoot $env:USERPROFILE)) {
    exit 1
}

if (-not (Test-Path -LiteralPath $stateDir)) {
    Write-Host "[SKIP] Not found: $stateDir" -ForegroundColor Yellow
    exit 0
}

if ($DryRun) {
    Write-Host "[dry-run] Remove-Item -LiteralPath '$stateDir' -Recurse -Force" -ForegroundColor DarkGray
} else {
    Remove-Item -LiteralPath $stateDir -Recurse -Force
    Write-Host "[OK] Removed $stateDir" -ForegroundColor Green
}
exit 0
