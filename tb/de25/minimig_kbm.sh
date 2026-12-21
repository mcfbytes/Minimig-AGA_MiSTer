#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The Amiga KBM adapter (minimig_kbm_tb.sv): PAD key and mouse stores through lw_pad, minimig_lw_kbm and hps_ext must
# give userio the link's own event trace and mouse sums; the DE10 arm (no MISTER_DE25); then planted faults, each of
# which must fail.
# usage: tb/de25/minimig_kbm.sh   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_kbm.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
DEFS="-DMISTER_LW -DMISTER_LW_PAD -DMISTER_LW_KBM"
bench() { # NAME KBM_FILE HPS_EXT_FILE
	run "iverilog -g2012 ${BD--DMISTER_DE25} $DEFS -o $out/$1.vvp -s minimig_kbm_tb tb/de25/minimig_kbm_tb.sv $2 $3 sys/lw_pad.sv sys/lw_cdc.sv rtl/userio.v rtl/amiga_clk.v 2>&1 | grep -v 'sorry: constant selects\|warning: Port\|Padding\|timescale\|lifetime' | head -20; vvp -n $out/$1.vvp | tail -16" > "$out/$1.log" 2>&1
	grep -q '^PASS ' "$out/$1.log"
}
fail=0
if bench base de25/rtl/minimig_lw_kbm.sv hps_ext.v; then sed 's/^/base: /' "$out/base.log" | grep -v 'finish called'
else sed 's/^/base: /' "$out/base.log"; fail=1; fi
if BD= bench de10 de25/rtl/minimig_lw_kbm.sv hps_ext.v; then sed 's/^/de10: /' "$out/de10.log" | grep -v 'finish called'
else sed 's/^/de10: /' "$out/de10.log"; fail=1; fi
n=0
fault() { # NAME FILE SED
	m="$out/$1.$(basename "$2")"
	sed "$3" "$2" > "$m"
	if cmp -s "$2" "$m"; then echo "FAIL fault $1: the edit matched nothing"; fail=1; return; fi
	n=$((n + 1))
	case $2 in
		hps_ext.v) k=de25/rtl/minimig_lw_kbm.sv; h=$m ;;
		*) k=$m; h=hps_ext.v ;;
	esac
	if bench "$1" "$k" "$h"; then echo "FAIL fault $1: not caught"; fail=1
	elif ! grep -q '^FAIL' "$out/$1.log"; then echo "FAIL fault $1: did not run"; sed 's/^/  /' "$out/$1.log" | head -5; fail=1
	else echo "ok fault $1: caught ($(grep -m1 '^FAIL' "$out/$1.log" | cut -c1-110))"; fi
}
K=de25/rtl/minimig_lw_kbm.sv
fault xy_swapped  $K "s/ev_d <= {3'b000, e\[15:8\]}/ev_d <= {3'b000, e[23:16]}/"
fault no_wheel    $K "s/ev_d <= {3'b001, wheel}/ev_d <= {3'b001, 8'd0}/"
fault no_gap      $K 's/gap <= GAP\[5:0\];/gap <= 6'"'"'d0;/'
fault btn_bits    $K "s/ev_d <= {3'b100, pk\[7:0\]}/ev_d <= {3'b100, pk[7:1], 1'b0}/"
fault key_type    $K "s/ev_d <= {3'b010, e\[7:0\]}/ev_d <= {3'b011, e[7:0]}/"
fault ext_index   $K 's/2.d0 : idx\[0\] ? 2.d2 : 2.d1;/2'"'"'d0 : idx[0] ? 2'"'"'d1 : 2'"'"'d2;/'
fault no_level    hps_ext.v 's/^\t\t\tkbd_mouse_level <= ~kbd_mouse_level;$/\t\t\tkbd_mouse_level <= kbd_mouse_level;/'
[ $fail = 0 ] && echo "PASSED: minimig_kbm, $n planted faults caught" || { echo "FAILED: minimig_kbm"; exit 1; }
