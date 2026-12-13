# ProxSpace2 shell setup, sourced by /etc/profile for every login shell.

[ -f /etc/proxspace2-release ] && . /etc/proxspace2-release

export LANG=en_US.UTF-8

# a symlink, which the .tar.zst bundle leaves out (Windows tar cannot create it)
[ -e /etc/mtab ] || ln -s /proc/mounts /etc/mtab 2> /dev/null

if [ "$MSYSTEM" = "UCRT64" ]; then
    # the client embeds Python and needs to find its standard library
    export PYTHONHOME="$MINGW_PREFIX"

    # compiler cache for gcc; PS2_CCACHE=0 turns it off
    if [ "${PS2_CCACHE:-1}" = "1" ] && [ -d "$MINGW_PREFIX/lib/ccache/bin" ]; then
        export PATH="$MINGW_PREFIX/lib/ccache/bin:$PATH"
    fi
fi

# parallel builds by default; set MAKEFLAGS to override
export MAKEFLAGS="${MAKEFLAGS:--j$(nproc)}"

# exported, so /etc/bash.bashrc keeps it
export PS1='\[\e]0;ProxSpace2 \w\a\]\[\e[32m\]pm3 \[\e[33m\]\w\[\e[0m\]\$ '

# Bundles ship without a pacman keyring, so that no two installs share a signing key.
# Create one on first use, without the slow keyserver refresh MSYS2's first start does.
pacman() {
    if [ ! -f /etc/pacman.d/gnupg/trustdb.gpg ]; then
        echo "ProxSpace2: creating the pacman keyring (first use only)"
        command pacman-key --init && command pacman-key --populate msys2 || return 1
        command gpgconf --kill all
    fi
    command pacman "$@"
}
export -f pacman
