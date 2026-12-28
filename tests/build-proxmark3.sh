#!/usr/bin/env bash
# Acceptance test for a bundle: builds and tests proxmark3 the ways its
# contributors do. Run from a proxmark3 checkout:
#   ProxSpace2.cmd path/to/build-proxmark3.sh make|cmake|kgh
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
        for dir in cmdscripts luascripts pyscripts lualibs resources; do
            ln -s "../$dir" "client/build/$dir"
        done
        cmake -S client -B client/build -G Ninja
        ninja -C client/build
        make -j1 client/check CHECKARGS="--clientbin ./client/build/proxmark3"
        ;;
    kgh)
        # tools/kgh links -static on Windows: needs config/static-libs.txt
        rm -rf tools/kgh/build-ps2
        cmake -S tools/kgh -B tools/kgh/build-ps2 -G Ninja \
            -DSKIPPYTHON=1 -DSKIPREADLINE=1 -DSKIPJANSSONSYSTEM=1 \
            -DSKIPWHEREAMISYSTEM=1 -DSKIPBT=1 -DSKIPGD=1
        cmake --build tools/kgh/build-ps2 --target legic_kgh_tool
        # a single exe: Windows system DLLs only
        objdump -p tools/kgh/build-ps2/legic_kgh_tool.exe | grep 'DLL Name'
        if objdump -p tools/kgh/build-ps2/legic_kgh_tool.exe | grep -E 'DLL Name: (lib|zlib|Qt|python)'; then
            echo "legic_kgh_tool.exe needs DLLs from the environment" >&2
            exit 1
        fi
        ;;
    *)
        echo "usage: $0 make|cmake|kgh" >&2
        exit 2
        ;;
esac
