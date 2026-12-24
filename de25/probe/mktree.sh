#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes gate G1's build tree (de25/probe/README.md): HEAD's files in DEST with the probe's file list in place of
# de25/files_de25.qip, and this tree's baseline. Build it with de25/tools/build.sh (or run-queue.sh) in DEST.
# usage: de25/probe/mktree.sh DEST [ab|s0]   (ab: the A/B site variant, Minimig_DE25_ab.qsf as the revision's qsf;
#   s0: fallback (b), two outputs per PLL and two selectors, MINIMIG_DE25_S0)
set -eu
cd "$(dirname "$0")/../.."
dest=${1:?usage: de25/probe/mktree.sh DEST [ab]}
[ ! -e "$dest" ] || { echo "mktree.sh: $dest exists" >&2; exit 1; }
mkdir -p "$dest"
git archive HEAD | tar -x -C "$dest"
cp de25/probe/files_de25.qip "$dest/de25/files_de25.qip"
if [ "${2:-}" = ab ]; then
	cp Minimig_DE25_ab.qsf "$dest/Minimig_DE25.qsf"
	rm -f "$dest/de25/ddr_fast_mhz" "$dest/de25/emif_b_mhz"   # DDRAM2's clocks: make-ip.sh refuses them without its EMIF
fi
if [ "${2:-}" = s0 ]; then
	sed -i 's/ [0-9.]*@[0-9]*ps$//' "$dest/de25/core_up" "$dest/de25/vid_mhz"
	printf 'set_global_assignment -name VERILOG_MACRO "MINIMIG_DE25_S0=1"\n' >> "$dest/Minimig_DE25.qsf"
fi
cp -R de25/baseline "$dest/de25/baseline"
cp de25/baseline_hps.tcl "$dest/de25/baseline_hps.tcl"
echo "mktree.sh: $dest ready (revision Minimig_DE25${2:+, $2 sites})"
