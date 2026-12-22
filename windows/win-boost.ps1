<#
.SYNOPSIS
    win-boost - MakuTweaker-style interactive system tweaker, cleaner & setup tool
    for Windows 7 (32-bit x86 / 64-bit x64), Windows 8, 8.1, 10, and 11.

.DESCRIPTION
    Compatible with Windows PowerShell 2.0, 5.1, and PowerShell 7+.
    Automatically detects Windows version and CPU architecture (x86/x64/ARM64),
    gates unsupported tweaks, chooses compatible package/library versions per OS
    and architecture, and saves a one-time baseline for exact rollback.

.EXAMPLE
    .\win-boost.ps1
    .\win-boost.ps1 -DryRun -Preset Developer
    .\win-boost.ps1 -DryRun -SimOS Win7 -SimArch x86 -Preset Full
    .\win-boost.ps1 -Restore
#>
param(
    [switch]$DryRun,
    [ValidateSet("", "Cleanup", "Minimal", "Developer", "Full", "None")]
    [string]$Preset = "",
    [string[]]$Items = @(),
    [switch]$Restore,
    [switch]$Status,
    [switch]$NonInteractive,
    [ValidateSet("", "Win7", "Win8", "Win81", "Win10", "Win11")]
    [string]$SimOS = "",
    [ValidateSet("", "x86", "x64", "ARM64")]
    [string]$SimArch = "",
    [switch]$Help
)

$ErrorActionPreference = "Continue"
$script:Version = "1.0.0"

# Paths (PS 2.0+ safe)
$script:StateDir = if ($env:WIN_BOOST_STATE_DIR) { $env:WIN_BOOST_STATE_DIR } else { Join-Path $env:USERPROFILE ".win-boost" }
$script:BaselineFile = Join-Path $script:StateDir "baseline.tsv"
$script:RestorePointMarker = Join-Path $script:StateDir "restore-point.marker"
$script:DownloadDir = Join-Path $script:StateDir "downloads"

# Counters
$script:Succeeded = 0
$script:Skipped = 0
$script:Failed = 0

# Environment info populated by Detect-Environment
$script:DetectedOS = "Win10"
$script:OsLabel = "Windows 10"
$script:OsRank = 100
$script:OsBuild = 0
$script:DetectedArch = "x64"
$script:PsVersion = $PSVersionTable.PSVersion.Major
$script:IsAdmin = $false
$script:IsSimulated = $false

function Write-Info { param([string]$Msg) Write-Host "[INFO] $Msg" -ForegroundColor Cyan }
function Write-Ok   { param([string]$Msg) Write-Host "[OK]   $Msg" -ForegroundColor Green }
function Write-Skip { param([string]$Msg) Write-Host "[SKIP] $Msg" -ForegroundColor Yellow }
function Write-Fail { param([string]$Msg) Write-Host "[FAIL] $Msg" -ForegroundColor Red }

function Show-Help {
    Write-Host "win-boost v$script:Version - Interactive Windows Tweaker (Win 7 x86/x64 -> Win 11)"
    Write-Host ""
    Write-Host "Usage:"
    Write-Host "  .\win-boost.ps1 [options]"
    Write-Host ""
    Write-Host "Options:"
    Write-Host "  -Preset <Name>     Cleanup, Minimal, Developer, Full, None"
    Write-Host "  -Items <id,...>    Item numbers or IDs to run"
    Write-Host "  -DryRun            Preview actions without modifying the system"
    Write-Host "  -NonInteractive    Skip confirmation prompts"
    Write-Host "  -Restore           Restore exact original pre-tweaker baseline"
    Write-Host "  -Status            Show detected OS, architecture, PS version & baseline"
    Write-Host "  -SimOS <OS>        Simulate OS for dry-run/testing (Win7|Win8|Win81|Win10|Win11)"
    Write-Host "  -SimArch <Arch>    Simulate CPU arch (x86|x64|ARM64)"
    Write-Host "  -Help              Show this help"
}

function Get-OsRank {
    param([string]$OsCode)
    switch ($OsCode) {
        "Win7"  { return 61 }
        "Win8"  { return 62 }
        "Win81" { return 63 }
        "Win10" { return 100 }
        "Win11" { return 110 }
        default { return 0 }
    }
}

function Get-OsFriendlyName {
    param([string]$OsCode)
    switch ($OsCode) {
        "Win7"  { return "Windows 7" }
        "Win8"  { return "Windows 8" }
        "Win81" { return "Windows 8.1" }
        "Win10" { return "Windows 10" }
        "Win11" { return "Windows 11" }
        default { return "Unknown Windows" }
    }
}

function Detect-Environment {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object Security.Principal.WindowsPrincipal($id)
        $script:IsAdmin = $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        $script:IsAdmin = $false
    }

    if ($SimArch -ne "") {
        $script:DetectedArch = $SimArch
        $script:IsSimulated = $true
    } else {
        $archRaw = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
        if ($archRaw -match "ARM64") {
            $script:DetectedArch = "ARM64"
        } elseif ($archRaw -match "64") {
            $script:DetectedArch = "x64"
        } elseif ([IntPtr]::Size -eq 8) {
            $script:DetectedArch = "x64"
        } else {
            $script:DetectedArch = "x86"
        }
    }

    if ($SimOS -ne "") {
        $script:DetectedOS = $SimOS
        $script:OsRank = Get-OsRank $SimOS
        $script:OsLabel = Get-OsFriendlyName $SimOS
        $script:IsSimulated = $true
        return
    }

    $major = [System.Environment]::OSVersion.Version.Major
    $minor = [System.Environment]::OSVersion.Version.Minor
    $build = [System.Environment]::OSVersion.Version.Build

    try {
        $cvPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
        $cv = Get-ItemProperty -Path $cvPath -ErrorAction SilentlyContinue
        if ($cv) {
            if ($cv.CurrentMajorVersionNumber) { $major = [int]$cv.CurrentMajorVersionNumber }
            if ($null -ne $cv.CurrentMinorVersionNumber) { $minor = [int]$cv.CurrentMinorVersionNumber }
            if ($cv.CurrentBuildNumber) { $build = [int]$cv.CurrentBuildNumber }
        }
    } catch { }

    $script:OsBuild = $build
    if ($major -ge 10) {
        if ($build -ge 22000) {
            $script:DetectedOS = "Win11"
        } else {
            $script:DetectedOS = "Win10"
        }
    } elseif ($major -eq 6 -and $minor -eq 3) {
        $script:DetectedOS = "Win81"
    } elseif ($major -eq 6 -and $minor -eq 2) {
        $script:DetectedOS = "Win8"
    } else {
        $script:DetectedOS = "Win7"
    }
    $script:OsRank = Get-OsRank $script:DetectedOS
    $script:OsLabel = Get-OsFriendlyName $script:DetectedOS
}

function Encode-B64 {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    return [System.Convert]::ToBase64String($bytes)
}

function Decode-B64 {
    param([string]$B64)
    if ([string]::IsNullOrEmpty($B64)) { return "" }
    $bytes = [System.Convert]::FromBase64String($B64)
    return [System.Text.Encoding]::UTF8.GetString($bytes)
}

function Ensure-StateDir {
    if ($DryRun) { return $true }
    if (-not (Test-Path -LiteralPath $script:StateDir)) {
        New-Item -Path $script:StateDir -ItemType Directory -Force | Out-Null
    }
    if (-not (Test-Path -LiteralPath $script:BaselineFile)) {
        $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        $header = @(
            "# win-boost baseline (created once; do not edit manually)"
            ("META`tversion`t" + $script:Version)
            ("META`tcreated_at`t" + $ts)
            ("META`tos`t" + $script:DetectedOS)
            ("META`tarch`t" + $script:DetectedArch)
        )
        [System.IO.File]::WriteAllLines($script:BaselineFile, $header, [System.Text.Encoding]::UTF8)
    }
    return $true
}

function Try-CreateRestorePoint {
    if ($DryRun) { return }
    if (-not $script:IsAdmin) { return }
    if (Test-Path -LiteralPath $script:RestorePointMarker) { return }
    Ensure-StateDir | Out-Null
    try {
        if (Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue) {
            Write-Info "Creating Windows System Restore point..."
            Checkpoint-Computer -Description "win-boost baseline" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
            [System.IO.File]::WriteAllText($script:RestorePointMarker, (Get-Date).ToString("o"))
            Write-Ok "System Restore point created."
        }
    } catch {
        Write-Skip "Could not create System Restore point (System Protection may be disabled or throttled): $($_.Exception.Message)"
    }
}

function Test-BaselineHasEntry {
    param([string]$RecordType, [string]$Key1, [string]$Key2)
    if (-not (Test-Path -LiteralPath $script:BaselineFile)) { return $false }
    $lines = [System.IO.File]::ReadAllLines($script:BaselineFile, [System.Text.Encoding]::UTF8)
    foreach ($line in $lines) {
        if ($line.StartsWith("#") -or [string]::IsNullOrEmpty($line)) { continue }
        $parts = $line.Split("`t")
        if ($RecordType -eq "META" -and $parts.Length -ge 3 -and $parts[0] -eq "META" -and $parts[1] -eq $Key1) {
            return $true
        }
        if ($RecordType -eq "REG" -and $parts.Length -ge 7 -and $parts[0] -eq "REG" -and $parts[1] -eq $Key1 -and $parts[2] -eq $Key2) {
            return $true
        }
    }
    return $false
}

function Append-BaselineLine {
    param([string]$Line)
    Ensure-StateDir | Out-Null
    $sw = New-Object System.IO.StreamWriter($script:BaselineFile, $true, [System.Text.Encoding]::UTF8)
    try {
        $sw.WriteLine($Line)
    } finally {
        $sw.Close()
    }
}

function Convert-PsRegPathToNet {
    param([string]$PsPath)
    if ($PsPath -like "HKCU:\*") {
        return @([Microsoft.Win32.Registry]::CurrentUser, $PsPath.Substring(6))
    } elseif ($PsPath -like "HKLM:\*") {
        return @([Microsoft.Win32.Registry]::LocalMachine, $PsPath.Substring(6))
    }
    throw "Unsupported registry hive in path: $PsPath"
}

function Capture-RegistryBaseline {
    param([string]$Path, [string]$Name)
    if ($DryRun) { return }
    Ensure-StateDir | Out-Null
    if (Test-BaselineHasEntry -RecordType "REG" -Key1 $Path -Key2 $Name) {
        return
    }

    $netInfo = Convert-PsRegPathToNet $Path
    $hive = $netInfo[0]
    $subPath = $netInfo[1]
    $keyExisted = "0"
    $valExisted = "0"
    $kindStr = "None"
    $b64Val = ""

    $regKey = $null
    try {
        $regKey = $hive.OpenSubKey($subPath, $false)
        if ($null -ne $regKey) {
            $keyExisted = "1"
            $dotNetName = if ($Name -eq "(default)") { "" } else { $Name }
            $val = $regKey.GetValue($dotNetName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -ne $val) {
                $valExisted = "1"
                $kind = $regKey.GetValueKind($dotNetName)
                $kindStr = $kind.ToString()
                if ($kind -eq [Microsoft.Win32.RegistryValueKind]::Binary) {
                    $b64Val = [System.Convert]::ToBase64String([byte[]]$val)
                } elseif ($kind -eq [Microsoft.Win32.RegistryValueKind]::MultiString) {
                    $b64Val = Encode-B64 ([string]::Join("`n", [string[]]$val))
                } else {
                    $b64Val = Encode-B64 ([string]$val)
                }
            }
        }
    } finally {
        if ($null -ne $regKey) { $regKey.Close() }
    }

    $line = ("REG`t{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f $Path, $Name, $keyExisted, $valExisted, $kindStr, $b64Val)
    Append-BaselineLine $line
}

function Set-RegValueSafe {
    param(
        [string]$Path,
        [string]$Name,
        [object]$Value,
        [string]$Kind = "DWord"
    )
    if ($DryRun) {
        Write-Host ("  [dry-run] Set-Reg {0} :: {1} = {2} ({3})" -f $Path, $Name, $Value, $Kind) -ForegroundColor DarkGray
        return $true
    }
    Capture-RegistryBaseline -Path $Path -Name $Name
    $netInfo = Convert-PsRegPathToNet $Path
    $hive = $netInfo[0]
    $subPath = $netInfo[1]
    $regKey = $null
    try {
        $regKey = $hive.CreateSubKey($subPath)
        if ($null -eq $regKey) { throw "Cannot open/create key $Path" }
        $dotNetName = if ($Name -eq "(default)") { "" } else { $Name }
        $regKind = [Microsoft.Win32.RegistryValueKind]::Parse([Microsoft.Win32.RegistryValueKind], $Kind)
        if ($regKind -eq [Microsoft.Win32.RegistryValueKind]::DWord) {
            $regKey.SetValue($dotNetName, [int]$Value, $regKind)
        } elseif ($regKind -eq [Microsoft.Win32.RegistryValueKind]::QWord) {
            $regKey.SetValue($dotNetName, [long]$Value, $regKind)
        } else {
            $regKey.SetValue($dotNetName, [string]$Value, $regKind)
        }
        return $true
    } catch {
        Write-Fail ("Registry write failed for {0}::{1}: {2}" -f $Path, $Name, $_.Exception.Message)
        return $false
    } finally {
        if ($null -ne $regKey) { $regKey.Close() }
    }
}

function Capture-PowerPlanBaseline {
    if ($DryRun) { return }
    Ensure-StateDir | Out-Null
    if (Test-BaselineHasEntry -RecordType "META" -Key1 "power_plan_guid" -Key2 "") { return }
    try {
        $out = & powercfg /getactivescheme 2>$null
        if ($out -match "([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})") {
            Append-BaselineLine ("META`tpower_plan_guid`t" + $Matches[1])
        }
    } catch { }
}

$script:SafeUwpAllowlist = @(
    "Microsoft.BingNews",
    "Microsoft.BingWeather",
    "Microsoft.GamingApp",
    "Microsoft.GetHelp",
    "Microsoft.Getstarted",
    "Microsoft.MicrosoftSolitaireCollection",
    "Microsoft.People",
    "Microsoft.WindowsFeedbackHub",
    "Microsoft.ZuneMusic",
    "Microsoft.ZuneVideo",
    "Clipchamp.Clipchamp",
    "Microsoft.Todos"
)

$script:ProtectedUwpPatterns = @(
    "Microsoft.WindowsStore*",
    "Microsoft.StorePurchaseApp*",
    "Microsoft.DesktopAppInstaller*",
    "Microsoft.SecHealthUI*",
    "Microsoft.Windows.SecHealthUI*",
    "Microsoft.VCLibs*",
    "Microsoft.UI.Xaml*",
    "Microsoft.NET*",
    "Windows.*"
)

function Test-UwpProtected {
    param([string]$PkgName)
    foreach ($pat in $script:ProtectedUwpPatterns) {
        if ($PkgName -like $pat) { return $true }
    }
    return $false
}

$script:AppCatalog = @{
    "app_vcredist" = @{
        Name        = "Visual C++ Redistributable (2015-2022)"
        WingetX64   = "Microsoft.VCRedist.2015+.x64"
        WingetX86   = "Microsoft.VCRedist.2015+.x86"
        WingetARM64 = "Microsoft.VCRedist.2015+.arm64"
        LegacyX64   = "https://aka.ms/vs/17/release/vc_redist.x64.exe"
        LegacyX86   = "https://aka.ms/vs/17/release/vc_redist.x86.exe"
        LegacyArgs  = "/install /quiet /norestart"
        LegacyNote  = "Official Microsoft VC++ 2015-2022 Redistributable (supports Win 7 SP1+)"
    }
    "app_7zip" = @{
        Name        = "7-Zip"
        WingetX64   = "7zip.7zip"
        WingetX86   = "7zip.7zip"
        WingetARM64 = "7zip.7zip"
        LegacyX64   = "https://www.7-zip.org/a/7z2409-x64.exe"
        LegacyX86   = "https://www.7-zip.org/a/7z2409.exe"
        LegacyArgs  = "/S"
        LegacyNote  = "Official 7-Zip installer (supports Win 7 x86/x64+)"
    }
    "app_notepadpp" = @{
        Name        = "Notepad++"
        WingetX64   = "Notepad++.Notepad++"
        WingetX86   = "Notepad++.Notepad++"
        WingetARM64 = "Notepad++.Notepad++"
        LegacyX64   = "https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.6.9/npp.8.6.9.Installer.x64.exe"
        LegacyX86   = "https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.6.9/npp.8.6.9.Installer.exe"
        LegacyArgs  = "/S"
        LegacyNote  = "Notepad++ 8.6.9 official installer (supports Win 7 x86/x64+)"
    }
    "app_vlc" = @{
        Name        = "VLC Media Player"
        WingetX64   = "VideoLAN.VLC"
        WingetX86   = "VideoLAN.VLC"
        WingetARM64 = "VideoLAN.VLC"
        LegacyX64   = "https://get.videolan.org/vlc/3.0.21/win64/vlc-3.0.21-win64.exe"
        LegacyX86   = "https://get.videolan.org/vlc/3.0.21/win32/vlc-3.0.21-win32.exe"
        LegacyArgs  = "/S"
        LegacyNote  = "VLC 3.0.21 official installer (supports Win 7 SP1 x86/x64+)"
    }
    "app_git" = @{
        Name        = "Git for Windows"
        WingetX64   = "Git.Git"
        WingetX86   = "Git.Git"
        WingetARM64 = "Git.Git"
        LegacyX64   = "https://github.com/git-for-windows/git/releases/download/v2.46.2.windows.1/Git-2.46.2-64-bit.exe"
        LegacyX86   = "https://github.com/git-for-windows/git/releases/download/v2.46.2.windows.1/Git-2.46.2-32-bit.exe"
        LegacyArgs  = "/VERYSILENT /NORESTART"
        LegacyNote  = "Git 2.46.2 legacy build (last Win 7/8 compatible branch, x86/x64)"
    }
    "app_python" = @{
        Name        = "Python 3"
        WingetX64   = "Python.Python.3.12"
        WingetX86   = "Python.Python.3.12"
        WingetARM64 = "Python.Python.3.12"
        LegacyX64   = "https://www.python.org/ftp/python/3.8.10/python-3.8.10-amd64.exe"
        LegacyX86   = "https://www.python.org/ftp/python/3.8.10/python-3.8.10.exe"
        LegacyArgs  = "/quiet InstallAllUsers=0 PrependPath=1"
        LegacyNote  = "Python 3.8.10 (last official Python 3 release supporting Windows 7 x86/x64)"
    }
    "app_nodejs" = @{
        Name        = "Node.js LTS"
        WingetX64   = "OpenJS.NodeJS.LTS"
        WingetX86   = "OpenJS.NodeJS.LTS"
        WingetARM64 = "OpenJS.NodeJS.LTS"
    }
    "app_vscode" = @{
        Name        = "Visual Studio Code"
        WingetX64   = "Microsoft.VisualStudioCode"
        WingetX86   = "Microsoft.VisualStudioCode"
        WingetARM64 = "Microsoft.VisualStudioCode"
    }
    "app_terminal" = @{
        Name        = "Windows Terminal"
        WingetX64   = "Microsoft.WindowsTerminal"
        WingetX86   = "Microsoft.WindowsTerminal"
        WingetARM64 = "Microsoft.WindowsTerminal"
    }
    "app_powertoys" = @{
        Name        = "Microsoft PowerToys"
        WingetX64   = "Microsoft.PowerToys"
        WingetARM64 = "Microsoft.PowerToys"
    }
}

function Enable-Tls12Safe {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
    } catch { }
}

function Install-AppItem {
    param([string]$ItemId)
    $meta = $script:AppCatalog[$ItemId]
    if (-not $meta) {
        Write-Fail "Unknown app item: $ItemId"
        return 1
    }

    if ($script:OsRank -ge 100) {
        $wgId = switch ($script:DetectedArch) {
            "x86"   { $meta.WingetX86 }
            "ARM64" { $meta.WingetARM64 }
            default { $meta.WingetX64 }
        }
        if ([string]::IsNullOrEmpty($wgId)) {
            Write-Skip ("{0} is not available for {1} ({2})." -f $meta.Name, $script:OsLabel, $script:DetectedArch)
            return 10
        }
        $wgArch = switch ($script:DetectedArch) {
            "x86"   { "x86" }
            "ARM64" { "arm64" }
            default { "x64" }
        }
        if ($DryRun) {
            Write-Host ("  [dry-run] winget install --id {0} --exact --architecture {1} --accept-package-agreements --accept-source-agreements" -f $wgId, $wgArch) -ForegroundColor DarkGray
            return 0
        }
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            Write-Skip "winget is not installed. Install 'App Installer' from Microsoft Store and retry."
            return 10
        }
        & winget install --id $wgId --exact --architecture $wgArch --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189) {
            return 0
        }
        Write-Fail ("winget install failed for {0} (exit {1})" -f $wgId, $LASTEXITCODE)
        return 1
    }

    $url = if ($script:DetectedArch -eq "x86") { $meta.LegacyX86 } else { $meta.LegacyX64 }
    if ([string]::IsNullOrEmpty($url)) {
        Write-Skip ("{0} is not supported on {1} ({2})." -f $meta.Name, $script:OsLabel, $script:DetectedArch)
        return 10
    }
    Write-Info ("Legacy catalog ({0} {1}): {2}" -f $script:OsLabel, $script:DetectedArch, $meta.LegacyNote)
    if ($DryRun) {
        Write-Host ("  [dry-run] Download {0} -> run {1}" -f $url, $meta.LegacyArgs) -ForegroundColor DarkGray
        return 0
    }

    Ensure-StateDir | Out-Null
    if (-not (Test-Path -LiteralPath $script:DownloadDir)) {
        New-Item -Path $script:DownloadDir -ItemType Directory -Force | Out-Null
    }
    $fileName = [System.IO.Path]::GetFileName($url)
    $dest = Join-Path $script:DownloadDir $fileName
    Enable-Tls12Safe
    $wc = New-Object System.Net.WebClient
    try {
        Write-Info "Downloading $url ..."
        $wc.DownloadFile($url, $dest)
    } catch {
        Write-Fail ("Download failed (on Win 7 ensure TLS 1.2 update KB3140245 is installed): {0}" -f $_.Exception.Message)
        return 1
    } finally {
        $wc.Dispose()
    }

    try {
        $proc = Start-Process -FilePath $dest -ArgumentList $meta.LegacyArgs -Wait -PassThru
        if ($proc.ExitCode -eq 0 -or $proc.ExitCode -eq 3010) {
            return 0
        }
        Write-Fail ("Installer exited with code {0}" -f $proc.ExitCode)
        return 1
    } catch {
        Write-Fail ("Failed to run installer {0}: {1}" -f $dest, $_.Exception.Message)
        return 1
    }
}

function New-TweakItem {
    param(
        [string]$Id,
        [int]$Category,
        [string]$Label,
        [string]$MinOS = "Win7",
        [string[]]$Arches = @("x86", "x64", "ARM64"),
        [bool]$Admin = $false,
        [bool]$OptIn = $false
    )
    return New-Object PSObject -Property @{
        Id       = $Id
        Category = $Category
        Label    = $Label
        MinOS    = $MinOS
        Arches   = $Arches
        Admin    = $Admin
        OptIn    = $OptIn
        Selected = $false
    }
}

$script:CategoryNames = @{
    1 = "Junk & Cache Cleanup"
    2 = "Privacy & Debloat"
    3 = "Explorer & UI"
    4 = "Performance"
    5 = "Apps, Libraries & Dev Tools"
}

$script:TweakItems = @(
    (New-TweakItem "clean_user_temp"   1 "Clean user %TEMP% folder"                                      "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "clean_win_temp"    1 "Clean C:\Windows\Temp (Admin)"                                 "Win7"  @("x86","x64","ARM64") $true  $false),
    (New-TweakItem "clean_thumbs"      1 "Clean Explorer thumbnail cache"                                "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "clean_recycle_bin" 1 "Empty Recycle Bin"                                             "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "clean_wu_cache"    1 "Clean Windows Update download cache (Admin, opt-in)"           "Win7"  @("x86","x64","ARM64") $true  $true),
    (New-TweakItem "flush_dns"         1 "Flush DNS resolver cache"                                      "Win7"  @("x86","x64","ARM64") $false $false),

    (New-TweakItem "priv_telemetry"    2 "Disable diagnostic telemetry policy (Admin)"                   "Win10" @("x86","x64","ARM64") $true  $false),
    (New-TweakItem "priv_start_ads"    2 "Disable Start menu ads & app suggestions"                      "Win10" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "priv_lock_tips"    2 "Disable lock screen tips & Spotlight suggestions"              "Win10" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "priv_bing_start"   2 "Disable Bing web search in Start menu"                         "Win10" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "priv_uwp_bloat"    2 "Remove optional UWP bloatware (safe allowlist, opt-in)"        "Win10" @("x86","x64","ARM64") $false $true),

    (New-TweakItem "ui_file_ext"       3 "Show file extensions in Explorer"                              "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "ui_hidden_files"   3 "Show hidden files in Explorer"                                 "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "ui_sticky_keys"    3 "Disable Sticky Keys prompt"                                    "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "ui_dark_mode"      3 "Enable Dark Mode (Apps & System)"                              "Win10" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "ui_classic_menu"   3 "Restore classic Windows 11 context menu"                       "Win11" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "ui_taskbar_clean"  3 "Hide Windows 11 Taskbar Widgets & Chat"                        "Win11" @("x86","x64","ARM64") $false $false),

    (New-TweakItem "perf_power_plan"   4 "Switch to High Performance power plan"                         "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "perf_menu_delay"   4 "Reduce menu show delay (MenuShowDelay=100)"                    "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "perf_gamedvr"      4 "Disable GameDVR background capture"                            "Win10" @("x86","x64","ARM64") $false $false),

    (New-TweakItem "app_vcredist"      5 "Install Visual C++ Redistributable (x86/x64/ARM64)"            "Win7"  @("x86","x64","ARM64") $true  $false),
    (New-TweakItem "app_7zip"          5 "Install 7-Zip (winget / Win 7 official x86/x64)"               "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "app_notepadpp"     5 "Install Notepad++ (winget / Win 7 official x86/x64)"           "Win7"  @("x86","x64")         $false $false),
    (New-TweakItem "app_vlc"           5 "Install VLC Media Player (winget / Win 7 official x86/x64)"    "Win7"  @("x86","x64")         $false $false),
    (New-TweakItem "app_git"           5 "Install Git (winget / Win 7 legacy 2.46.2 x86/x64)"            "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "app_python"        5 "Install Python 3 (3.12 on Win10/11; 3.8.10 on Win7/8)"         "Win7"  @("x86","x64","ARM64") $false $false),
    (New-TweakItem "app_nodejs"        5 "Install Node.js LTS (winget)"                                  "Win10" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "app_vscode"        5 "Install VS Code (winget)"                                      "Win10" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "app_terminal"      5 "Install Windows Terminal (winget)"                             "Win10" @("x86","x64","ARM64") $false $false),
    (New-TweakItem "app_powertoys"     5 "Install Microsoft PowerToys (winget, 64-bit only)"             "Win10" @("x64","ARM64")       $false $false)
)

function Test-ItemSupported {
    param($Item)
    $minRank = Get-OsRank $Item.MinOS
    if ($script:OsRank -lt $minRank) { return $false }
    if ($Item.Arches -notcontains $script:DetectedArch) { return $false }
    return $true
}

function Get-UnsupportedReason {
    param($Item)
    $minRank = Get-OsRank $Item.MinOS
    if ($script:OsRank -lt $minRank) {
        return ("requires {0}+" -f (Get-OsFriendlyName $Item.MinOS))
    }
    if ($Item.Arches -notcontains $script:DetectedArch) {
        return ("unsupported on {0}" -f $script:DetectedArch)
    }
    return ""
}

function Clear-DirContentsSafe {
    param([string]$TargetDir)
    if ([string]::IsNullOrEmpty($TargetDir) -or -not (Test-Path -LiteralPath $TargetDir)) {
        Write-Skip "Directory not found: $TargetDir"
        return 10
    }
    if ($DryRun) {
        Write-Host "  [dry-run] Clean contents of $TargetDir" -ForegroundColor DarkGray
        return 0
    }
    $removed = 0
    $locked = 0
    Get-ChildItem -LiteralPath $TargetDir -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
            $removed++
        } catch {
            $locked++
        }
    }
    Write-Info ("Cleaned {0} item(s) in {1} ({2} in-use skipped)" -f $removed, $TargetDir, $locked)
    return 0
}

function Invoke-Tweak {
    param($Item)

    if (-not (Test-ItemSupported $Item)) {
        Write-Skip ("{0} skipped ({1})" -f $Item.Id, (Get-UnsupportedReason $Item))
        return 10
    }

    if ($Item.Admin -and (-not $script:IsAdmin) -and (-not $DryRun)) {
        Write-Skip ("{0} requires Administrator privileges" -f $Item.Id)
        return 10
    }

    switch ($Item.Id) {
        "clean_user_temp" { return (Clear-DirContentsSafe $env:TEMP) }
        "clean_win_temp"  { return (Clear-DirContentsSafe (Join-Path $env:SystemRoot "Temp")) }
        "clean_thumbs" {
            $dir = Join-Path $env:LOCALAPPDATA "Microsoft\Windows\Explorer"
            if (-not (Test-Path -LiteralPath $dir)) { Write-Skip "Explorer cache folder missing"; return 10 }
            if ($DryRun) {
                Write-Host "  [dry-run] Remove thumbcache_*.db in $dir" -ForegroundColor DarkGray
                return 0
            }
            $cnt = 0
            Get-ChildItem -LiteralPath $dir -Filter "thumbcache_*.db" -Force -ErrorAction SilentlyContinue | ForEach-Object {
                try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; $cnt++ } catch { }
            }
            Write-Info "Removed $cnt thumbnail cache file(s)."
            return 0
        }
        "clean_recycle_bin" {
            if ($DryRun) {
                Write-Host "  [dry-run] Empty Recycle Bin" -ForegroundColor DarkGray
                return 0
            }
            try {
                if (Get-Command Clear-RecycleBin -ErrorAction SilentlyContinue) {
                    Clear-RecycleBin -Force -ErrorAction Stop
                } else {
                    $shell = New-Object -ComObject Shell.Application
                    $rb = $shell.Namespace(0xA)
                    if ($rb) {
                        $rb.Items() | ForEach-Object { Remove-Item -LiteralPath $_.Path -Recurse -Force -ErrorAction SilentlyContinue }
                    }
                }
                return 0
            } catch {
                Write-Fail ("Recycle Bin cleanup failed: {0}" -f $_.Exception.Message)
                return 1
            }
        }
        "clean_wu_cache" {
            $wuDir = Join-Path $env:SystemRoot "SoftwareDistribution\Download"
            if ($DryRun) {
                Write-Host "  [dry-run] Stop wuauserv -> clean $wuDir -> start wuauserv" -ForegroundColor DarkGray
                return 0
            }
            try {
                Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
                $rc = Clear-DirContentsSafe $wuDir
                Start-Service -Name wuauserv -ErrorAction SilentlyContinue
                return $rc
            } catch {
                Write-Fail ("Windows Update cache cleanup failed: {0}" -f $_.Exception.Message)
                return 1
            }
        }
        "flush_dns" {
            if ($DryRun) {
                Write-Host "  [dry-run] ipconfig /flushdns" -ForegroundColor DarkGray
                return 0
            }
            & ipconfig /flushdns | Out-Null
            if ($LASTEXITCODE -eq 0) { return 0 } else { return 1 }
        }
        "priv_telemetry" {
            $ok = Set-RegValueSafe "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection" "AllowTelemetry" 0 "DWord"
            if ($ok) { return 0 } else { return 1 }
        }
        "priv_start_ads" {
            $p = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
            $ok1 = Set-RegValueSafe $p "SystemPaneSuggestionsEnabled" 0 "DWord"
            $ok2 = Set-RegValueSafe $p "SubscribedContent-338388Enabled" 0 "DWord"
            $ok3 = Set-RegValueSafe $p "SilentInstalledAppsEnabled" 0 "DWord"
            if ($ok1 -and $ok2 -and $ok3) { return 0 } else { return 1 }
        }
        "priv_lock_tips" {
            $p = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
            $ok1 = Set-RegValueSafe $p "RotatingLockScreenOverlayEnabled" 0 "DWord"
            $ok2 = Set-RegValueSafe $p "SubscribedContent-338387Enabled" 0 "DWord"
            if ($ok1 -and $ok2) { return 0 } else { return 1 }
        }
        "priv_bing_start" {
            $ok1 = Set-RegValueSafe "HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer" "DisableSearchBoxSuggestions" 1 "DWord"
            $ok2 = Set-RegValueSafe "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Search" "BingSearchEnabled" 0 "DWord"
            if ($ok1 -and $ok2) { return 0 } else { return 1 }
        }
        "priv_uwp_bloat" {
            if ($DryRun) {
                Write-Host ("  [dry-run] Remove allowlisted UWP apps: {0}" -f ($script:SafeUwpAllowlist -join ", ")) -ForegroundColor DarkGray
                return 0
            }
            if (-not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
                Write-Skip "Get-AppxPackage not available on this OS"
                return 10
            }
            $removed = 0
            $hadErr = $false
            foreach ($app in $script:SafeUwpAllowlist) {
                if (Test-UwpProtected $app) { continue }
                $pkgs = Get-AppxPackage -Name $app -ErrorAction SilentlyContinue
                foreach ($pkg in $pkgs) {
                    if (Test-UwpProtected $pkg.Name) { continue }
                    try {
                        Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                        $removed++
                    } catch {
                        Write-Fail ("Failed to remove {0}: {1}" -f $pkg.Name, $_.Exception.Message)
                        $hadErr = $true
                    }
                }
            }
            Write-Info "Removed $removed optional UWP package(s)."
            if ($hadErr) { return 1 } else { return 0 }
        }
        "ui_file_ext" {
            $ok = Set-RegValueSafe "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced" "HideFileExt" 0 "DWord"
            if ($ok) { return 0 } else { return 1 }
        }
        "ui_hidden_files" {
            $ok = Set-RegValueSafe "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced" "Hidden" 1 "DWord"
            if ($ok) { return 0 } else { return 1 }
        }
        "ui_sticky_keys" {
            $ok = Set-RegValueSafe "HKCU:\Control Panel\Accessibility\StickyKeys" "Flags" "506" "String"
            if ($ok) { return 0 } else { return 1 }
        }
        "ui_dark_mode" {
            $p = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize"
            $ok1 = Set-RegValueSafe $p "AppsUseLightTheme" 0 "DWord"
            $ok2 = Set-RegValueSafe $p "SystemUsesLightTheme" 0 "DWord"
            if ($ok1 -and $ok2) { return 0 } else { return 1 }
        }
        "ui_classic_menu" {
            $p = "HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32"
            $ok = Set-RegValueSafe $p "(default)" "" "String"
            if ($ok) { return 0 } else { return 1 }
        }
        "ui_taskbar_clean" {
            $p = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
            $ok1 = Set-RegValueSafe $p "TaskbarDa" 0 "DWord"
            $ok2 = Set-RegValueSafe $p "TaskbarMn" 0 "DWord"
            if ($ok1 -and $ok2) { return 0 } else { return 1 }
        }
        "perf_power_plan" {
            $hpGuid = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"
            if ($DryRun) {
                Write-Host "  [dry-run] powercfg /setactive $hpGuid" -ForegroundColor DarkGray
                return 0
            }
            Capture-PowerPlanBaseline
            & powercfg /setactive $hpGuid 2>$null
            if ($LASTEXITCODE -eq 0) { return 0 }
            Write-Skip "High Performance power plan not available on this device (Modern Standby?)"
            return 10
        }
        "perf_menu_delay" {
            $ok = Set-RegValueSafe "HKCU:\Control Panel\Desktop" "MenuShowDelay" "100" "String"
            if ($ok) { return 0 } else { return 1 }
        }
        "perf_gamedvr" {
            $ok1 = Set-RegValueSafe "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR" "AppCaptureEnabled" 0 "DWord"
            $ok2 = Set-RegValueSafe "HKCU:\System\GameConfigStore" "GameDVR_Enabled" 0 "DWord"
            if ($ok1 -and $ok2) { return 0 } else { return 1 }
        }
        default {
            if ($Item.Id -like "app_*") {
                return (Install-AppItem $Item.Id)
            }
            Write-Fail "No handler for item $($Item.Id)"
            return 1
        }
    }
}

function Invoke-Restore {
    $script:Succeeded = 0
    $script:Skipped = 0
    $script:Failed = 0

    if (-not (Test-Path -LiteralPath $script:BaselineFile)) {
        Write-Skip "No baseline found at $script:BaselineFile - nothing to restore."
        return $true
    }

    Write-Info "Restoring baseline from $script:BaselineFile [DryRun=$DryRun]"
    $lines = [System.IO.File]::ReadAllLines($script:BaselineFile, [System.Text.Encoding]::UTF8)

    foreach ($line in $lines) {
        if ($line.StartsWith("#") -or [string]::IsNullOrEmpty($line)) { continue }
        $parts = $line.Split("`t")
        if ($parts[0] -eq "META" -and $parts.Length -ge 3 -and $parts[1] -eq "power_plan_guid") {
            $origGuid = $parts[2]
            if ($DryRun) {
                Write-Host "  [dry-run] powercfg /setactive $origGuid" -ForegroundColor DarkGray
                $script:Succeeded++
            } else {
                & powercfg /setactive $origGuid 2>$null
                if ($LASTEXITCODE -eq 0) {
                    $script:Succeeded++
                    Write-Ok "Restored power plan $origGuid"
                } else {
                    $script:Failed++
                    Write-Fail "Failed to restore power plan $origGuid"
                }
            }
            continue
        }

        if ($parts[0] -ne "REG" -or $parts.Length -lt 7) { continue }
        $regPath    = $parts[1]
        $regName    = $parts[2]
        $keyExisted = ($parts[3] -eq "1")
        $valExisted = ($parts[4] -eq "1")
        $kindStr    = $parts[5]
        $b64Val     = $parts[6]

        if ($DryRun) {
            if ($valExisted) {
                Write-Host ("  [dry-run] Restore {0}::{1} ({2})" -f $regPath, $regName, $kindStr) -ForegroundColor DarkGray
            } else {
                Write-Host ("  [dry-run] Remove {0}::{1} (did not exist before)" -f $regPath, $regName) -ForegroundColor DarkGray
            }
            $script:Succeeded++
            continue
        }

        $netInfo = Convert-PsRegPathToNet $regPath
        $hive = $netInfo[0]
        $subPath = $netInfo[1]
        $dotNetName = if ($regName -eq "(default)") { "" } else { $regName }

        try {
            if ($valExisted) {
                $rk = $hive.CreateSubKey($subPath)
                $regKind = [Microsoft.Win32.RegistryValueKind]::Parse([Microsoft.Win32.RegistryValueKind], $kindStr)
                if ($regKind -eq [Microsoft.Win32.RegistryValueKind]::Binary) {
                    $rk.SetValue($dotNetName, [System.Convert]::FromBase64String($b64Val), $regKind)
                } elseif ($regKind -eq [Microsoft.Win32.RegistryValueKind]::MultiString) {
                    $arr = (Decode-B64 $b64Val).Split("`n")
                    $rk.SetValue($dotNetName, [string[]]$arr, $regKind)
                } elseif ($regKind -eq [Microsoft.Win32.RegistryValueKind]::DWord) {
                    $rk.SetValue($dotNetName, [int](Decode-B64 $b64Val), $regKind)
                } elseif ($regKind -eq [Microsoft.Win32.RegistryValueKind]::QWord) {
                    $rk.SetValue($dotNetName, [long](Decode-B64 $b64Val), $regKind)
                } else {
                    $rk.SetValue($dotNetName, (Decode-B64 $b64Val), $regKind)
                }
                $rk.Close()
                $script:Succeeded++
                Write-Ok ("Restored {0}::{1}" -f $regPath, $regName)
            } else {
                $rk = $hive.OpenSubKey($subPath, $true)
                if ($null -ne $rk) {
                    try { $rk.DeleteValue($dotNetName, $false) } catch { }
                    $isEmpty = ($rk.ValueCount -eq 0 -and $rk.SubKeyCount -eq 0)
                    $rk.Close()
                    if ((-not $keyExisted) -and $isEmpty) {
                        $hive.DeleteSubKey($subPath, $false)
                    }
                    $script:Succeeded++
                    Write-Ok ("Removed {0}::{1}" -f $regPath, $regName)
                } else {
                    $script:Skipped++
                }
            }
        } catch {
            $script:Failed++
            Write-Fail ("Restore failed for {0}::{1}: {2}" -f $regPath, $regName, $_.Exception.Message)
        }
    }

    Write-Host ("`nRestore summary: succeeded={0} skipped={1} failed={2}" -f $script:Succeeded, $script:Skipped, $script:Failed) -ForegroundColor White
    return ($script:Failed -eq 0)
}

function Apply-Preset {
    param([string]$Name)
    foreach ($it in $script:TweakItems) { $it.Selected = $false }

    $targets = @()
    switch ($Name.ToLower()) {
        "none" { $targets = @() }
        "cleanup" {
            $targets = @("clean_user_temp", "clean_win_temp", "clean_thumbs", "clean_recycle_bin", "flush_dns")
        }
        "minimal" {
            $targets = @("clean_user_temp", "clean_thumbs", "ui_file_ext", "ui_hidden_files", "ui_sticky_keys", "perf_menu_delay")
        }
        "developer" {
            $targets = @(
                "clean_user_temp", "clean_thumbs", "flush_dns",
                "priv_telemetry", "priv_start_ads", "priv_bing_start",
                "ui_file_ext", "ui_hidden_files", "ui_sticky_keys", "ui_dark_mode", "ui_classic_menu",
                "perf_power_plan", "perf_menu_delay", "perf_gamedvr",
                "app_vcredist", "app_7zip", "app_git", "app_python", "app_nodejs", "app_vscode", "app_terminal"
            )
        }
        "full" {
            foreach ($it in $script:TweakItems) {
                if (-not $it.OptIn) { $targets += $it.Id }
            }
        }
        default {
            Write-Fail "Unknown preset: $Name"
            return $false
        }
    }

    foreach ($it in $script:TweakItems) {
        if (($targets -contains $it.Id) -and (Test-ItemSupported $it)) {
            $it.Selected = $true
        }
    }
    return $true
}

function Select-ItemsList {
    param([string[]]$List)
    $flat = @()
    foreach ($entry in $List) {
        $flat += ($entry -split ",")
    }
    foreach ($raw in $flat) {
        $tok = $raw.Trim()
        if ([string]::IsNullOrEmpty($tok)) { continue }
        if ($tok -match "^\d+$") {
            $idx = [int]$tok - 1
            if ($idx -ge 0 -and $idx -lt $script:TweakItems.Count) {
                $script:TweakItems[$idx].Selected = $true
            } else {
                Write-Fail "Item number out of range: $tok"
                return $false
            }
        } else {
            $found = $false
            foreach ($it in $script:TweakItems) {
                if ($it.Id -eq $tok) { $it.Selected = $true; $found = $true; break }
            }
            if (-not $found) {
                Write-Fail "Unknown item ID: $tok"
                return $false
            }
        }
    }
    return $true
}

function Get-SelectedCount {
    $c = 0
    foreach ($it in $script:TweakItems) { if ($it.Selected) { $c++ } }
    return $c
}

function Toggle-Category {
    param([int]$CatNum)
    $allOn = $true
    foreach ($it in $script:TweakItems) {
        if ($it.Category -eq $CatNum -and (Test-ItemSupported $it) -and (-not $it.Selected)) {
            $allOn = $false
            break
        }
    }
    $newVal = (-not $allOn)
    foreach ($it in $script:TweakItems) {
        if ($it.Category -eq $CatNum -and (Test-ItemSupported $it)) {
            $it.Selected = $newVal
        }
    }
}

function Show-Status {
    Write-Host ("win-boost v{0}" -f $script:Version) -ForegroundColor White
    $simTag = if ($script:IsSimulated) { " (SIMULATED)" } else { "" }
    Write-Host ("OS:           {0} [{1}] {2}{3}" -f $script:OsLabel, $script:DetectedOS, $script:DetectedArch, $simTag)
    Write-Host ("PowerShell:   v{0}" -f $script:PsVersion)
    Write-Host ("Admin:        {0}" -f $script:IsAdmin)
    Write-Host ("State dir:    {0}" -f $script:StateDir)
    if (Test-Path -LiteralPath $script:BaselineFile) {
        Write-Host ("Baseline:     present ({0})" -f $script:BaselineFile)
    } else {
        Write-Host "Baseline:     not created yet"
    }
}

function Run-SelectedTweaks {
    $total = Get-SelectedCount
    if ($total -eq 0) {
        Write-Skip "No items selected. Nothing to run."
        return $true
    }

    $script:Succeeded = 0
    $script:Skipped = 0
    $script:Failed = 0

    Write-Info ("Running {0} selected item(s) on {1} ({2}) [DryRun={3}]" -f $total, $script:OsLabel, $script:DetectedArch, $DryRun)
    Try-CreateRestorePoint

    foreach ($it in $script:TweakItems) {
        if (-not $it.Selected) { continue }
        Write-Host ("`n==> {0}" -f $it.Label) -ForegroundColor White
        $rc = Invoke-Tweak $it
        if ($rc -eq 0) {
            $script:Succeeded++
            Write-Ok $it.Id
        } elseif ($rc -eq 10) {
            $script:Skipped++
        } else {
            $script:Failed++
            Write-Fail ("{0} failed (code {1})" -f $it.Id, $rc)
        }
    }

    Write-Host ("`nSummary: succeeded={0} skipped={1} failed={2}" -f $script:Succeeded, $script:Skipped, $script:Failed) -ForegroundColor White
    return ($script:Failed -eq 0)
}

function Show-Menu {
    $simTag = if ($script:IsSimulated) { " [SIM]" } else { "" }
    Write-Host ("`n=== win-boost v{0} | {1} ({2}){3} | PS v{4} | Admin={5} ===" -f $script:Version, $script:OsLabel, $script:DetectedArch, $simTag, $script:PsVersion, $script:IsAdmin) -ForegroundColor White
    for ($cat = 1; $cat -le 5; $cat++) {
        Write-Host ("`n[C{0}] {1}" -f $cat, $script:CategoryNames[$cat]) -ForegroundColor Cyan
        for ($i = 0; $i -lt $script:TweakItems.Count; $i++) {
            $it = $script:TweakItems[$i]
            if ($it.Category -ne $cat) { continue }
            $num = $i + 1
            if (Test-ItemSupported $it) {
                $box = if ($it.Selected) { "[x]" } else { "[ ]" }
                $color = if ($it.Selected) { "Green" } else { "Gray" }
                Write-Host ("  {0,2}. {1} {2}" -f $num, $box, $it.Label) -ForegroundColor $color
            } else {
                $reason = Get-UnsupportedReason $it
                Write-Host ("  {0,2}. [N/A] {1} ({2})" -f $num, $it.Label, $reason) -ForegroundColor DarkGray
            }
        }
    }
    Write-Host ("`nSelected: {0}/{1}" -f (Get-SelectedCount), $script:TweakItems.Count)
    Write-Host "Commands: <numbers> toggle | c1..c5 category | p <Cleanup|Minimal|Developer|Full|None>"
    Write-Host "          v preview (dry-run) | r run selected | s status | u restore | q quit"
}

function Start-InteractiveMenu {
    while ($true) {
        Show-Menu
        $line = Read-Host ">"
        if ($null -eq $line) { break }
        $line = $line.Trim()
        if ([string]::IsNullOrEmpty($line)) { continue }

        $low = $line.ToLower()
        if ($low -eq "q" -or $low -eq "quit" -or $low -eq "exit") {
            Write-Info "Exiting without further changes."
            break
        } elseif ($low -eq "s" -or $low -eq "status") {
            Show-Status
        } elseif ($low -eq "u" -or $low -eq "restore") {
            Invoke-Restore | Out-Null
        } elseif ($low -eq "v" -or $low -eq "preview") {
            $prevDry = $DryRun
            $DryRun = $true
            Run-SelectedTweaks | Out-Null
            $DryRun = $prevDry
        } elseif ($low -eq "r" -or $low -eq "run") {
            if ((Get-SelectedCount) -eq 0) {
                Write-Skip "Select at least one item first."
                continue
            }
            if (-not $NonInteractive) {
                $ans = Read-Host ("Run {0} selected item(s)? [y/N]" -f (Get-SelectedCount))
                if (@("y", "Y", "yes", "YES") -notcontains $ans) { Write-Skip "Cancelled."; continue }
            }
            Run-SelectedTweaks | Out-Null
        } elseif ($low -match "^c([1-5])$") {
            Toggle-Category ([int]$Matches[1])
        } elseif ($low -like "p *") {
            $pname = $line.Substring(2).Trim()
            Apply-Preset $pname | Out-Null
        } else {
            $tokens = ($line -replace ",", " ").Split(" ", [System.StringSplitOptions]::RemoveEmptyEntries)
            foreach ($tok in $tokens) {
                if ($tok -match "^\d+$") {
                    $idx = [int]$tok - 1
                    if ($idx -ge 0 -and $idx -lt $script:TweakItems.Count) {
                        $it = $script:TweakItems[$idx]
                        if (Test-ItemSupported $it) {
                            $it.Selected = (-not $it.Selected)
                        } else {
                            Write-Skip ("Item {0} is not supported on {1} ({2}): {3}" -f $tok, $script:OsLabel, $script:DetectedArch, (Get-UnsupportedReason $it))
                        }
                    } else {
                        Write-Fail "Number out of range: $tok"
                    }
                } else {
                    Write-Fail "Unknown command: $tok"
                }
            }
        }
    }
}

if ($Help) {
    Show-Help
    exit 0
}

Detect-Environment

if ($script:IsSimulated -and (-not $DryRun) -and (-not $Status)) {
    Write-Info "Simulation flags (-SimOS/-SimArch) automatically enable -DryRun for safety."
    $DryRun = $true
}

if ($Status) {
    Show-Status
    exit 0
}

if ($Restore) {
    $ok = Invoke-Restore
    if ($ok) { exit 0 } else { exit 1 }
}

if ($Preset -ne "") {
    if (-not (Apply-Preset $Preset)) { exit 2 }
}
if ($Items.Count -gt 0) {
    if (-not (Select-ItemsList $Items)) { exit 2 }
}

if ($Preset -ne "" -or $Items.Count -gt 0) {
    if ((-not $DryRun) -and (-not $NonInteractive)) {
        $ans = Read-Host ("Apply {0} selected item(s) on {1} ({2})? [y/N]" -f (Get-SelectedCount), $script:OsLabel, $script:DetectedArch)
        if (@("y", "Y", "yes", "YES") -notcontains $ans) {
            Write-Skip "Cancelled."
            exit 0
        }
    }
    $ok = Run-SelectedTweaks
    if ($ok) { exit 0 } else { exit 1 }
}

Start-InteractiveMenu
exit 0
