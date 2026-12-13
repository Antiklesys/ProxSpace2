<#
.SYNOPSIS
Installs or updates ProxSpace2, a Windows build environment for the Proxmark3.

.DESCRIPTION
Downloads the latest ProxSpace2 bundle, checks its SHA-256 and unpacks it to
-Path. Run it again on an existing install to update the environment; the pm3
workspace (your proxmark3 clones) is kept.

.EXAMPLE
irm https://github.com/Antiklesys/ProxSpace2/releases/latest/download/install.ps1 | iex

.EXAMPLE
& ([scriptblock]::Create((irm https://github.com/Antiklesys/ProxSpace2/releases/latest/download/install.ps1))) -Path D:\ProxSpace2 -Clone
#>
[CmdletBinding()]
param(
    # install folder; the proxmark3 Makefiles do not support spaces in paths
    [string] $Path = 'C:\ProxSpace2',
    # release tag, or latest
    [string] $Version = 'latest',
    # install this bundle file instead of downloading one
    [string] $Bundle = '',
    # clone the proxmark3 repository into the workspace
    [switch] $Clone,
    # skip the Start menu shortcut and the Windows Terminal profile
    [switch] $NoShortcuts,
    # install even if -Path contains a space
    [switch] $Force,
    [string] $Repo = 'Antiklesys/ProxSpace2'
)

# no 'exit' in this script: under 'irm | iex' it would close the user's window
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Write-Step([string] $text) {
    Write-Host "==> $text" -ForegroundColor Cyan
}

if (-not [Environment]::Is64BitOperatingSystem) { throw 'ProxSpace2 needs 64-bit Windows' }
if ([Environment]::OSVersion.Version.Build -lt 17763) { throw 'ProxSpace2 needs Windows 10 1809 or later' }

$Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path).TrimEnd('\')
if ($Path.Contains(' ') -and -not $Force) {
    throw "'$Path' contains a space, which the proxmark3 Makefiles do not support. Choose another -Path, or add -Force."
}
$msys = Join-Path $Path 'msys2'
$launcher = Join-Path $Path 'ProxSpace2.cmd'
$update = Test-Path (Join-Path $msys 'usr\bin\bash.exe')

if (-not $update -and (Test-Path $Path) -and (Get-ChildItem -Force $Path | Select-Object -First 1)) {
    throw "'$Path' is not empty and is not a ProxSpace2 install; choose an empty or new folder"
}
if ($update) {
    $running = Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith("$msys\", [StringComparison]::OrdinalIgnoreCase) }
    if ($running) { throw 'ProxSpace2 is in use; close its windows, and anything started from them, first' }
}

$downloaded = $false
if ($Bundle) {
    $Bundle = (Resolve-Path $Bundle).Path
} else {
    $api = "https://api.github.com/repos/$Repo/releases/latest"
    if ($Version -ne 'latest') { $api = "https://api.github.com/repos/$Repo/releases/tags/$Version" }
    Write-Step "Looking up the $Version release of $Repo"
    $release = Invoke-RestMethod -Uri $api -Headers @{ 'User-Agent' = 'ProxSpace2-installer' }
    $asset = $release.assets | Where-Object { $_.name -match '^ProxSpace2-.*\.exe$' } | Select-Object -First 1
    if (-not $asset) { throw "release $($release.tag_name) has no bundle" }

    $Bundle = Join-Path $env:TEMP $asset.name
    Write-Step ('Downloading {0} ({1:N0} MB)' -f $asset.name, ($asset.size / 1MB))
    & curl.exe -fL --retry 3 --progress-bar -o $Bundle $asset.browser_download_url
    if ($LASTEXITCODE -ne 0) { throw "downloading $($asset.browser_download_url) failed" }
    $downloaded = $true

    Write-Step 'Checking SHA-256'
    $sums = Join-Path $env:TEMP "$($asset.name).sha256"
    & curl.exe -fsSL --retry 3 -o $sums "$($asset.browser_download_url).sha256"
    if ($LASTEXITCODE -ne 0) { throw "release $($release.tag_name) has no checksum for $($asset.name)" }
    $expected = ((Get-Content -Raw $sums).Trim() -split '\s+')[0]
    Remove-Item $sums
    if ((Get-FileHash -Algorithm SHA256 $Bundle).Hash -ne $expected) {
        Remove-Item $Bundle
        throw 'SHA-256 mismatch; run the installer again'
    }
}

function Expand-Bundle([string] $destination) {
    # not Start-Process -Wait: it goes through the shell and, in Windows PowerShell,
    # waits on a job object, which kept installs waiting minutes after unpacking
    $start = New-Object Diagnostics.ProcessStartInfo $Bundle, "-y `"-o$destination`""
    $start.UseShellExecute = $false
    $p = [Diagnostics.Process]::Start($start)
    $p.WaitForExit()
    if ($p.ExitCode -ne 0) { throw "unpacking $Bundle failed ($($p.ExitCode))" }
}

if ($update) {
    Write-Step "Updating $Path (about a minute; the pm3 workspace is kept)"
    $staging = Join-Path $Path '.ps2-new'
    $old = Join-Path $Path '.ps2-old'
    # leftovers of an interrupted update
    foreach ($dir in $staging, $old) {
        if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    }
    Expand-Bundle $staging
    Rename-Item $msys $old
    Move-Item (Join-Path $staging 'msys2') $msys
    Copy-Item -Force (Join-Path $staging 'ProxSpace2.cmd') $launcher
    Remove-Item -Recurse -Force $staging, $old
} else {
    Write-Step "Unpacking to $Path (about a minute)"
    Expand-Bundle $Path
}
if ($downloaded) { Remove-Item $Bundle }

if (-not $NoShortcuts) {
    Write-Step 'Adding a Start menu shortcut and a Windows Terminal profile'
    $icon = Join-Path $msys 'ucrt64.ico'
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'ProxSpace2.lnk'))
    $shortcut.TargetPath = $launcher
    $shortcut.WorkingDirectory = $Path
    $shortcut.IconLocation = $icon
    $shortcut.Save()

    # Windows Terminal picks up JSON fragments from this folder, no admin needed
    $fragmentDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\ProxSpace2'
    $null = New-Item -ItemType Directory -Force $fragmentDir
    $fragment = @{ profiles = @(@{
                name              = 'ProxSpace2'
                commandline       = "`"$launcher`""
                icon              = $icon
                startingDirectory = (Join-Path $Path 'pm3')
            }) }
    [IO.File]::WriteAllText((Join-Path $fragmentDir 'proxspace2.json'), ($fragment | ConvertTo-Json -Depth 4))
}

$workspace = Join-Path $Path 'pm3'
if ($Clone) {
    if (Test-Path (Join-Path $workspace 'proxmark3')) {
        Write-Step "proxmark3 is already in $workspace"
    } else {
        Write-Step "Cloning proxmark3 into $workspace"
        $null = New-Item -ItemType Directory -Force $workspace
        Push-Location $workspace
        try {
            & $launcher -c 'git clone https://github.com/RfidResearchGroup/proxmark3.git'
            if ($LASTEXITCODE -ne 0) { throw 'git clone failed' }
        } finally {
            Pop-Location
        }
    }
}

$installed = Get-Content (Join-Path $msys 'etc\proxspace2-release') -ErrorAction SilentlyContinue |
    Where-Object { $_ -like 'PS2_VERSION=*' }
Write-Host ''
Write-Host "ProxSpace2 $($installed -replace '^PS2_VERSION=') is ready in $Path" -ForegroundColor Green
Write-Host "Start it from the Start menu, Windows Terminal or $launcher, then:"
if (-not $Clone) { Write-Host '    git clone https://github.com/RfidResearchGroup/proxmark3.git' }
Write-Host '    cd proxmark3'
Write-Host '    make all -j'
Write-Host '    ./pm3'
