#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# rtl/ddram_ctrl.v with MISTER_DE25_DDRAM2: the window on DDRAM at WBASE, fast RAM on DDRAM2, both sides of each window
# edge, quiesces, FB_BASE (minimig_split_tb.sv); the build's map, then one with WBASE moved; then planted faults.
# usage: tb/de25/minimig_split.sh [quick]   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_split.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
ops=60000; [ "${1:-}" != quick ] || ops=12000
SRC="tb/de25/minimig_split_tb.sv tb/de25/minimig_ddr_model.sv rtl/cpu_cache_new.v rtl/A2065/a2065_ddram_arbiter.v rtl/sim/system/sim_lib/dpram.sv sys/de25/de25_ddram_split.sv de25/rtl/minimig_ddr_win.sv"
D="-DMISTER_DE25 -DMISTER_DE25_DDRAM2 -I."
bench() { # NAME CTRL_FILE DEFINES
	run "iverilog -g2012 -o $out/$1.vvp -s minimig_split_tb -P minimig_split_tb.OPS=$ops $D $3 $SRC $2 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding\|timescale' | head -20; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD' | tail -14" > "$out/$1.log" 2>&1
	sed "s/^/$1: /" "$out/$1.log" | grep -v 'finish called' || :
	grep -q '^PASS ' "$out/$1.log"
}
# a map with the window moved (WBASE 0x0300_0000): the offset is not a wire
MOVED="-DMINIMIG_DDR_MAP_VH -DMM_DDR_WIN_LO=81788928 -DMM_DDR_WIN_WORDS=2097152 -DMM_DDR_WIN_WBASE=50331648 -DMM_DDR_RTG_OFS=0"
fail=0
bench map rtl/ddram_ctrl.v "" || fail=1
[ "${1:-}" = quick ] || bench map_s5 rtl/ddram_ctrl.v "-P minimig_split_tb.SEED=5" || fail=1
bench moved rtl/ddram_ctrl.v "$MOVED -P minimig_split_tb.SEED=3" || fail=1
ops=8000; n=0
while IFS='|' read -r name expr; do
	case $name in ''|'#'*) continue;; esac
	n=$((n + 1))
	sed "$expr" rtl/ddram_ctrl.v > "$out/f$n.v"
	if cmp -s rtl/ddram_ctrl.v "$out/f$n.v"; then echo "FAIL fault $name: the edit matched nothing"; fail=1; continue; fi
	if bench "fault_$name" "$out/f$n.v" "$MOVED" >/dev/null 2>&1; then echo "FAIL fault $name: not caught"; fail=1
	else echo "ok fault $name: caught ($(grep -m1 '^FAIL' "$out/fault_$name.log" | cut -c1-110))"; fi
done <<'F'
no_offset|s/minimig_ddr_win_w win(.core_word(hs_ddr_addr), .ddr_word(DDRAM_ADDR));/assign DDRAM_ADDR = hs_ddr_addr;/
no_quiesce_m0|s/wire       st0     = (state == 3'd0) \& ~quiesce_s\[1\];/wire       st0     = (state == 3'd0);/
no_quiesce_m2|s/wire        q2_block = quiesce_s\[1\] \& ~|m2_wleft;/wire        q2_block = 1'b0;/
idle_ignores_owed|s/~|owe_a \& ~|owe_b \& ~|wl_a \& ~|wl_b;/1'b1;/
edge_burst|s/^\tx_up <= .*/\tx_up <= 1'b0;/; s/^\tx_dn <= .*/\tx_dn <= 1'b0;/
F
[ $fail = 0 ] && echo "PASSED: minimig_split, $n planted faults caught" || { echo "FAILED: minimig_split"; exit 1; }
