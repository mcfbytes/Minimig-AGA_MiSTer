#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The link sinks at the download player's pace (minimig_fio_tb.sv): userio's 0xF0 writes through the bridge's host
# path, hps_ext's 0x61 sinks, records cut at RUN's fall, GAP 4-7; then the emu RESET high case (MR3b's hazard).
# usage: tb/de25/minimig_fio.sh   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_fio.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
SRC="tb/de25/minimig_fio_tb.sv hps_ext.v rtl/userio.v rtl/minimig_m68k_bridge.v rtl/amiga_clk.v"
bench() { # NAME DEFINES
	run "iverilog -g2012 -DMISTER_DE25 -o $out/$1.vvp -s minimig_fio_tb $2 $SRC 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding\|timescale' | head -20; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD' | tail -14" > "$out/$1.log" 2>&1
	sed "s/^/$1: /" "$out/$1.log" | grep -v 'finish called' || :
	grep -q '^PASS ' "$out/$1.log"
}
fail=0
for g in 4 5 6 7; do bench gap$g "-P minimig_fio_tb.GAP=$g -P minimig_fio_tb.SEED=$g" || fail=1; done
bench reset_high "-P minimig_fio_tb.RESET_HIGH=1" || fail=1
# planted faults: each must fail
n=0
sed 's/^\t\t\t\t\t\tIO_WAIT <= 1;$/\t\t\t\t\t\tIO_WAIT <= 0;/' rtl/userio.v > "$out/u1.v"
if cmp -s rtl/userio.v "$out/u1.v"; then echo "FAIL fault no_io_wait: the edit matched nothing"; fail=1
else
	n=$((n + 1))
	if run "iverilog -g2012 -DMISTER_DE25 -o $out/f1.vvp -s minimig_fio_tb tb/de25/minimig_fio_tb.sv hps_ext.v $out/u1.v rtl/minimig_m68k_bridge.v rtl/amiga_clk.v 2>/dev/null; vvp -n $out/f1.vvp | tail -4" > "$out/f1.log" 2>&1 && grep -q '^PASS ' "$out/f1.log"; then
		echo "FAIL fault no_io_wait: not caught"; fail=1
	else echo "ok fault no_io_wait: caught ($(grep -m1 '^FAIL' "$out/f1.log" | cut -c1-110))"; fi
fi
[ $fail = 0 ] && echo "PASSED: minimig_fio, $n planted faults caught" || { echo "FAILED: minimig_fio"; exit 1; }
