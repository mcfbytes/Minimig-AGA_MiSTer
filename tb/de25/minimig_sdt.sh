#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The SDRAM tester's engine (de25/tester/) on the clock models, pll.sv, S1 and the SDRAM model; then planted faults.
# usage: tb/de25/minimig_sdt.sh [quick]   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_sdt.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
SRC="tb/de25/minimig_sdt_tb.sv tb/de25/minimig_sdram_model.sv tb/de25/minimig_clk_models.sv de25/rtl/pll.sv rtl/amiga_clk.v rtl/cpu_cache_new.v rtl/sim/system/sim_lib/dpram.sv"
bench() { # NAME CTRL ENGINE DEFINES
	run "iverilog -g2012 -o $out/$1.vvp -s minimig_sdt_tb $4 $SRC $2 $3 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding' | head -20; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD' | tail -8" > "$out/$1.log" 2>&1
	sed "s/^/$1: /" "$out/$1.log" | grep -v 'finish called' || :
	grep -q '^PASS ' "$out/$1.log"
}
C=de25/rtl/sdram_ctrl_a5.v; E=de25/tester/mm_sdt_core.sv
fail=0
bench switch "$C" "$E" "" || fail=1
if [ "${1:-}" != quick ]; then
	bench pal "$C" "$E" "-P minimig_sdt_tb.MODE=1 -P minimig_sdt_tb.MIN_SW=0" || fail=1
	bench ntsc "$C" "$E" "-P minimig_sdt_tb.MODE=2 -P minimig_sdt_tb.MIN_SW=1" || fail=1
	bench p5000 "$C" "$E" "-P minimig_sdt_tb.P_PS=5000" || fail=1
	bench p7500 "$C" "$E" "-P minimig_sdt_tb.P_PS=7500" || fail=1
fi
n=0
while IFS='|' read -r name file expr; do
	case $name in ''|'#'*) continue;; esac
	n=$((n + 1))
	sed "$expr" "$file" > "$out/f$n.v"
	if cmp -s "$file" "$out/f$n.v"; then echo "FAIL fault $name: the edit matched nothing"; fail=1; continue; fi
	c=$C; e=$E; [ "$file" = "$C" ] && c=$out/f$n.v || e=$out/f$n.v
	if bench "fault_$name" "$c" "$e" "-P minimig_sdt_tb.RUN_US=1500 -P minimig_sdt_tb.MIN_SW=1" >/dev/null 2>&1; then
		echo "FAIL fault $name: not caught"; fail=1
	elif ! grep -q 'failphase [01]*1[01]* ' "$out/fault_$name.log"; then echo "FAIL fault $name: failed, but the engine flagged nothing"; fail=1
	else echo "ok fault $name: caught ($(grep -m1 'failcount' "$out/fault_$name.log" | sed 's/^minimig_sdt: //' | cut -c1-60))"; fi
done < tb/de25/minimig_sdt_faults.txt
[ $fail = 0 ] && echo "PASSED: minimig_sdt, $n planted faults caught" || { echo "FAILED: minimig_sdt"; exit 1; }
