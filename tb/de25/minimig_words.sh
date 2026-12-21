#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The WORDS block (minimig_words_tb.sv): lw_sys_window's kind-6 entry, the role table, side-effect-free mirrored
# reads, write-role stores behind the enable, PAD K9's code set; build 2's four roles, then Minimig.sv's own table
# (build 3, count 8) against BUILD3.md 2 and Main's refusal rules; the ring-1 fence (minimig_wfence_tb.sv); then
# planted faults, each of which must fail. The DE10 arm: Minimig_LWO.qsf's count and Minimig.sv's `elsif MISTER_LW
# table (its extent from de10/rtl/minimig_ddr_map.vh, MM_TB_DE10), with the table's faults planted there too.
# usage: tb/de25/minimig_words.sh   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_words.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
fail=0
# the qsf's count is the number of roles Minimig.sv lists
N=$(sed -n 's/.*VERILOG_MACRO "MISTER_LW_WORDS=\([0-9]*\)".*/\1/p' Minimig_DE25.qsf)
roles() { # MINIMIG_SV OUT [ARM]: Minimig.sv's role table, read words and DiskStanding strobe (arm 1 DE25, 2 DE10)
	{ [ "${3:-1}" = 2 ] && echo '`include "de10/rtl/minimig_ddr_map.vh"'
	  awk -v k="${3:-1}" '/^assign LW_WORDS_ROLE/ { n++; p = (n == k) } p { print } /^assign fdd_lw_std/ { p = 0 }' "$1"; } > "$2"
}
roles Minimig.sv "$out/roles.vh"
c=$(awk '/^assign LW_WORDS_ROLE/,/;/' "$out/roles.vh" | grep -o "32'h" | wc -l)
if [ "$N" != 8 ] || [ "$c" != "$N" ]; then echo "FAIL qsf MISTER_LW_WORDS=$N, Minimig.sv lists $c roles (build 3: 8)"; fail=1
else echo "ok qsf MISTER_LW_WORDS=$N, Minimig.sv lists $c roles"; fi
N10=$(sed -n 's/.*VERILOG_MACRO "MISTER_LW_WORDS=\([0-9]*\)".*/\1/p' Minimig_LWO.qsf)
mkdir -p "$out/de10.d"; roles Minimig.sv "$out/de10.d/roles.vh" 2
c=$(awk '/^assign LW_WORDS_ROLE/,/;/' "$out/de10.d/roles.vh" | grep -o "32'h" | wc -l)
if [ "$N10" != 8 ] || [ "$c" != "$N10" ]; then echo "FAIL Minimig_LWO.qsf MISTER_LW_WORDS=$N10, the DE10 arm lists $c roles"; fail=1
else echo "ok Minimig_LWO.qsf MISTER_LW_WORDS=$N10, the DE10 arm lists $c roles"; fi
DEFS="-DMISTER_LW -DMISTER_LW_PAD -DMISTER_LW_KBM -DMISTER_LW_KBM_CODES=1"
bench() { # NAME WORDS_FILE WINDOW_FILE N [ROLES_DIR]
	if [ -n "${5:-}" ]; then d="-DB3 -I$5"; else d=""; fi
	run "iverilog -g2012 $DEFS ${XD:-} -DMISTER_LW_WORDS=$4 $d -P minimig_words_tb.N=$4 -o $out/$1.vvp -s minimig_words_tb tb/de25/minimig_words_tb.sv $3 $2 sys/lw_pad.sv sys/lw_cdc.sv 2>&1 | head -20; vvp -n $out/$1.vvp | tail -14" > "$out/$1.log" 2>&1
	grep -q '^PASS ' "$out/$1.log"
}
FDEFS="-DMISTER_OCRAM -DMISTER_OCRAM_FIO -DMISTER_LW -DMISTER_LW_LANE -DMISTER_LW_WORDS=8"
fence() { # NAME RX_FILE WORDS_FILE SEED
	run "iverilog -g2012 $FDEFS -P minimig_wfence_tb.SEED=$4 -o $out/$1.vvp -s minimig_wfence_tb tb/de25/minimig_wfence_tb.sv $2 sys/lw_lane.sv $3 sys/lw_cdc.sv 2>&1 | head -20; vvp -n $out/$1.vvp | tail -6" > "$out/$1.log" 2>&1
	grep -q '^PASS ' "$out/$1.log"
}
show() { if [ "$2" = 0 ]; then sed "s/^/$1: /" "$out/$1.log" | grep -v 'finish called'; else sed "s/^/$1: /" "$out/$1.log"; fail=1; fi; }
bench base sys/lw_words.sv sys/lw_sys_window.sv 4 && r=0 || r=1; show base $r
bench b3 sys/lw_words.sv sys/lw_sys_window.sv 8 "$out" && r=0 || r=1; show b3 $r
XD=-DMM_TB_DE10 bench de10 sys/lw_words.sv sys/lw_sys_window.sv 8 "$out/de10.d" && r=0 || r=1; show de10 $r
for s in 1 2; do fence fence$s sys/hps_ocram_rx.sv sys/lw_words.sv $s && r=0 || r=1; show fence$s $r; done
n=0
fault() { # NAME FILE SED
	f=$2; m="$out/$1.$(basename "$f")"
	sed "$3" "$f" > "$m"
	if cmp -s "$f" "$m"; then echo "FAIL fault $1: the edit matched nothing"; fail=1; return; fi
	n=$((n + 1))
	case $f in
		sys/lw_words.sv) bench "$1" "$m" sys/lw_sys_window.sv 4 && r=0 || r=1 ;;
		sys/lw_sys_window.sv) bench "$1" sys/lw_words.sv "$m" 4 && r=0 || r=1 ;;
		Minimig.sv) mkdir -p "$out/$1.d"; roles "$m" "$out/$1.d/roles.vh" "${ARM:-1}"
			bench "$1" sys/lw_words.sv sys/lw_sys_window.sv 8 "$out/$1.d" && r=0 || r=1 ;;
		sys/hps_ocram_rx.sv) fence "$1" "$m" sys/lw_words.sv 1 && r=0 || r=1 ;;
	esac
	if [ $r = 0 ]; then echo "FAIL fault $1: not caught"; fail=1
	elif ! grep -q '^FAIL' "$out/$1.log"; then echo "FAIL fault $1: did not run"; sed 's/^/  /' "$out/$1.log" | head -5; fail=1
	else echo "ok fault $1: caught ($(grep -m1 '^FAIL' "$out/$1.log" | cut -c1-110))"; fi
}
fault read_side_effect sys/lw_words.sv 's/wire        st  = write \&\& wsel/wire        st  = (write || 1) \&\& wsel/'
fault offset_off_by_4  sys/lw_words.sv "s/8'h80 + {2'd0, tr, 2'd0}/8'h84 + {2'd0, tr, 2'd0}/"
fault no_dir_check     sys/lw_words.sv 's/\&\& wsl < N \&\& is_wr\[wsl\]/\&\& wsl < N/'
fault stale_mirror     sys/lw_words.sv 's/if (r_v) mir\[r_q\[35:32\]\] <= r_q\[31:0\];/if (r_v \&\& !mir[r_q[35:32]]) mir[r_q[35:32]] <= r_q[31:0];/'
fault offset_in_table  sys/lw_words.sv "s/8'h80 + {2'd0, tr, 2'd0}/8'h10 + {2'd0, tr, 2'd0}/"
fault kind_5           sys/lw_sys_window.sv "s/localparam \[15:0\] WRD_KIND  = 16'd6;/localparam [15:0] WRD_KIND  = 16'd5;/"
fault k9_bit1          sys/lw_sys_window.sv 's/& 32.d3) << 1)/\& 32'"'"'d3))/'
fault ungated_store    sys/lw_sys_window.sv 's/.wsel(w_wrd), .write(wr),/.wsel(w_wrd), .write(lw_write),/'
fault dup_role         Minimig.sv "s/assign LW_WORDS_ROLE = {32'h0004_0001,/assign LW_WORDS_ROLE = {32'h0003_0001,/"
fault standing_read    Minimig.sv "s/32'h0103_0003, 32'h0003_0002/32'h0003_0003, 32'h0003_0002/"
fault fifo_req_swap    Minimig.sv "s/fdd_lw_rd\[47:32\], fdd_lw_rd\[31:0\],/fdd_lw_rd[31:16], fdd_lw_rd[15:0],/"
fault standing_index   Minimig.sv "s/LW_WORDS_WI == 4'd6;/LW_WORDS_WI == 4'd5;/"
fault no_fence         sys/hps_ocram_rx.sv "s/if (WN == 0) a_go <= 1'b1;/if (1) a_go <= 1'b1;/"
fault short_fence      sys/hps_ocram_rx.sv "s/localparam \[4:0\] FWN = WN + 1;/localparam [4:0] FWN = WN - 4;/"
ARM=2; XD=-DMM_TB_DE10
fault de10_dup_role       Minimig.sv "s/assign LW_WORDS_ROLE = {32'h0004_0001,/assign LW_WORDS_ROLE = {32'h0003_0001,/"
fault de10_standing_read  Minimig.sv "s/32'h0103_0003, 32'h0003_0002/32'h0003_0003, 32'h0003_0002/"
fault de10_fifo_req_swap  Minimig.sv "s/fdd_lw_rd\[47:32\], fdd_lw_rd\[31:0\],/fdd_lw_rd[31:16], fdd_lw_rd[15:0],/"
fault de10_standing_index Minimig.sv "s/LW_WORDS_WI == 4'd6;/LW_WORDS_WI == 4'd5;/"
fault de10_extent_swap    Minimig.sv 's/`MM_DE10_STAGE_SIZE, `MM_DE10_STAGE_BASE,/`MM_DE10_STAGE_BASE, `MM_DE10_STAGE_SIZE,/'
[ $fail = 0 ] && echo "PASSED: minimig_words, $n planted faults caught" || { echo "FAILED: minimig_words"; exit 1; }
