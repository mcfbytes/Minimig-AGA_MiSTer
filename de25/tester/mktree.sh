#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# An SDRAM tester build tree (de25/TESTER.md): HEAD, the tester's file list, the phases in core_up and vid_mhz.
# usage: de25/tester/mktree.sh DEST P_PAL P_NTSC   (ps; then build revision Minimig_DE25 in DEST)
set -eu
cd "$(dirname "$0")/../.."
dest=${1:?usage: de25/tester/mktree.sh DEST P_PAL P_NTSC}; pp=${2:?P_PAL}; pn=${3:?P_NTSC}
case "$pp$pn" in *[!0-9]*) echo "mktree.sh: phases are whole ps" >&2; exit 1;; esac
[ ! -e "$dest" ] || { echo "mktree.sh: $dest exists" >&2; exit 1; }
mkdir -p "$dest"
git archive HEAD | tar -x -C "$dest"
cp de25/tester/files_de25.qip "$dest/de25/files_de25.qip"
sed -i "s/@[0-9]*ps\$/@${pp}ps/" "$dest/de25/core_up"
sed -i "s/@[0-9]*ps\$/@${pn}ps/" "$dest/de25/vid_mhz"
grep -q "@${pp}ps\$" "$dest/de25/core_up" && grep -q "@${pn}ps\$" "$dest/de25/vid_mhz"
cp -R de25/baseline "$dest/de25/baseline"
cp de25/baseline_hps.tcl "$dest/de25/baseline_hps.tcl"
echo "mktree.sh: $dest ready (SDRAM tester, P_PAL ${pp} ps, P_NTSC ${pn} ps)"
