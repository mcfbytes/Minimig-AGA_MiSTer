#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The CPU's wait for fast RAM, ns from the request to ram_ready (minimig_lat_tb.sv), option by option, NTSC clk_114. The
# de10 row is a fixed delay fitted to ddrlat's 172 ns; the memory is ddr_lat_tb.sv's model, so read the rows against each other.
# usage: tb/de25/minimig_lat.sh [row ...]   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_lat.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
SRC="tb/de25/minimig_lat_tb.sv tb/de25/minimig_lp4b_model.sv rtl/ddram_ctrl.v rtl/cpu_cache_new.v rtl/A2065/a2065_ddram_arbiter.v rtl/sim/system/sim_lib/dpram.sv
 sys/de25/de25_ddram_split.sv de25/rtl/minimig_ddr_win.sv sys/de25/ddr_ll.sv sys/de25/ddr_axi4.sv sys/lw_cdc.sv"
SRC=$(echo $SRC)
want=" $* "; bad=0
printf '%-14s %s\n' row "random  max same-4K | seq+  seq-  code | wr-rnd wr-seq wr+rd | copy"
while read -r n p; do
	case $want in "  "|*" $n "*) ;; *) continue;; esac
	P=''; for x in $p; do P="$P -P minimig_lat_tb.$x"; done
	run "iverilog -g2012 -DMISTER_LW -DMISTER_DE25 -DMISTER_DE25_DDRAM2 -I. $P -o $out/$n.vvp -s minimig_lat_tb $SRC 2>/dev/null; vvp -n $out/$n.vvp" > "$out/$n.log" 2>&1 || :
	printf '%-14s %s\n' "$n" "$(sed -n 's/^ROW //p' "$out/$n.log")"
	grep -qx PASS "$out/$n.log" || { echo "FAIL $n"; tail -5 "$out/$n.log"; bad=1; }
done <<'R'
de10 DE10=1
b3 LL=0 KP=10.0 TCK=0.9375 RL=22
b3-1333 LL=0 KP=10.0
ll LL=1 AP=0 KP=10.0 TCK=0.9375 RL=22
ll-fast LL=1 AP=0 TCK=0.9375 RL=22
ll-fast-1333 LL=1 AP=0
qsf LL=1 AP=1
R
[ $bad = 0 ] && echo "PASSED: minimig_lat" || { echo "FAILED: minimig_lat"; exit 1; }
