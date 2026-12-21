# SPDX-License-Identifier: GPL-3.0-or-later
# Minimig's own constraints on the DE25-Nano (Minimig.sdc and rtl/fx68k/fx68k.sdc with this board's names; de25/SPEC.md
# 2.3, 7 #10), read after the shell's. Two clock families reach the core through the region selectors (de25/rtl/pll.sv):
#   PAL  de25_pll_core outclk0 clk_114, outclk1 clk_sys, outclk2 the SDRAM clock (cascade, de25/core_up)
#   NTSC de25_pll_vid  outclk0 clk_114, outclk1 clk_sys, outclk2 the SDRAM clock (de25/vid_mhz)
# Each family is one VCO, timed as the DE10's one pll; the two never run at once (logically exclusive). Every
# clock-level DE10 constraint is applied to each family explicitly; the cell-level ones carry over with *| prefixes.

proc mm_clk {fam n what} {
	if {$fam eq "pal"} { set p "*|emu|pll|pll_core|de25_pll_core_outclk$n" } else { set p "*|emu|pll|pll_vid|de25_pll_vid_outclk$n" }
	set c [get_clocks -nowarn $p]
	if {[get_collection_size $c] != 1} {
		post_message -type critical_warning "Minimig_DE25.sdc: [get_collection_size $c] clocks match $p ($what), 1 expected"
	}
	return $c
}
proc mm_keep {pat what} {
	set k [get_keepers -nowarn $pat]
	if {[get_collection_size $k] == 0} {
		post_message -type critical_warning "Minimig_DE25.sdc: no keeper $pat ($what): its constraint is not applied"
	}
	return $k
}
# mm_mc FROM TO SETUP: a multicycle between two keeper patterns (hold = SETUP - 1), as Minimig.sdc writes them
proc mm_mc {from to setup what} {
	set f [mm_keep $from "$what, from"]
	set t [mm_keep $to "$what, to"]
	if {[get_collection_size $f] > 0 && [get_collection_size $t] > 0} {
		set_multicycle_path -from $f -to $t -setup $setup
		set_multicycle_path -from $f -to $t -hold [expr {$setup - 1}]
	}
}
proc mm_fp {from to what} {
	set f [mm_keep $from "$what, from"]
	if {$to eq ""} {
		if {[get_collection_size $f] > 0} { set_false_path -from $f }
	} else {
		set t [mm_keep $to "$what, to"]
		if {[get_collection_size $f] > 0 && [get_collection_size $t] > 0} { set_false_path -from $f -to $t }
	}
}

set mm_fams {pal ntsc}
foreach fam $mm_fams {
	set mm_114($fam) [mm_clk $fam 0 "$fam clk_114"]
	set mm_sys($fam) [mm_clk $fam 1 "$fam clk_sys"]
	set mm_sdr($fam) [mm_clk $fam 2 "$fam SDRAM clock"]
}
if {[get_collection_size $mm_114(pal)] > 0 && [get_collection_size $mm_114(ntsc)] > 0} {
	set_clock_groups -logically_exclusive \
		-group [get_clocks {*|emu|pll|pll_core|de25_pll_core_outclk*}] \
		-group [get_clocks {*|emu|pll|pll_vid|de25_pll_vid_outclk*}]
}

foreach fam $mm_fams {
	if {[get_collection_size $mm_114($fam)] == 0 || [get_collection_size $mm_sys($fam)] == 0} { continue }
	# Minimig.sdc "emu PLL cross-clock: counter[1]->counter[0]": every clk_sys -> clk_114 path, two clk_114 periods
	set_multicycle_path -setup 2 -from $mm_sys($fam) -to $mm_114($fam)
	set_multicycle_path -hold 1  -from $mm_sys($fam) -to $mm_114($fam)
	# Minimig.sdc's ascal multicycle from counter[0] (clk_114, CLK_VIDEO)
	set mm_asc [get_keepers -nowarn {*|sys_top|ascal|*}]
	if {[get_collection_size $mm_asc] > 0} {
		set_multicycle_path -from $mm_114($fam) -to $mm_asc -setup 2
		set_multicycle_path -from $mm_114($fam) -to $mm_asc -hold 1
	}
	# Minimig.sdc's fitter-only uncertainty adders on clk_114 -> clk_114 and clk_sys -> clk_114
	if {[string equal "quartus_fit" $::TimeQuestInfo(nameofexecutable)]} {
		set_clock_uncertainty -add -setup -from $mm_114($fam) -to $mm_114($fam) 0.4
		set_clock_uncertainty -add -setup -from $mm_sys($fam) -to $mm_114($fam) 0.4
	}
}

# Minimig.sdc's cell-level multicycles (the CPU, the chipset and the c1/c3 phases into ram1, the SDRAM controller)
mm_mc {*|emu|cpu_wrapper|cpu_inst*} {*|emu|ram*} 2 "CPU to the memory controllers"
mm_mc {*|emu|amiga_clk|cck*}        {*|emu|ram1|*} 2 "cck to ram1"
mm_mc {*|emu|minimig|*}             {*|emu|ram1|*} 2 "chipset to ram1"
mm_mc {*|emu|fastchip|akiko|*}      {*|emu|ram1|*} 2 "Akiko PBX address to ram1"
mm_mc {*|emu|chipdma_arb|*}         {*|emu|ram1|*} 2 "chipdma_arb to ram1"
mm_mc {*|emu|amiga_clk|c1*}         {*|emu|ram1|*} 2 "c1 to ram1"
mm_mc {*|emu|amiga_clk|c3*}         {*|emu|ram1|*} 2 "c3 to ram1"
mm_mc {*|emu|cpu_wrapper|cycles|hold} {*|emu|ram*} 1 "cycles hold to the memory controllers"
mm_mc {*|emu|cpu_wrapper|inflight}  {*|emu|ram*} 1 "inflight to the memory controllers"
# Minimig.sdc's "aren't really correct, but help fitting" Hq2x multicycle
set mm_hq [get_keepers -nowarn {*Hq2x*}]
if {[get_collection_size $mm_hq] > 0} {
	set_multicycle_path -to $mm_hq -setup 2
	set_multicycle_path -to $mm_hq -hold 1
}

# Minimig.sdc's false paths: the chipdma_arb -> ddram_ctrl handshake data, static configuration
mm_fp {*chipdma_arb*dma_ddr_addr_r*} {*ddram_ctrl*} "DMA address handshake"
mm_fp {*chipdma_arb*dma_ddr_wr_r*}   {*ddram_ctrl*} "DMA data handshake"
mm_fp {*chipdma_arb*dma_ddr_l_r*}    {*ddram_ctrl*} "DMA lds handshake"
mm_fp {*chipdma_arb*dma_ddr_u_r*}    {*ddram_ctrl*} "DMA uds handshake"
mm_fp {*chipdma_arb*dma_ddr_cs_r*}   {*ddram_ctrl*dmaCS_sync*} "DMA cs synchroniser"
mm_fp {*ddram_ctrl*dmaACK_r*}        {*chipdma_arb*ddr_in_ack_sync*} "DMA ack synchroniser"
mm_fp {*|emu|cpu_wrapper|z3ram_*} "" "Z3 RAM configuration"
mm_fp {*|emu|cpu_wrapper|z2ram_*} "" "Z2 RAM configuration"
mm_fp {*|emu|minimig|USERIO1|cpu_config*} "" "CPU configuration"
mm_fp {*|emu|minimig|USERIO1|ide_config*} "" "IDE configuration"
mm_fp {*|emu|minimig|USERIO1|bootrom} "" "boot ROM mode"
mm_fp {*|emu|minimig|CPU1|halt} "" "CPU halt"

# rtl/fx68k/fx68k.sdc (its *fx68k:* entity prefix names nothing under Quartus Prime Pro; the instance is cpu_inst_o)
mm_mc {*|cpu_inst_o|Ir[*]} {*|cpu_inst_o|microAddr[*]} 2 "fx68k Ir to microAddr"
mm_mc {*|cpu_inst_o|Ir[*]} {*|cpu_inst_o|nanoAddr[*]} 2 "fx68k Ir to nanoAddr"
mm_mc {*|nanoLatch[*]} {*|excUnit|alu|pswCcr[*]} 2 "fx68k nanoLatch to pswCcr"
mm_mc {*|excUnit|alu|oper[*]} {*|excUnit|alu|pswCcr[*]} 2 "fx68k ALU operand to pswCcr"

# DE25 only: the region FSM samples the controllers' parked/idle levels and its own toggles on CLK_50M (two flops)
set mm_rs [get_registers -nowarn {*|emu|pll|s_park[0] *|emu|pll|s_idle[0] *|emu|pll|s_want[0] *|emu|pll|ts?[0]}]
if {[get_collection_size $mm_rs] > 0} { set_false_path -to $mm_rs }
set mm_qs [get_registers -nowarn {*|emu|*quiesce_s[0]}]
if {[get_collection_size $mm_qs] > 0} { set_false_path -to $mm_qs }
