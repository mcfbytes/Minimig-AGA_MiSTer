// SPDX-License-Identifier: GPL-3.0-or-later
// The SDRAM tester's engine and region controller (de25/tester/) on the clock models, de25/rtl/pll.sv, Minimig.sv's
// reset and amiga_clk, the S1 controller and the SDRAM model (tb/de25/minimig_sdt.sh).
`timescale 1ps/1ps
module minimig_sdt_tb;
parameter integer P_PS = 6000;          // SDRAM clock phase (both PLLs)
parameter integer T_CO = 2000, T_IN = 2000;
parameter integer RUN_US = 3000;
parameter integer MODE = 0;             // the OSD's region option
parameter integer MIN_SW = 3;           // switches the run must see (0 with a held region)

defparam u.pll_core.P = P_PS;
defparam u.pll_vid.P = P_PS;

reg clk50 = 0;
initial forever #10000 clk50 = ~clk50;

wire clk_114, clk_sys, clk_sd, quiesce, locked, parked, drained, drain, ntsc, sw_hang;
wire [7:0] status;
pll u(.refclk(1'b0), .permit_cal(1'b1), .refclk_ntsc(1'b0), .rst_ntsc(1'b0), .clk_fab(clk50), .rst(1'b0),
	.ntsc(ntsc), .parked(parked), .ddr_idle(1'b1), .quiesce(quiesce), .outclk_0(clk_114), .outclk_1(clk_sys),
	.outclk_2(clk_sd), .locked(locked), .status(status));

mm_sdt_region #(.SW_CLKS(20000), .TMO_CLKS(50000)) region(.clk(clk50), .mode(MODE[1:0]), .restart(1'b0),
	.drained(drained), .pll_st(status), .locked(locked), .ntsc(ntsc), .drain(drain), .sw_hang(sw_hang));

// Minimig.sv's reset and reset_d; the async set is level-sensitive in hardware, so it starts set here
wire reset = ~locked;
reg reset_d = 1'b0, rs = 1'b0;
reg [7:0] reset_s = 8'hFF;
always @(posedge clk_sys, posedge reset) begin
	if(reset) reset_s <= '1;
	else begin
		reset_s <= reset_s << 1;
		rs <= reset_s[7];
		reset_d <= rs;
	end
end

wire clk7_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk aclk(.clk_28(clk_sys), .clk7_en(clk7_en), .clk7n_en(), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.reset_n(~reset));

wire [12:0] sa; wire [1:0] sba; wire sdqml, sdqmh, scs, swe, sras, scas, scke;
wire [15:0] sdq, sdq_m;
wire [15:0] passcount; wire [31:0] failcount; wire [3:0] failphase; wire [2:0] failflags; wire [7:0] switches;
wire [2:0] tphase;
mm_sdt_core #(.WUSE_LOG2(8), .MIX_LOG2(10), .READY_LOG2(6)) sdt(.clk(clk_114), .c_7m(c1), .ctl_rst_n(~reset_d),
	.rst(1'b0), .drain(drain), .drained(drained), .quiesce(quiesce), .parked(parked), .ntsc(status[4]),
	.passcount(passcount), .failcount(failcount), .failphase(failphase), .failflags(failflags), .switches(switches),
	.phase_out(tphase), .SDRAM_A(sa), .SDRAM_BA(sba), .SDRAM_DQ(sdq), .SDRAM_DQML(sdqml), .SDRAM_DQMH(sdqmh),
	.SDRAM_nCS(scs), .SDRAM_nCAS(scas), .SDRAM_nRAS(sras), .SDRAM_nWE(swe), .SDRAM_CKE(scke));
wire #(T_CO) d_cs = scs, d_ras = sras, d_cas = scas, d_we = swe;
wire [12:0] #(T_CO) d_a = sa;
wire [1:0] #(T_CO) d_ba = sba, d_dqm = {sdqmh, sdqml};
assign #(T_CO) sdq_m = sdt.ram1.dq_oe ? sdt.ram1.dq_out : 16'hzzzz;
minimig_sdram_model #(.NAME("S1")) m(.clk(clk_sd), .cs_n(d_cs), .ras_n(d_ras), .cas_n(d_cas), .we_n(d_we),
	.ba(d_ba), .a(d_a), .dqm(d_dqm), .dq(sdq_m));
assign #(T_IN) sdq = m.dq_en ? m.dq_drv : 16'hzzzz;

// what the engine checked: chip reads (each 4 words, +1 with chipRD2), CPU reads, windows, verify reads after a switch
integer chip_chk = 0, cpu_chk = 0, wins = 0, sw_chk = 0, cmd_parked = 0, pal_chk = 0, ntsc_chk = 0;
always @(posedge clk_114) begin
	if (sdt.st == 4'd2 && sdt.x_p) begin
		chip_chk = chip_chk + 1;
		if (sdt.sw_p) sw_chk = sw_chk + 1;
		if (status[4]) ntsc_chk = ntsc_chk + 1; else pal_chk = pal_chk + 1;
	end
	if (sdt.cs == 3'd4 && sdt.ramready && sdt.c_kind != 2'd2) cpu_chk = cpu_chk + 1;
	if (sdt.phase == 3'd5 && sdt.st == 4'd15 && sdt.ready && sdt.vcnt == sdt.VER_N) wins = wins + 1;
	if (parked && !m.cs_n && {sras, scas, swe} != 3'b111) cmd_parked = cmd_parked + 1;
end
reg [2:0] last_ph = 0;
always @(posedge clk_114) if (failcount != 0 && failcount < 4 && sdt.st == 4'd3) begin
	$display("  error at %0t: failphase %b flags %b phase %0d chipRD %h exp %h chip48 %h exp %h", $time, failphase,
		failflags, sdt.phase, sdt.chipRD, sdt.e_p[63:48], sdt.chip48, sdt.e_p[47:0]);
end

initial begin
	#(RUN_US * 1000000);
	$display("minimig_sdt: P %0d ps mode %0d: %0d windows, %0d chip reads checked (%0d PAL, %0d NTSC, %0d after a switch), %0d CPU reads, %0d switches",
		P_PS, MODE, wins, chip_chk, pal_chk, ntsc_chk, sw_chk, cpu_chk, switches);
	$display("minimig_sdt: failcount %0d failphase %b failflags %b sw_hang %b; model errors %0d, refreshes %0d, commands while parked %0d",
		failcount, failphase, failflags, sw_hang, m.errors, m.refreshes, cmd_parked);
	if (failcount == 0 && failflags == 0 && !sw_hang && m.errors == 0 && cmd_parked == 0 && wins >= 3 &&
	    chip_chk > 500 && cpu_chk > 100 && switches >= MIN_SW && (MIN_SW == 0 || sw_chk > 0))
		$display("PASS minimig_sdt");
	else $display("FAILED minimig_sdt");
	$finish;
end
endmodule
