#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Benches de25/rtl/bram_a5.sv and denise_colortable_ram_a5.sv against Intel's altsyncram (minimig_ram_tb.sv).
# usage: tb/de25/minimig_ram.sh ALTERA_MF_V   (Quartus's altera_mf.v; not in this repository: Intel's licence)
# Runs iverilog on the host, or in the image DE25_TB_IMAGE (default de25-tb-iv:local) when there is none.
set -eu
cd "$(dirname "$0")/../.."
mf=${1:?usage: tb/de25/minimig_ram.sh ALTERA_MF_V}
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_ram.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
cp "$mf" "$out/altera_mf.v"
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
run "iverilog -g2012 -o $out/tb.vvp -s minimig_ram_tb tb/de25/minimig_ram_tb.sv de25/rtl/bram_a5.sv \
de25/rtl/denise_colortable_ram_a5.sv $out/altera_mf.v 2>&1 | grep -v 'coerced to inout\|sorry: constant selects' ; \
vvp -n $out/tb.vvp | grep -v '^Warning\|^ *Time:\|^Info' | tail -12" | tee "$out/log"
grep -q '^PASS ' "$out/log"
