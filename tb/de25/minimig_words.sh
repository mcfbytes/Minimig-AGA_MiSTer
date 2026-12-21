#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The WORDS block (minimig_words_tb.sv): lw_sys_window's kind-6 entry, the role table, side-effect-free mirrored
# reads, write-role stores behind the enable, PAD K9's code set; then planted faults, each of which must fail.
# usage: tb/de25/minimig_words.sh   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_words.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
DEFS="-DMISTER_LW -DMISTER_LW_PAD -DMISTER_LW_KBM -DMISTER_LW_KBM_CODES=1 -DMISTER_LW_WORDS=4"
bench() { # NAME WORDS_FILE WINDOW_FILE
	run "iverilog -g2012 $DEFS -o $out/$1.vvp -s minimig_words_tb tb/de25/minimig_words_tb.sv $3 $2 sys/lw_pad.sv sys/lw_cdc.sv 2>&1 | head -20; vvp -n $out/$1.vvp | tail -14" > "$out/$1.log" 2>&1
	grep -q '^PASS ' "$out/$1.log"
}
fail=0
if bench base sys/lw_words.sv sys/lw_sys_window.sv; then sed 's/^/base: /' "$out/base.log"
else sed 's/^/base: /' "$out/base.log"; fail=1; fi
n=0
fault() { # NAME FILE SED
	f=$2; m="$out/$1.$(basename "$f")"
	sed "$3" "$f" > "$m"
	if cmp -s "$f" "$m"; then echo "FAIL fault $1: the edit matched nothing"; fail=1; return; fi
	n=$((n + 1))
	case $f in
		sys/lw_words.sv) w=$m; x=sys/lw_sys_window.sv ;;
		*) w=sys/lw_words.sv; x=$m ;;
	esac
	if bench "$1" "$w" "$x"; then echo "FAIL fault $1: not caught"; fail=1
	elif ! grep -q '^FAIL' "$out/$1.log"; then echo "FAIL fault $1: did not run"; sed 's/^/  /' "$out/$1.log" | head -5; fail=1
	else echo "ok fault $1: caught ($(grep -m1 '^FAIL' "$out/$1.log" | cut -c1-110))"; fi
}
fault read_side_effect sys/lw_words.sv 's/wire        st  = write \&\& wsel/wire        st  = (write || 1) \&\& wsel/'
fault offset_off_by_4  sys/lw_words.sv "s/8'h80 + {2'd0, tr, 2'd0}/8'h84 + {2'd0, tr, 2'd0}/"
fault no_dir_check     sys/lw_words.sv 's/\&\& wsl < N \&\& is_wr\[wsl\]/\&\& wsl < N/'
fault stale_mirror     sys/lw_words.sv 's/if (r_v) mir\[r_q\[35:32\]\] <= r_q\[31:0\];/if (r_v \&\& !mir[r_q[35:32]]) mir[r_q[35:32]] <= r_q[31:0];/'
fault kind_5           sys/lw_sys_window.sv "s/localparam \[15:0\] WRD_KIND  = 16'd6;/localparam [15:0] WRD_KIND  = 16'd5;/"
fault k9_bit1          sys/lw_sys_window.sv 's/& 32.d3) << 1)/\& 32'"'"'d3))/'
fault ungated_store    sys/lw_sys_window.sv 's/.wsel(w_wrd), .write(wr),/.wsel(w_wrd), .write(lw_write),/'
[ $fail = 0 ] && echo "PASSED: minimig_words, $n planted faults caught" || { echo "FAILED: minimig_words"; exit 1; }
