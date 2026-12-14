# ProxSpace2

A ready-to-use Windows environment for building the
[Proxmark3](https://github.com/RfidResearchGroup/proxmark3) client and firmware.
It succeeds [ProxSpace](https://github.com/Gator96100/ProxSpace), which is archived.

Like ProxSpace it is a self-contained [MSYS2](https://www.msys2.org) folder: no
admin rights, nothing installed system-wide. Unlike ProxSpace, the environment
is built and tested by CI and shipped as a release, so installing it is a
download, not an hour of package installs, and every release is known to
build proxmark3.

## Install

In PowerShell:

```powershell
irm https://github.com/Antiklesys/ProxSpace2/releases/latest/download/install.ps1 | iex
```

This installs to `C:\ProxSpace2` and adds a Start menu shortcut and a Windows
Terminal profile. To choose the folder, or to also clone proxmark3:

```powershell
& ([scriptblock]::Create((irm https://github.com/Antiklesys/ProxSpace2/releases/latest/download/install.ps1))) -Path D:\ProxSpace2 -Clone
```

The installer streams `ProxSpace2-<version>.tar.zst` straight into Windows'
own `tar`, so there is no large archive on disk for Windows Defender to scan;
unpacking takes well under a minute. On Windows versions whose `tar` cannot
read zstd, it uses the self-extracting `ProxSpace2-<version>.exe` instead,
which Defender may scan for several minutes after unpacking.

Both are on the [releases](https://github.com/Antiklesys/ProxSpace2/releases)
page. To install from a downloaded file, pass it with `-Bundle`, or run the
`.exe`, which asks where to unpack.

Avoid paths with spaces: the proxmark3 Makefiles do not support them.

## Use

Open ProxSpace2 (Start menu, Windows Terminal, or `ProxSpace2.cmd`). The shell
starts in the `pm3` workspace folder:

```sh
git clone https://github.com/RfidResearchGroup/proxmark3.git
cd proxmark3
make all -j            # parallel by default
./pm3-flash-all     # flash bootrom and fullimage
./pm3
```

`ProxSpace2.cmd` also runs commands without an interactive shell, in the
current folder: `ProxSpace2.cmd -c "make all"` or `ProxSpace2.cmd script.sh`.

`ps2-info` prints the versions to include in a bug report.

## Update

Run the install command again. It replaces the environment and keeps the `pm3`
workspace. Close ProxSpace2 first.

Updating packages in place with `pacman -Syu` also works, but the result is
not what CI tested. The first `pacman` command creates the install's own
package-signing keyring, which takes a few seconds.

## What's included

UCRT64 toolchain: gcc, `arm-none-eabi-gcc`, make, CMake, Ninja,
ccache, gdb (`gdb-multiarch` for ARM), OpenOCD, Python, Qt6 and the libraries
the client uses. The exact list is [config/packages.txt](config/packages.txt);
each release also attaches the full `pacman -Q` output.

To keep the download small, the bundle leaves out what building proxmark3 never
uses:
- documentation and translations ([config/noextract.txt](config/noextract.txt);
  packages you install later skip them too)
- ARM libraries for cores other than the Proxmark3's ([config/arm-flags.txt](config/arm-flags.txt))
- static copies of libraries that also ship as DLLs, except the few in
  [config/static-libs.txt](config/static-libs.txt): `-static` links work for
  C and C++ programs that use only the toolchain runtime, zlib, bzip2 and lz4
  (such as proxmark3's
  `tools/kgh`), but not the client's `make all-static`

## Faster builds

- `MAKEFLAGS` defaults to `-j<cores>`; set it yourself to override.
- ccache is on for gcc; `PS2_CCACHE=0` turns it off.
- Windows Defender scanning slows builds a lot. Put ProxSpace2 and your clones
  on a [Dev Drive](https://learn.microsoft.com/windows/dev-drive/), or exclude
  their folders from real-time scanning (Windows Security, Virus & threat
  protection, Exclusions).

## Differences from ProxSpace

| | ProxSpace | ProxSpace2 |
|---|---|---|
| Install | clone or download, then pacman installs every package | download one tested bundle |
| Packages | whatever MSYS2 ships that day | fixed per release, tested against proxmark3 |
| Environment | MINGW64 | UCRT64 (MSYS2's default) |
| Workspace | `pm3` folder, mounted as `/pm3` | `pm3` folder, as `$HOME` (`~`) |
| Moving the folder | reinstalls every package | just works |
| Repository | contains MSYS2 itself (1.3 GB) | scripts only |

## Maintainers

A release is built by [.github/workflows/bundle.yml](.github/workflows/bundle.yml):

1. `scripts/build-env.ps1` unpacks the MSYS2 base pinned in
   [config/msys2-base.txt](config/msys2-base.txt), updates it, installs
   [config/packages.txt](config/packages.txt), [config/pins.txt](config/pins.txt)
   and [config/pip.txt](config/pip.txt), trims it as described above, adds the
   files in [env/](env), and packs everything into a self-extracting archive.
2. The bundle is installed with `install.ps1` and builds proxmark3 master with
   `make all` and `make check`, a PM5 firmware build, and the CMake/Ninja
   client ([tests/build-proxmark3.sh](tests/build-proxmark3.sh)).
3. Weekly runs publish a release if the tests pass and the packages changed;
   manual runs publish when asked.

To try a change locally (needs [7-Zip](https://www.7-zip.org) for `-Package`):

```powershell
.\scripts\build-env.ps1 -OutDir C:\ps2-test
C:\ps2-test\ProxSpace2.cmd
```

When a package update breaks the proxmark3 build, hold the last good version
in `config/pins.txt` and remove the pin once the acceptance build passes
without it.

## License

GPLv3, see [LICENSE.txt](LICENSE.txt). The bundles contain MSYS2 and its
packages, each under its own license.
