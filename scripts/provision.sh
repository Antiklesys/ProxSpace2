#!/usr/bin/env bash
# Installs the configured packages into a fresh environment.
# Run by build-env.ps1 inside the new environment, from the repository root.
set -euo pipefail

# config file lines without comments and blank lines
entries() {
    sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^[[:space:]]*$/d' "$1"
}

mapfile -t noextract < <(entries config/noextract.txt)
if [ ${#noextract[@]} -gt 0 ]; then
    sed -i -e '/^NoExtract = /d' -e "/^\[options\]/a NoExtract = ${noextract[*]}" /etc/pacman.conf
fi

mapfile -t packages < <(entries config/packages.txt)
command pacman -S --needed --noconfirm "${packages[@]}"

held=()
while read -r name url; do
    command pacman -U --noconfirm "$url"
    held+=("$name")
done < <(entries config/pins.txt)
if [ ${#held[@]} -gt 0 ]; then
    sed -i -e '/^IgnorePkg = /d' -e "/^\[options\]/a IgnorePkg = ${held[*]}" /etc/pacman.conf
fi

# keep only the ARM multilib variants that config/arm-flags.txt selects
mapfile -t arm_flags < <(entries config/arm-flags.txt)
keep=()
for flags in "${arm_flags[@]}"; do
    read -ra args <<< "$flags"
    keep+=("$(arm-none-eabi-gcc "${args[@]}" -print-multi-directory)")
done
gccdir=$(cygpath -u "$(dirname "$(arm-none-eabi-gcc -print-libgcc-file-name)")")
libdir="$MINGW_PREFIX/arm-none-eabi/lib"
while IFS=';' read -r dir _; do
    printf '%s\n' "${keep[@]}" | grep -qxF -- "$dir" && continue
    for base in "$gccdir" "$libdir"; do
        if [ -d "$base/$dir" ]; then
            find "$base/$dir" -maxdepth 1 -type f -delete
        fi
    done
done < <(arm-none-eabi-gcc -print-multi-lib)
find "$gccdir" "$libdir" -mindepth 1 -type d -empty -delete
for flags in "${arm_flags[@]}"; do
    read -ra args <<< "$flags"
    for lib in libgcc.a libc.a; do
        # an unresolved library prints back as a bare name
        [ -f "$(arm-none-eabi-gcc "${args[@]}" -print-file-name="$lib")" ] || {
            echo "$lib missing for: $flags" >&2
            exit 1
        }
    done
done

mapfile -t pip_packages < <(entries config/pip.txt)
if [ ${#pip_packages[@]} -gt 0 ]; then
    python3 -m pip install --no-cache-dir --disable-pip-version-check --break-system-packages "${pip_packages[@]}"
fi

# NoExtract files that the base system installed before NoExtract was set
shopt -s nullglob
for pattern in "${noextract[@]}"; do
    # unquoted, so the shell expands the pattern
    rm -rf /$pattern
done

# static twins of shared libraries: the linker prefers the .dll.a import library,
# so they only serve -static builds; config/static-libs.txt lists the ones kept
mapfile -t keep_static < <(entries config/static-libs.txt)
for implib in "$MINGW_PREFIX"/lib/lib*.dll.a; do
    lib=$(basename "$implib" .dll.a)
    printf '%s\n' "${keep_static[@]}" | grep -qxF -- "$lib" && continue
    rm -f "${implib%.dll.a}.a"
done
shopt -u nullglob
for lib in "${keep_static[@]}"; do
    [ -f "$MINGW_PREFIX/lib/$lib.a" ] || { echo "$lib.a missing" >&2; exit 1; }
done
printf 'int main(void) { return 0; }\n' > /tmp/static.c
gcc -static -o /tmp/static.exe /tmp/static.c || { echo "gcc -static fails" >&2; exit 1; }
printf '#include <atomic>\n#include <string>\nint main() { std::atomic<int> a{1}; std::string s("x"); return a.load() - (int)s.size(); }\n' > /tmp/static.cpp
g++ -static -o /tmp/static.exe /tmp/static.cpp || { echo "g++ -static fails" >&2; exit 1; }
rm -f /tmp/static.c /tmp/static.cpp /tmp/static.exe

# Windows tar only creates file names in the system's ANSI code page, so the bundle
# keeps to ASCII names (so far two OpenOCD target configs for Russian chips)
LC_ALL=C find /usr /ucrt64 /etc -name '*[! -~]*' -print -delete

# git's dashed built-ins are ~150 hard links to git.exe, which unpack as full copies
# (~600 MB). Built-ins run in-process; only the transports start these three.
for dashed in /usr/lib/git-core/git-*.exe; do
    case "${dashed##*/}" in
        git-receive-pack.exe | git-upload-archive.exe | git-upload-pack.exe) continue ;;
    esac
    if [ "$dashed" -ef /usr/bin/git.exe ]; then
        rm -f "$dashed"
    fi
done

cat > /etc/proxspace2-release << EOF
PS2_VERSION=${PS2_VERSION:-dev}
PS2_COMMIT=${PS2_COMMIT:-unknown}
PS2_MSYS2_BASE=${PS2_MSYS2_BASE:-unknown}
PS2_BUILT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF
command pacman -Q > /etc/proxspace2-packages.txt
