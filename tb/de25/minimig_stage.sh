#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The STAGE copier (minimig_stage_tb.sv): header and seq, every DONE status, BadRange before any write, Refused,
# Busy, the link's userio path beside it, reset mid-copy; the DE10 arm (its extent, the A2065's port shared through
# stg_arb, no MISTER_DE25); then planted faults, each of which must fail.
# usage: tb/de25/minimig_stage.sh   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_stage.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
REST="de25/rtl/minimig_uio_feed.sv rtl/userio.v rtl/minimig_m68k_bridge.v rtl/amiga_clk.v rtl/A2065/a2065_ddram_arbiter.v"
bench() { # NAME STAGE_FILE ARGS [DEFS]
	run "iverilog -g2012 ${4:--DMISTER_DE25} $3 -o $out/$1.vvp -s minimig_stage_tb tb/de25/minimig_stage_tb.sv $2 $REST 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding\|timescale' | head -20; vvp -n $out/$1.vvp | tail -6" > "$out/$1.log" 2>&1
	grep -q '^PASS ' "$out/$1.log"
}
fail=0
for s in 1 2 3; do
	if bench seed$s de25/rtl/minimig_stage.sv "-P minimig_stage_tb.SEED=$s"; then sed "s/^/seed$s: /" "$out/seed$s.log" | grep -v 'finish called'
	else sed "s/^/seed$s: /" "$out/seed$s.log"; fail=1; fi
done
for s in 1 2; do
	if bench de10_seed$s de25/rtl/minimig_stage.sv "-P minimig_stage_tb.SEED=$s" "-DMISTER_LW -DMM_TB_DE10"; then
		sed "s/^/de10 seed$s: /" "$out/de10_seed$s.log" | grep -v 'finish called'
	else sed "s/^/de10 seed$s: /" "$out/de10_seed$s.log"; fail=1; fi
done
n=0
fault() { # NAME SED
	m="$out/$1.sv"
	sed "$2" de25/rtl/minimig_stage.sv > "$m"
	if cmp -s de25/rtl/minimig_stage.sv "$m"; then echo "FAIL fault $1: the edit matched nothing"; fail=1; return; fi
	n=$((n + 1))
	if bench "$1" "$m" ""; then echo "FAIL fault $1: not caught"; fail=1
	elif ! grep -q '^FAIL' "$out/$1.log"; then echo "FAIL fault $1: did not run"; sed 's/^/  /' "$out/$1.log" | head -5; fail=1
	else echo "ok fault $1: caught ($(grep -m1 '^FAIL' "$out/$1.log" | cut -c1-110))"; fi
}
fault no_seq_check  's/if (w_lo != MAGIC || w_hi != seq)/if (w_lo != MAGIC)/'
fault no_range      's/if (!range_ok) begin fin_s <= BADRANGE/if (1'"'"'b0) begin fin_s <= BADRANGE/'
fault odd_len_ok    's/ \&\& !dest\[0\] \&\& !len\[0\];/ \&\& !dest[0];/'
fault byte_lane     's/buf_w\[{p\[2:0\], 3.b000} +: 8\]/buf_w[{~p[2:0], 3'"'"'b000} +: 8]/'
fault no_abandon    's/if (st != IDLE \&\& st != FIN \&\& !hlt) begin/if (1'"'"'b0) begin/'
fault early_release 's/if (!uio || !own) begin/if (1'"'"'b1) begin/'
fault no_busy_guard 's/IDLE: if (bell) begin/IDLE, NEXT: if (bell) begin/'
fault seq_low_byte  's/assign done = {seq\[23:0\], status};/assign done = {seq[31:8], status};/'
[ $fail = 0 ] && echo "PASSED: minimig_stage, $n planted faults caught" || { echo "FAILED: minimig_stage"; exit 1; }
