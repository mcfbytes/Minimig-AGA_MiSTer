#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# rtl/ddram_ctrl.v with MISTER_DE25_DDRAM2: the window on DDRAM at WBASE, fast RAM on DDRAM2, both sides of each window
# edge, chip DMA, 32-bit writes, quiesces with the clock stopped, resets at any moment, FB_BASE (minimig_split_tb.sv); the build's map, then
# one with WBASE moved; the same with the qsf's low-latency DDRAM2 (the real ddr_ll, minimig_lp4b_model.sv); then faults.
# usage: tb/de25/minimig_split.sh [quick]   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_split.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
ops=60000; [ "${1:-}" != quick ] || ops=24000
SRC="tb/de25/minimig_split_tb.sv tb/de25/minimig_ddr_model.sv rtl/cpu_cache_new.v rtl/A2065/a2065_ddram_arbiter.v rtl/sim/system/sim_lib/dpram.sv sys/de25/de25_ddram_split.sv de25/rtl/minimig_ddr_win.sv"
D="-DMISTER_DE25 -DMISTER_DE25_DDRAM2 -I."
# the low-latency port as Minimig_DE25.qsf sets it
LL=$(sed -n 's/^set_global_assignment -name VERILOG_MACRO "\(MISTER_DE25_DDRAM2_\(LL\|FAST\|AP\)\)=1"$/-D\1/p' Minimig_DE25.qsf | tr '\n' ' ')
case $LL in *_LL*_FAST*_AP*) ;; *) echo "FAIL minimig_split: the qsf's low-latency macros are '$LL'"; exit 1;; esac
LLSRC="-DMISTER_LW tb/de25/minimig_lp4b_model.sv sys/de25/ddr_axi4.sv sys/lw_cdc.sv"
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
[ "$ops" -lt 20000 ] || ops=20000   # the port's fast clock makes these runs slow
bench ll rtl/ddram_ctrl.v "$LL $LLSRC sys/de25/ddr_ll.sv" || fail=1
# ddr_ll's BUSY only answers a command, so a word under BUSY is chance (0 or 1 a run); a copy whose BUSY also rises alone gives 4 or 5
sed 's/((c_read | c_write) & (wblk | (in_b ? rd_try : rblk)))/(wblk | (in_b ? rd_try : rblk))/' sys/de25/ddr_ll.sv > "$out/ll_busy.sv"
if cmp -s sys/de25/ddr_ll.sv "$out/ll_busy.sv"; then echo "FAIL ll_busy: the edit matched nothing"; fail=1
else bench ll_busy rtl/ddram_ctrl.v "$LL $LLSRC $out/ll_busy.sv -P minimig_split_tb.BUSYW=1" || fail=1; fi
if [ "${1:-}" != quick ]; then
	bench ll_s5 rtl/ddram_ctrl.v "$LL $LLSRC sys/de25/ddr_ll.sv -P minimig_split_tb.SEED=5" || fail=1
	bench ll_moved rtl/ddram_ctrl.v "$MOVED $LL $LLSRC sys/de25/ddr_ll.sv -P minimig_split_tb.SEED=3" || fail=1
fi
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
reset_drops_held|s/^\telse h_v <= (u_read | u_write) \& d_waitrequest;/&\n\tif(rst) h_v <= 0;/
split_rst_open|s/\.rst(port_rst_s\[1\])/.rst(1'b0)/
idle_keeps_lost|s/^\tif(p_lost) begin/\tif(1'b0) begin/
edge_burst|s/^\tx_up <= .*/\tx_up <= 1'b0;/; s/^\tx_dn <= .*/\tx_dn <= 1'b0;/
F
# faults in ddr_ll that only this core's traffic would show: each must fail
while IFS='|' read -r name expr; do
	case $name in ''|'#'*) continue;; esac
	n=$((n + 1))
	sed "$expr" sys/de25/ddr_ll.sv > "$out/l$n.sv"
	if cmp -s sys/de25/ddr_ll.sv "$out/l$n.sv"; then echo "FAIL fault $name: the edit matched nothing"; fail=1; continue; fi
	if bench "fault_$name" rtl/ddram_ctrl.v "$LL $LLSRC $out/l$n.sv" >/dev/null 2>&1; then echo "FAIL fault $name: not caught"; fail=1
	elif ! grep '^FAIL ' "$out/fault_$name.log" | grep -qv 'no read across'; then echo "FAIL fault $name: only the coverage check failed"; fail=1
	else echo "ok fault $name: caught ($(grep -m1 '^FAIL' "$out/fault_$name.log" | cut -c1-110))"; fi
done <<'F'
ll_no_hazard|s/hz = 1'b1;/hz = 1'b0;/g
ll_byte_enables|s/^\t\t\t\tif (c_byteenable\[li\]) begin/\t\t\t\tbegin/
ll_page|s/rp_l <= go_new ? r_l + {20'd0, nb} : r_l;/rp_l <= r_l;/
F
[ $fail = 0 ] && echo "PASSED: minimig_split, $n planted faults caught" || { echo "FAILED: minimig_split"; exit 1; }
