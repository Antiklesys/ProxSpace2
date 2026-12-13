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

$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
# current Windows tar reads zstd; older builds get the self-extracting .exe
$tarZstd = (Test-Path $tar) -and ((& $tar --version) -match 'zstd')

function Get-Sha256([string] $url) {
    $client = New-Object Net.WebClient
    $client.Headers['User-Agent'] = 'ProxSpace2-installer'
    ($client.DownloadString($url).Trim() -split '\s+')[0]
}

function Start-Tar([string] $arguments, [switch] $Stdin) {
    $start = New-Object Diagnostics.ProcessStartInfo $tar, $arguments
    $start.UseShellExecute = $false
    $start.RedirectStandardInput = $Stdin
    [Diagnostics.Process]::Start($start)
}

# Download straight into tar: with no bundle file on disk, Windows Defender has no
# 250 MB archive to scan, which held up installs for ~9 minutes. Returns the SHA-256.
function Expand-Stream([string] $url, [long] $size, [string] $destination) {
    $tarProcess = Start-Tar "-xf - -C `"$destination`"" -Stdin
    $sha = [Security.Cryptography.SHA256]::Create()
    $request = [Net.WebRequest]::Create($url)
    if ($request -is [Net.HttpWebRequest]) { $request.UserAgent = 'ProxSpace2-installer' }
    $response = $request.GetResponse()
    $in = $response.GetResponseStream()
    $out = $tarProcess.StandardInput.BaseStream
    $buffer = New-Object byte[] (1MB)
    $total = 0L
    $shown = 0L
    try {
        while (($n = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $null = $sha.TransformBlock($buffer, 0, $n, $null, 0)
            $out.Write($buffer, 0, $n)
            $total += $n
            if ($total - $shown -ge 16MB) {
                Write-Host ("`r    {0:N0} / {1:N0} MB" -f ($total / 1MB), ($size / 1MB)) -NoNewline
                $shown = $total
            }
        }
    } catch [IO.IOException] {
        # tar stopped reading; its own error message is above
    } finally {
        Write-Host ("`r    {0:N0} / {1:N0} MB" -f ($total / 1MB), ($size / 1MB))
        $out.Close()
        $in.Close()
        $response.Close()
    }
    $tarProcess.WaitForExit()
    if ($tarProcess.ExitCode -ne 0) { throw "unpacking $url failed (tar exit $($tarProcess.ExitCode))" }
    $null = $sha.TransformFinalBlock($buffer, 0, 0)
    -join ($sha.Hash | ForEach-Object { $_.ToString('X2') })
}

$downloaded = $false
$stream = $null
if ($Bundle) {
    $Bundle = (Resolve-Path $Bundle).Path
} else {
    $api = "https://api.github.com/repos/$Repo/releases/latest"
    if ($Version -ne 'latest') { $api = "https://api.github.com/repos/$Repo/releases/tags/$Version" }
    Write-Step "Looking up the $Version release of $Repo"
    $release = Invoke-RestMethod -Uri $api -Headers @{ 'User-Agent' = 'ProxSpace2-installer' }
    $tarAsset = $release.assets | Where-Object { $_.name -match '^ProxSpace2-.*\.tar\.zst$' } | Select-Object -First 1
    $exeAsset = $release.assets | Where-Object { $_.name -match '^ProxSpace2-.*\.exe$' } | Select-Object -First 1

    if ($tarZstd -and $tarAsset) {
        $stream = $tarAsset
    } elseif ($exeAsset) {
        $Bundle = Join-Path $env:TEMP $exeAsset.name
        Write-Step ('Downloading {0} ({1:N0} MB)' -f $exeAsset.name, ($exeAsset.size / 1MB))
        & curl.exe -fL --retry 3 --progress-bar -o $Bundle $exeAsset.browser_download_url
        if ($LASTEXITCODE -ne 0) { throw "downloading $($exeAsset.browser_download_url) failed" }
        $downloaded = $true

        Write-Step 'Checking SHA-256'
        if ((Get-FileHash -Algorithm SHA256 $Bundle).Hash -ne (Get-Sha256 "$($exeAsset.browser_download_url).sha256")) {
            Remove-Item $Bundle
            throw 'SHA-256 mismatch; run the installer again'
        }
    } else {
        throw "release $($release.tag_name) has no bundle"
    }
}

function Expand-Bundle([string] $destination) {
    $null = New-Item -ItemType Directory -Force $destination
    if ($stream) {
        $url = $stream.browser_download_url
        $expected = Get-Sha256 "$url.sha256"
        if ((Expand-Stream $url $stream.size $destination) -ne $expected) {
            Remove-Item -Recurse -Force $destination
            throw 'SHA-256 mismatch; run the installer again'
        }
    } elseif ($Bundle -like '*.tar.zst') {
        $p = Start-Tar "-xf `"$Bundle`" -C `"$destination`""
        $p.WaitForExit()
        if ($p.ExitCode -ne 0) { throw "unpacking $Bundle failed (tar exit $($p.ExitCode))" }
    } else {
        # self-extracting .exe; Windows Defender may scan it for several minutes
        $start = New-Object Diagnostics.ProcessStartInfo $Bundle, "-y `"-o$destination`""
        $start.UseShellExecute = $false
        $p = [Diagnostics.Process]::Start($start)
        $p.WaitForExit()
        if ($p.ExitCode -ne 0) { throw "unpacking $Bundle failed ($($p.ExitCode))" }
    }
}

$what = if ($stream) { 'Downloading and unpacking {0} ({1:N0} MB)' -f $stream.name, ($stream.size / 1MB) } else { 'Unpacking' }
if ($update) {
    Write-Step "$what, updating $Path (the pm3 workspace is kept)"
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
    Write-Step "$what to $Path"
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
