#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# MR3b (minimig_mr3_tb.sv): a Kickstart upload while DDRAM2 calibrates lands in SDRAM with MISTER_DE25_DDRAM2_SELF_HOLD
# (the 68k and Paula held by the core), and is lost under the default shell (emu RESET = ~cram_ok): both must PASS.
# usage: tb/de25/minimig_mr3.sh   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_mr3.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
SRC="tb/de25/minimig_mr3_tb.sv tb/de25/minimig_sdram_model.sv rtl/userio.v rtl/minimig_m68k_bridge.v rtl/amiga_clk.v rtl/gary.v rtl/minimig_bankmapper.v rtl/minimig_sram_bridge.v rtl/chipdma_arb.v rtl/memory_router.v rtl/cpu_cache_new.v rtl/sim/system/sim_lib/dpram.sv de25/rtl/sdram_ctrl_a5.v"
bench() { # NAME DEFINES
	run "iverilog -g2012 -DMISTER_DE25 -o $out/$1.vvp -s minimig_mr3_tb $2 $SRC 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding\|timescale' | head -20; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD' | tail -8" > "$out/$1.log" 2>&1
	sed "s/^/$1: /" "$out/$1.log" | grep -v 'finish called' || :
	grep -q '^PASS ' "$out/$1.log"
}
fail=0
bench self_hold "-P minimig_mr3_tb.SELF_HOLD=1" || fail=1
bench self_hold_gap7 "-P minimig_mr3_tb.SELF_HOLD=1 -P minimig_mr3_tb.GAP=7 -P minimig_mr3_tb.SEED=7 -P minimig_mr3_tb.T114=8730" || fail=1
bench default_shell "-P minimig_mr3_tb.SELF_HOLD=0" || fail=1
[ $fail = 0 ] && echo "PASSED: minimig_mr3" || { echo "FAILED: minimig_mr3"; exit 1; }
