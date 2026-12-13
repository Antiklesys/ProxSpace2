<#
.SYNOPSIS
Builds a ProxSpace2 environment from the pinned MSYS2 base archive.

.DESCRIPTION
CI uses this to make release bundles; maintainers use it to try changes to
config\ or env\ locally. Users install a released bundle with install.ps1.

-OutDir becomes a ready-to-use ProxSpace2 folder. With -Package it is also
packed into ProxSpace2-<version>.exe (a 7-Zip self-extracting archive) next
to -OutDir, with a .sha256 file and the package manifest.

.EXAMPLE
.\scripts\build-env.ps1 -OutDir C:\ps2-test
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)] [string] $OutDir,
    [string] $Version = 'dev',
    [string] $Commit = '',
    [switch] $Package
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version 3.0

$repo = Split-Path -Parent $PSScriptRoot
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir).TrimEnd('\')
$root = Join-Path $OutDir 'msys2'

function Read-Config([string] $file) {
    $values = @{}
    foreach ($line in Get-Content $file) {
        if ($line -match '^\s*(\w+)\s*=\s*(\S+)') { $values[$Matches[1]] = $Matches[2] }
    }
    $values
}

# runs a command in a login shell of the new environment
function Invoke-Msys([string] $command, [switch] $AllowFailure) {
    Write-Host "[msys2] $command"
    # Windows PowerShell turns redirected stderr into errors; judge by exit code only
    $ErrorActionPreference = 'Continue'
    & "$root\usr\bin\bash.exe" -lc $command 2>&1 | ForEach-Object { "$_" } | Out-Host
    if ($LASTEXITCODE -ne 0 -and -not $AllowFailure) { throw "failed ($LASTEXITCODE): $command" }
}

# gpg-agent and friends outlive pacman and keep files open
function Stop-EnvProcesses {
    Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith("$root\", [StringComparison]::OrdinalIgnoreCase) } |
        Stop-Process -Force -ErrorAction SilentlyContinue
}

if ((Test-Path $OutDir) -and (Get-ChildItem -Force $OutDir | Select-Object -First 1)) {
    throw "$OutDir is not empty; pick a new folder"
}
$null = New-Item -ItemType Directory -Force $OutDir

$base = Read-Config (Join-Path $repo 'config\msys2-base.txt')
$baseVersion = $base['version']
$tag = '{0}-{1}-{2}' -f $baseVersion.Substring(0, 4), $baseVersion.Substring(4, 2), $baseVersion.Substring(6, 2)
$url = "https://github.com/msys2/msys2-installer/releases/download/$tag/msys2-base-x86_64-$baseVersion.sfx.exe"
$sfx = Join-Path $OutDir "msys2-base-x86_64-$baseVersion.sfx.exe"

Write-Host "Downloading $url"
& curl.exe -fsSL --retry 3 -o $sfx $url
if ($LASTEXITCODE -ne 0) { throw "download failed: $url" }
if ((Get-FileHash -Algorithm SHA256 $sfx).Hash -ne $base['sha256']) { throw "sha256 mismatch: $url" }

Write-Host 'Extracting'
$extract = Start-Process -FilePath $sfx -ArgumentList '-y', "-o`"$OutDir`"" -Wait -PassThru -NoNewWindow
if ($extract.ExitCode -ne 0) { throw "extracting failed ($($extract.ExitCode))" }
Remove-Item $sfx
Rename-Item (Join-Path $OutDir 'msys64') 'msys2'

$env:MSYSTEM = 'UCRT64'
$env:MSYS2_PATH_TYPE = 'minimal'
$env:CHERE_INVOKING = '1'
# a HOME that does not exist yet makes the first start run MSYS2's post-install scripts
$env:HOME = Join-Path $root 'home\build'
$env:PS2_VERSION = $Version
$env:PS2_COMMIT = $Commit
$env:PS2_MSYS2_BASE = $baseVersion

Push-Location $repo
try {
    Invoke-Msys 'true'
    # the first round may update the MSYS2 runtime and pacman, and end the shell
    Invoke-Msys 'pacman --noconfirm -Syuu' -AllowFailure
    Stop-EnvProcesses
    Invoke-Msys 'pacman --noconfirm -Syuu'
    Stop-EnvProcesses

    Copy-Item -Recurse -Force (Join-Path $repo 'env\*') $root
    Invoke-Msys 'bash scripts/provision.sh'
    Stop-EnvProcesses
} finally {
    Pop-Location
}

Write-Host 'Cleaning up'
$remove = @(
    'etc\pacman.d\gnupg',       # each install makes its own keyring, see profile.d\proxspace2.sh
    'var\cache\pacman\pkg\*',
    'var\lib\pacman\sync\*',    # stale sync databases invite partial upgrades
    'var\log\*',
    'home\*',
    'tmp\*'
)
foreach ($item in $remove) {
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $root $item)
}
Copy-Item (Join-Path $repo 'ProxSpace2.cmd') $OutDir

$size = (Get-ChildItem -Recurse -Force -File $OutDir | Measure-Object -Sum Length).Sum
Write-Host ('Environment ready in {0} ({1:N0} MB)' -f $OutDir, ($size / 1MB))

if ($Package) {
    # a 7z.exe on PATH may be a shim without the SFX module next to it
    $dirs = @(Join-Path $env:ProgramFiles '7-Zip')
    $onPath = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if ($onPath) { $dirs += Split-Path -Parent $onPath.Source }
    $7zDir = $dirs | Where-Object { (Test-Path "$_\7z.exe") -and (Test-Path "$_\7z.sfx") } | Select-Object -First 1
    if (-not $7zDir) { throw '-Package needs 7-Zip, with its 7z.sfx module' }
    $7z = Join-Path $7zDir '7z.exe'

    $parent = Split-Path -Parent $OutDir
    $name = "ProxSpace2-$Version"
    function Write-Sha256([string] $file) {
        $hash = (Get-FileHash -Algorithm SHA256 $file).Hash.ToLower()
        [IO.File]::WriteAllText("$file.sha256", "$hash  $(Split-Path -Leaf $file)`n")
        Write-Host ('Packed {0} ({1:N0} MB)' -f $file, ((Get-Item $file).Length / 1MB))
    }

    # .tar.zst: what install.ps1 streams into Windows tar. The environment's own tar
    # and zstd, run directly (a login shell now would redo MSYS2's first start).
    # UTF-8, or non-ASCII file names are stored in a form Windows tar cannot read.
    $tarZst = Join-Path $parent "$name.tar.zst"
    $env:LC_ALL = 'C.UTF-8'
    $pipeline = '"{0}\usr\bin\tar.exe" --format=posix --exclude=msys2/etc/mtab -cf - -C "{1}" msys2 ProxSpace2.cmd | "{0}\usr\bin\zstd.exe" -q -19 --long=27 -T0 -f -o "{2}"' -f $root, (& "$root\usr\bin\cygpath.exe" -u $OutDir), $tarZst
    cmd /c $pipeline
    if ($LASTEXITCODE -ne 0) { throw "packing $tarZst failed ($LASTEXITCODE)" }
    Write-Sha256 $tarZst

    # .exe: self-extracting, for double-clicking and for Windows without zstd in tar
    $exe = Join-Path $parent "$name.exe"
    Push-Location $OutDir
    try {
        # quoted: PowerShell splits a bare -sfx7z.sfx at the dot
        & $7z a "-sfx$7zDir\7z.sfx" -mx=7 -mmt=on -bso0 -bsp0 $exe *
        if ($LASTEXITCODE -ne 0) { throw "7-Zip failed ($LASTEXITCODE)" }
    } finally {
        Pop-Location
    }
    Write-Sha256 $exe
    Copy-Item (Join-Path $root 'etc\proxspace2-packages.txt') (Join-Path $parent "$name.packages.txt")
}
