#!/usr/bin/env bash
# Acceptance test for a bundle: builds and tests proxmark3 the ways its
# contributors do. Run from a proxmark3 checkout:
#   ProxSpace2.cmd path/to/build-proxmark3.sh make|cmake|clang
set -euo pipefail

case "${1:-}" in
    make)
        make clean
        make all
        # serial, as in proxmark3's own CI
        make -j1 check
        # the second multilib the bundle keeps (config/arm-flags.txt)
        make PLATFORM=PM5 recovery
        ;;
    cmake)
        make clean
        rm -rf client/build
        mkdir -p client/build
        for dir in cmdscripts luascripts pyscripts lualibs; do
            ln -s "../$dir" "client/build/$dir"
        done
        cmake -S client -B client/build -G Ninja
        ninja -C client/build
        make -j1 client/check CHECKARGS="--clientbin ./client/build/proxmark3"
        ;;
    clang)
        make clean
        make client CC=clang CXX=clang++ LD=clang++
        make -j1 client/check
        ;;
    *)
        echo "usage: $0 make|cmake|clang" >&2
        exit 2
        ;;
esac
