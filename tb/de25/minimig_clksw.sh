#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The region switch (de25/rtl/pll.sv) under traffic (minimig_clksw_tb.sv): swept PLL phases, the generated intelclkctrl
# RTL if present (MM_CLKMUX_GEN), then each planted fault must fail (de25/ROUTEA-NOTES.md, "The switch and reset").
# usage: tb/de25/minimig_clksw.sh [quick]   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local), MM_CLKMUX_RTL
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_clksw.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
SRC="tb/de25/minimig_clksw_tb.sv tb/de25/minimig_sdram_model.sv rtl/amiga_clk.v rtl/cpu_cache_new.v rtl/sim/system/sim_lib/dpram.sv de25/rtl/sdram_ctrl_a5.v"
bench() { # NAME PLL_FILE DEFINES
	run "iverilog -g2012 -o $out/$1.vvp -s minimig_clksw_tb $3 $SRC $2 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding' | head -20; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD' | tail -14" > "$out/$1.log" 2>&1
	sed "s/^/$1: /" "$out/$1.log" | grep -v 'finish called' || :
	grep -q '^PASS ' "$out/$1.log"
}
M="tb/de25/minimig_clk_models.sv"
fail=0
bench v1234 "de25/rtl/pll.sv $M" "" || fail=1
if [ "${1:-}" != quick ]; then
	bench v0 "de25/rtl/pll.sv $M" "-P minimig_clksw_tb.VID_START=0 -P minimig_clksw_tb.SEED=7" || fail=1
	bench v4400 "de25/rtl/pll.sv $M" "-P minimig_clksw_tb.VID_START=4400 -P minimig_clksw_tb.SEED=3 -P minimig_clksw_tb.SWITCHES=8" || fail=1
	bench v7777_p45 "de25/rtl/pll.sv $M" "-P minimig_clksw_tb.VID_START=7777 -P minimig_clksw_tb.P_PS=5000 -P minimig_clksw_tb.SEED=11" || fail=1
fi
gen=${MM_CLKMUX_RTL:-/mnt/source/minimig-g1f/de25/ip_core/mm_clkmux/intelclkctrl_201/synth/mm_clkmux_intelclkctrl_201_o5z5vqy.v}
if [ -f "$gen" ]; then
	cp "$gen" "$out/gen.v"
	printf 'module mm_clkmux(input wire inclk0x, inclk1x, clkselect, output wire outclk);\nmm_clkmux_intelclkctrl_201_o5z5vqy g(.inclk0x(inclk0x), .inclk1x(inclk1x), .clkselect(clkselect), .outclk(outclk));\nendmodule\n' > "$out/genw.v"
	bench gen "de25/rtl/pll.sv $M $out/gen.v $out/genw.v" "-DMM_CLKMUX_GEN -P minimig_clksw_tb.VID_START=2222 -P minimig_clksw_tb.SEED=5" || fail=1
else echo "note: no generated intelclkctrl RTL ($gen): the model only"; fi
# planted faults in pll.sv: each must fail
n=0
while IFS='|' read -r name expr; do
	case $name in ''|'#'*) continue;; esac
	n=$((n + 1))
	sed "$expr" de25/rtl/pll.sv > "$out/f$n.sv"
	if cmp -s de25/rtl/pll.sv "$out/f$n.sv"; then echo "FAIL fault $name: the edit matched nothing"; fail=1; continue; fi
	if bench "fault_$name" "$out/f$n.sv $M" "-P minimig_clksw_tb.SWITCHES=3" >/dev/null 2>&1; then
		echo "FAIL fault $name: not caught"; fail=1
	else echo "ok fault $name: caught ($(grep -m1 '^FAIL ' "$out/fault_$name.log" | cut -c1-110))"; fi
done <<'F'
reset_at_select|s/quiesce <= 1'b1; rhold <= 1'b1; st <= ST_DRAIN;/quiesce <= 1'b1; st <= ST_DRAIN;/;s/ena <= 1'b0; sel <= tgt;/ena <= 1'b0; sel <= tgt; rhold <= 1'b1;/
release_at_select|s/ena <= 1'b0; sel <= tgt;/ena <= 1'b0; sel <= tgt; rhold <= 1'b0;/
no_drain|s/ST_DRAIN: if (s_park\[1\] \& s_idle\[1\])/ST_DRAIN: if (1'b1)/
no_ddr_drain|s/ST_DRAIN: if (s_park\[1\] \& s_idle\[1\])/ST_DRAIN: if (s_park[1])/
F
[ $fail = 0 ] && echo "PASSED: minimig_clksw, $n planted faults caught" || { echo "FAILED: minimig_clksw"; exit 1; }
