// SPDX-License-Identifier: GPL-3.0-or-later
// de25/rtl/sdram_ctrl_a5.v (S1) in lockstep with the DE10 rtl/sdram_ctrl.v, each on its own SDRAM model: the same
// chipset and CPU traffic, every consumer output compared on the clk_sys edges the core samples it at.
`timescale 1ps/1ps
module minimig_sdram_tb;
parameter integer T114 = 8810;          // clk_114 period: 8810 PAL, 8730 NTSC
parameter integer P_PS = 6000;          // S1 SDRAM clock phase after clk_114
parameter integer T_CO = 2000, T_IN = 2000;   // pad delays out of and into the FPGA (S1)
parameter integer SLOTS = 320000;
parameter integer QUIESCE = 1;          // region-switch quiesces through the run
parameter integer QPERIOD = 20000;      // slots between them

reg clk_114 = 0, clk_sys = 0;
initial forever #(T114/2) clk_114 = ~clk_114;
initial forever #(T114*2) clk_sys = ~clk_sys;
reg clk_sd1 = 0;
always @(clk_114) clk_sd1 <= #(P_PS) clk_114;

reg reset_n = 0;
wire clk7_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk aclk(.clk_28(clk_sys), .clk7_en(clk7_en), .clk7n_en(), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk), .reset_n(1'b1));

// stimulus, on clk_sys
reg  [24:1] chipAddr = 0, cpuAddr = 0;
reg         chipL = 1, chipU = 1, chipRW = 1, chipDMA = 1, chip32 = 0, cpuCS = 0, cpuL = 0, cpuU = 0;
reg  [15:0] chipWR = 0, chipWR2 = 0, cpuWR = 0;
reg   [1:0] cpustate = 1;
reg   [3:0] cacr = 4'b0001;
reg         quiesce = 0;
reg         quiesce_hold = 0;    // traffic held around a switch, so both controllers see the same requests

wire [15:0] chipRD_a, chipRD2_a, cpuRD_a, chipRD_b, chipRD2_b, cpuRD_b;
wire [47:0] chip48_a, chip48_b;
wire        ramready_a, ramready_b, parked;

// DE10 controller and its SDRAM (half-rate clock from the controller; every pin delayed the same)
wire [12:0] a_a; wire [1:0] ba_a, dqm_a; wire cs_a, we_a, ras_a, cas_a, clk_a, cke_a;
wire [15:0] dq_a;
sdram_ctrl_de10 de10(.sysclk(clk_114), .c_7m(c1), .reset_n(reset_n), .cache_rst(reset_n), .cache_inhibit(1'b0),
	.cpu_cache_ctrl(cacr), .dcache_sw_en(1'b1), .sd_addr(a_a), .sd_ba(ba_a), .sd_cs(cs_a), .sd_we(we_a),
	.sd_ras(ras_a), .sd_cas(cas_a), .sd_dqm(dqm_a), .sd_data(dq_a), .sd_clk(clk_a), .sd_cke(cke_a),
	.chipAddr(chipAddr), .chipL(chipL), .chipU(chipU), .chipRW(chipRW), .chipDMA(chipDMA), .chipWR(chipWR),
	.chipRD(chipRD_a), .chip48(chip48_a), .chip32(chip32), .chipWR2(chipWR2), .chipRD2(chipRD2_a),
	.cpuAddr(cpuAddr), .cpuCS(cpuCS), .cpustate(cpustate), .cpuL(cpuL), .cpuU(cpuU), .cpuWR(cpuWR),
	.cpuRD(cpuRD_a), .ramready(ramready_a));
wire [15:0] dqm10;
wire #1000 d_clk_a = clk_a;
wire #1000 d_cs_a = cs_a, d_ras_a = ras_a, d_cas_a = cas_a, d_we_a = we_a;
wire [12:0] #1000 d_a_a = a_a;
wire [1:0] #1000 d_ba_a = ba_a, d_dqm_a = dqm_a;
assign #1000 dqm10 = de10.sd_data_r;
minimig_sdram_model #(.NAME("DE10"), .CHECK_SETUP(0), .T_RCD(17000), .T_RAS(34000)) m_a(.clk(d_clk_a), .cs_n(d_cs_a),
	.ras_n(d_ras_a), .cas_n(d_cas_a), .we_n(d_we_a), .ba(d_ba_a), .a(d_a_a), .dqm(d_dqm_a), .dq(dqm10));
assign dq_a = m_a.dq_en ? m_a.dq_drv : 16'hzzzz;

// S1 controller and its SDRAM (full-rate clock at P; pins T_CO out, DQ T_IN in)
wire [12:0] a_b; wire [1:0] ba_b, dqm_b; wire cs_b, we_b, ras_b, cas_b, clk_b, cke_b;
wire [15:0] dq_b, dq_mb;
sdram_ctrl s1(                     // the controller's own CAP, so the cap8 fault reaches it
	.sysclk(clk_114), .c_7m(c1), .reset_n(reset_n), .cache_rst(reset_n), .cache_inhibit(1'b0),
	.cpu_cache_ctrl(cacr), .dcache_sw_en(1'b1), .sd_addr(a_b), .sd_ba(ba_b), .sd_cs(cs_b), .sd_we(we_b),
	.sd_ras(ras_b), .sd_cas(cas_b), .sd_dqm(dqm_b), .sd_data(dq_b), .sd_clk(clk_b), .sd_cke(cke_b),
	.chipAddr(chipAddr), .chipL(chipL), .chipU(chipU), .chipRW(chipRW), .chipDMA(chipDMA), .chipWR(chipWR),
	.chipRD(chipRD_b), .chip48(chip48_b), .chip32(chip32), .chipWR2(chipWR2), .chipRD2(chipRD2_b),
	.cpuAddr(cpuAddr), .cpuCS(cpuCS), .cpustate(cpustate), .cpuL(cpuL), .cpuU(cpuU), .cpuWR(cpuWR),
	.cpuRD(cpuRD_b), .ramready(ramready_b), .quiesce(quiesce), .parked(parked));
wire #(T_CO) d_cs_b = cs_b, d_ras_b = ras_b, d_cas_b = cas_b, d_we_b = we_b;
wire [12:0] #(T_CO) d_a_b = a_b;
wire [1:0] #(T_CO) d_ba_b = ba_b, d_dqm_b = dqm_b;
assign #(T_CO) dq_mb = s1.dq_oe ? s1.dq_out : 16'hzzzz;
minimig_sdram_model #(.NAME("S1")) m_b(.clk(clk_sd1), .cs_n(d_cs_b), .ras_n(d_ras_b), .cas_n(d_cas_b),
	.we_n(d_we_b), .ba(d_ba_b), .a(d_a_b), .dqm(d_dqm_b), .dq(dq_mb));
assign #(T_IN) dq_b = m_b.dq_en ? m_b.dq_drv : 16'hzzzz;

// the chipset: one request per 7 MHz cycle, changed on clk7_en (AGA 8-plane chip48 fetches, 32-bit writes)
integer rnd, slots = 0, chip_rd = 0, chip_wr = 0, cpu_ops = 0;
reg [24:1] base;
function [24:1] near(input integer r); near = {base[24:12], r[10:0]}; endfunction
always @(posedge clk_sys) if (clk7_en && reset_n) begin
	slots = slots + 1;
	rnd = $random;
	if (slots % 4096 == 0) base = $random;
	chipDMA <= 1; chipRW <= 1; chip32 <= 0; chipL <= 1; chipU <= 1;
	if (quiesce_hold && parked && rnd[0]) begin   // requests while parked must wait (none is served)
		chipDMA <= 0; chipAddr <= near($random); chipL <= 0; chipU <= 0;
	end
	else if (!quiesce_hold && rnd[3:0] < 4'd11) begin
		chipAddr <= near($random);
		chipWR <= $random; chipWR2 <= $random;
		case (rnd[6:4])
			0, 1, 2: begin chipDMA <= 0; chip32 <= rnd[7]; chipL <= 0; chipU <= 0; chip_rd = chip_rd + 1; end
			3, 4:    begin chipDMA <= 0; chip32 <= 0; chipL <= 0; chipU <= 0; chip_rd = chip_rd + 1; end
			5, 6:    begin chipRW <= 0; chipL <= rnd[8]; chipU <= rnd[9] & ~rnd[8]; chip_wr = chip_wr + 1; end
			7:       begin chipRW <= 0; chip32 <= 1; chipL <= 0; chipU <= 0; chip_wr = chip_wr + 1; end
		endcase
	end
end

// the CPU: a request held until ramready (the DE10 controller's), then a gap; the same address window as the chipset
reg [1:0] cpu_gap = 0;
always @(posedge clk_sys) if (reset_n) begin
	if (cpuCS) begin
		if (ramready_a) begin cpuCS <= 0; cpu_gap <= $random; cpu_ops = cpu_ops + 1; end
	end else if (cpu_gap != 0) cpu_gap <= cpu_gap - 1;
	else if (!quiesce_hold) begin
		rnd = $random;
		cpuCS <= 1;
		cpuAddr <= near($random);
		cpustate <= (rnd[1:0] == 1) ? 2'd3 : rnd[1:0];
		{cpuU, cpuL} <= (rnd[1:0] == 1 && rnd[5]) ? {rnd[6], ~rnd[6]} : 2'b00;
		cpuWR <= $random;
	end
end

// region-switch quiesce: traffic held, the controller parks, then resumes (the switch itself is tb/de25/minimig_clksw.sh)
integer parks = 0, cmd_parked = 0, hold_slots = 0, since_hold = 1000;
always @(posedge clk_sys) if (QUIESCE && reset_n && clk7_en) begin
	if (slots > 1000 && slots % QPERIOD == 0) quiesce_hold <= 1;
	if (quiesce_hold) hold_slots = hold_slots + 1; else hold_slots = 0;
	since_hold = quiesce_hold ? 0 : since_hold + 1;
	if (quiesce_hold && !cpuCS && hold_slots == 8 && !parked) quiesce <= 1;
	if (quiesce_hold && hold_slots > 8 && !quiesce && !parked && hold_slots > 64) quiesce_hold <= 0;
end
always @(posedge clk_114) if (parked) begin
	if (!m_b.cs_n && {ras_b, cas_b, we_b} != 3'b111) cmd_parked = cmd_parked + 1;
end
reg parked_d = 0;
always @(posedge clk_sys) begin
	parked_d <= parked;
	if (parked & ~parked_d) begin parks = parks + 1; quiesce <= #(T114*16*40) 0; end
end

// compare at every clk_sys edge (the edges the chipset and the CPU sample at); first-fill state shifts are ignored
integer cmp = 0, bad = 0;
// after a switch, until the chipset's next reads refill chip48/chipRD2 (requests made while parked were served by the DE10 only)
always @(posedge clk_sys) if (reset_n && slots > 40 && !quiesce && !parked && since_hold > 64) begin
	cmp = cmp + 1;
	if ({chipRD_a, chipRD2_a, chip48_a} !== {chipRD_b, chipRD2_b, chip48_b} || ramready_a !== ramready_b ||
	    (ramready_a && cpuCS && cpustate != 3 && cpuRD_a !== cpuRD_b)) begin
		bad = bad + 1;
		if (bad <= 10) $display("FAIL lockstep at %0t: chipRD %h/%h chipRD2 %h/%h chip48 %h/%h ramready %b/%b cpuRD %h/%h",
			$time, chipRD_a, chipRD_b, chipRD2_a, chipRD2_b, chip48_a, chip48_b, ramready_a, ramready_b, cpuRD_a, cpuRD_b);
	end
end

initial begin
	repeat (300) @(posedge clk_114);
	reset_n = 1;
	wait (slots >= SLOTS);
	$display("minimig_sdram: CAP %0d P %0d ps T %0d ps: %0d slots, chip %0d reads %0d writes, cpu %0d ops, %0d compares",
		s1.CAP, P_PS, T114, slots, chip_rd, chip_wr, cpu_ops, cmp);
	$display("minimig_sdram: refreshes DE10 %0d S1 %0d (%0d per 64 ms at S1's rate), parks %0d, commands while parked %0d",
		m_a.refreshes, m_b.refreshes, m_b.refreshes * 64.0e9 / $time, parks, cmd_parked);
	if (bad == 0 && m_a.errors == 0 && m_b.errors == 0 && cmd_parked == 0 && (parks > 0 || !QUIESCE) && cmp > SLOTS * 3)
		$display("PASS minimig_sdram: lockstep with the DE10 controller, no SDRAM timing error");
	else $display("FAILED minimig_sdram: %0d lockstep, DE10 model %0d, S1 model %0d errors", bad, m_a.errors, m_b.errors);
	$finish;
end
endmodule
