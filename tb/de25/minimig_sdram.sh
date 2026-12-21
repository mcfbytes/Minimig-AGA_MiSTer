#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The S1 SDRAM controller (de25/rtl/sdram_ctrl_a5.v) against an IS42VM16320G model with timing checks, in lockstep
# with the DE10 rtl/sdram_ctrl.v (minimig_sdram_tb.sv), PAL and NTSC; then each planted fault must fail.
# usage: tb/de25/minimig_sdram.sh [quick]   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_sdram.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
slots=320000; [ "${1:-}" != quick ] || slots=40000
# the DE10 controller under its own name, its inout reg as a net
sed -e 's/^module sdram_ctrl$/module sdram_ctrl_de10/' -e 's/inout  reg \[15:0\] sd_data,/inout      [15:0] sd_data,/' \
	-e 's/sd_data <= p_oe ? p_data : 16.hZZZZ;/sd_data_r <= p_oe ? p_data : 16'"'"'hZZZZ;/' \
	-e 's/^assign sd_cs = 0;$/reg [15:0] sd_data_r; assign sd_data = sd_data_r;\nassign sd_cs = 0;/' rtl/sdram_ctrl.v > "$out/de10.v"
grep -q 'module sdram_ctrl_de10' "$out/de10.v" && grep -q 'sd_data_r <=' "$out/de10.v"
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
SRC="tb/de25/minimig_sdram_tb.sv tb/de25/minimig_sdram_model.sv rtl/amiga_clk.v rtl/cpu_cache_new.v rtl/sim/system/sim_lib/dpram.sv"
bench() { # NAME CTRL_FILE DEFINES
	run "iverilog -g2012 -o $out/$1.vvp -s minimig_sdram_tb -P minimig_sdram_tb.SLOTS=$slots $3 $SRC $out/de10.v $2 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding' | head -20; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD' | tail -14" > "$out/$1.log" 2>&1
	sed "s/^/$1: /" "$out/$1.log" | grep -v 'finish called' || :
	grep -q '^PASS ' "$out/$1.log"
}
fail=0
bench pal de25/rtl/sdram_ctrl_a5.v "" || fail=1
bench ntsc de25/rtl/sdram_ctrl_a5.v "-P minimig_sdram_tb.T114=8730" || fail=1
[ "${1:-}" = quick ] || bench pal_p45 de25/rtl/sdram_ctrl_a5.v "-P minimig_sdram_tb.P_PS=5000" || fail=1
# planted faults: each must fail
slots=12000; QP="-P minimig_sdram_tb.QPERIOD=3000"
n=0
while IFS='|' read -r name expr; do
	case $name in ''|'#'*) continue;; esac
	n=$((n + 1))
	sed "$expr" de25/rtl/sdram_ctrl_a5.v > "$out/f$n.v"
	if cmp -s de25/rtl/sdram_ctrl_a5.v "$out/f$n.v"; then echo "FAIL fault $name: the edit matched nothing"; fail=1; continue; fi
	if bench "fault_$name" "$out/f$n.v" "$QP" >/dev/null 2>&1; then echo "FAIL fault $name: not caught"; fail=1
	else echo "ok fault $name: caught ($(grep -m1 '^FAIL \|commands while parked [1-9]' "$out/fault_$name.log" | cut -c1-110))"; fi
done < tb/de25/minimig_sdram_faults.txt
[ $fail = 0 ] && echo "PASSED: minimig_sdram, $n planted faults caught" || { echo "FAILED: minimig_sdram"; exit 1; }
