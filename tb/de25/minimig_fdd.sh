#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The floppy on WORDS and ring 1 (minimig_fdd_tb.sv, de25/BUILD3.md 3-5) at GAP 4-7, and {DiskRequest, Ide} with the
# 0x64 tag's sink gate (minimig_ide63_tb.sv); the DE10 arm (MISTER_LW without MISTER_DE25, as Minimig_LWO.qsf builds
# it) at GAP 5; then planted faults, each of which must fail.
# usage: tb/de25/minimig_fdd.sh   env: DE25_TB_OUT, DE25_TB_IMAGE (default de25-tb-iv:local)
set -eu
cd "$(dirname "$0")/../.."
mkdir -p "${DE25_TB_OUT:-tb/out/de25}"
out=$(mktemp -d "${DE25_TB_OUT:-tb/out/de25}/minimig_fdd.XXXXXX"); out=$(cd "$out" && pwd); trap 'rm -rf "$out"' EXIT
run() {
	if command -v iverilog >/dev/null 2>&1; then sh -c "$1"
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" "${DE25_TB_IMAGE:-de25-tb-iv:local}" sh -c "$1"; fi
}
FLOPPY="rtl/paula_floppy_fifo.v rtl/MiSTerFloppyPLL.v rtl/MiSTerFloppyFifo.v rtl/MiSTerFloppySHUGART.v rtl/MiSTerFloppyi2c.v rtl/MiSTerFloppyRAWIO.v rtl/MiSTerFloppyVirtualFluxDrive.v"
Q="grep -v 'sorry: constant selects\|warning: Port\|Padding\|timescale\|explicit lifetime\|MiSTerFloppyi2c' | head -20"
fdd() { # NAME PAULA_FLOPPY TRK ARGS
	run "iverilog -g2012 ${BD:--DMISTER_DE25 -DMISTER_LW} $4 -o $out/$1.vvp -s minimig_fdd_tb tb/de25/minimig_fdd_tb.sv $2 $3 $FLOPPY 2>&1 | $Q; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD\|finish called' | tail -18" > "$out/$1.log" 2>&1
	grep -q '^PASS ' "$out/$1.log"
}
ide() { # NAME HPS_EXT
	run "iverilog -g2012 ${BD:--DMISTER_DE25 -DMISTER_LW} -o $out/$1.vvp -s minimig_ide63_tb tb/de25/minimig_ide63_tb.sv $2 2>&1 | $Q; vvp -n $out/$1.vvp | grep -v '^Warning\|^VCD\|finish called' | tail -10" > "$out/$1.log" 2>&1
	grep -q '^PASS ' "$out/$1.log"
}
fail=0
for g in 4 5 6 7; do
	if fdd gap$g rtl/paula_floppy.v de25/rtl/minimig_fdd_trk.sv "-P minimig_fdd_tb.GAP=$g -P minimig_fdd_tb.SEED=$g"; then sed "s/^/gap$g: /" "$out/gap$g.log"
	else sed "s/^/gap$g: /" "$out/gap$g.log"; fail=1; fi
done
if ide ide hps_ext.v; then sed "s/^/ide: /" "$out/ide.log"; else sed "s/^/ide: /" "$out/ide.log"; fail=1; fi
if BD=-DMISTER_LW fdd de10_gap5 rtl/paula_floppy.v de25/rtl/minimig_fdd_trk.sv "-P minimig_fdd_tb.GAP=5 -P minimig_fdd_tb.SEED=5"
then sed "s/^/de10 gap5: /" "$out/de10_gap5.log"; else sed "s/^/de10 gap5: /" "$out/de10_gap5.log"; fail=1; fi
if BD=-DMISTER_LW ide de10_ide hps_ext.v; then sed "s/^/de10 ide: /" "$out/de10_ide.log"
else sed "s/^/de10 ide: /" "$out/de10_ide.log"; fail=1; fi
n=0
fault() { # NAME FILE SED
	f=$2; m="$out/$1.$(basename "$f")"
	sed "$3" "$f" > "$m"
	if cmp -s "$f" "$m"; then echo "FAIL fault $1: the edit matched nothing"; fail=1; return; fi
	n=$((n + 1))
	case $f in
		hps_ext.v) ide "$1" "$m" && r=0 || r=1 ;;
		rtl/paula_floppy.v) fdd "$1" "$m" de25/rtl/minimig_fdd_trk.sv "" && r=0 || r=1 ;;
		*) fdd "$1" rtl/paula_floppy.v "$m" "" && r=0 || r=1 ;;
	esac
	if [ $r = 0 ]; then echo "FAIL fault $1: not caught"; fail=1
	elif ! grep -q '^FAIL' "$out/$1.log"; then echo "FAIL fault $1: did not run"; sed 's/^/  /' "$out/$1.log" | head -5; fail=1
	else echo "ok fault $1: caught ($(grep -m1 '^FAIL' "$out/$1.log" | cut -c1-110))"; fi
}
fault track_as_capture  rtl/paula_floppy.v 's/(trackwr \& stbdat_l));/(trackwr \& stbdat));/; s/wire stbdat_t = trk_stb \& ~trackwr;/wire stbdat_t = trk_stb;/'
fault write_not_gated   rtl/paula_floppy.v 's/wire stbdat_t = trk_stb \& ~trackwr;/wire stbdat_t = trk_stb;/'
fault no_store_dma      rtl/paula_floppy.v 's/|| std_stb || (flux_inuse)/|| (flux_inuse)/'
fault store_no_present  rtl/paula_floppy.v 's/disk_present\[3:0\]} <= std_d\[11:0\];/disk_present[3:0]} <= 12'"'"'d0;/'
fault fifo_swap         rtl/paula_floppy.v 's/fdd_lw_rd <= {hostRead ?/fdd_lw_rd <= {trk_wr ?/'
fault sync_on_rx_data   rtl/paula_floppy.v 's/dsksync\[15:0\]==rxd\[15:0\]/dsksync[15:0]==rx_data[15:0]/'
fault tag_no_track      de25/rtl/minimig_fdd_trk.sv "s/16'h01FF) == 16'd0/16'h0100) == 16'd0/"
fault tag_no_read_bit   de25/rtl/minimig_fdd_trk.sv "s/16'h01FF) == 16'd0/16'h00FF) == 16'd0/"
fault no_io_wait        de25/rtl/minimig_fdd_trk.sv "s/io_wait <= 1'b1;/io_wait <= 1'b0;/"
fault one_clk7          de25/rtl/minimig_fdd_trk.sv "s/if (!t_stb) t_stb <= 1'b1;/if (!t_stb) begin t_stb <= 1'b1; io_wait <= 1'b0; end/"
fault ide_order         hps_ext.v 's/lw_ide <= {akiko_rst_cnt, cdtv_card_dirty, cdtv_nvr_dirty,/lw_ide <= {akiko_rst_cnt, cdtv_nvr_dirty, cdtv_card_dirty,/'
fault tag_selects_sink  hps_ext.v "s/if(byte_cnt == 1 \&\& cmd != 'h64) begin/if(byte_cnt == 1) begin/"
[ $fail = 0 ] && echo "PASSED: minimig_fdd, $n planted faults caught" || { echo "FAILED: minimig_fdd"; exit 1; }
