# SPDX-License-Identifier: GPL-3.0-or-later
# The SDRAM tester's own crossings (de25/TESTER.md), after Minimig_DE25.sdc: each lands on the first flop of a pair,
# and the screen's copies of the counters (disp_*) may show a half-updated value for a frame.
set mm_t [get_registers -nowarn {*|emu|sdt|drain_s[0] *|emu|sdt|ntsc_s[0] *|emu|sdt|q_s[0] *|emu|region|mode_m[*] *|emu|region|drained_s[0] *|emu|rst50_s[0] *|emu|rst_s[0] *|emu|gate_s[0] *|emu|dq_s[0] *|emu|disp_*}]
if {[get_collection_size $mm_t] > 0} { set_false_path -to $mm_t }
# the core's c1 multicycle into ram1 (Minimig_DE25.sdc), at the tester's ram1
mm_mc {*|emu|amiga_clk|c1*} {*|emu|sdt|ram1|*} 2 "c1 to the tester's ram1"
