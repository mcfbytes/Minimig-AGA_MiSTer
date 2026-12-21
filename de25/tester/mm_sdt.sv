// SPDX-License-Identifier: GPL-3.0-or-later
// The DE25 SDRAM phase tester (de25/TESTER.md): the core's clocks (de25/rtl/pll.sv, both regions, the selectors and
// the region FSM), its SDRAM controller and DDRAM2 EMIF, a test engine in place of the Amiga. Never a core image.

module emu
(
	`include "sys/emu_ports.vh"
);

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;
assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;
assign AUDIO_S = 0;
assign AUDIO_L = 0;
assign AUDIO_R = 0;
assign AUDIO_MIX = 0;
assign LED_DISK = 0;
assign LED_POWER = 0;
assign BUTTONS = 0;
assign VIDEO_ARX = 12'd4;
assign VIDEO_ARY = 12'd3;
`ifdef MISTER_FB
assign {FB_EN, FB_FORMAT, FB_WIDTH, FB_HEIGHT, FB_BASE, FB_STRIDE, FB_FORCE_BLANK} = '0;
`ifdef MISTER_FB_PALETTE
assign {FB_PAL_CLK, FB_PAL_ADDR, FB_PAL_DOUT, FB_PAL_WR} = '0;
`endif
`endif

`include "build_id.v"
localparam CONF_STR = {
	"MMSDRAM;", `SYS_LW_CAPS ";",
	"O[2:1],Region,Switch every 4s,PAL only,NTSC only;",
	"R[0],Restart test;",
	"V,v", `BUILD_DATE
};

wire clk_114, clk_sys, clk_sdram, locked, mm_quiesce, mm_parked, mm_ddr_idle;
wire [7:0] pll_status;
wire [127:0] status;
wire  [1:0] buttons;
wire forced_scandoubler;

hps_io #(.CONF_STR(CONF_STR)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),
	.forced_scandoubler(forced_scandoubler),
	.buttons(buttons),
	.status(status),
	.status_menumask(16'd0)
);

/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// the region: switched every 4 s or held (OSD), the engine drained first (de25/TESTER.md)

wire       drained, sw_hang, rq_ntsc, drain;
reg  [1:0] rst50_s = 2'b00;
always @(posedge CLK_50M) rst50_s <= {rst50_s[0], status[0] | buttons[1]};
mm_sdt_region region
(
	.clk      (CLK_50M),
	.mode     (status[2:1]),
	.restart  (rst50_s[1]),
	.drained  (drained),
	.pll_st   (pll_status),
	.locked   (locked),
	.ntsc     (rq_ntsc),
	.drain    (drain),
	.sw_hang  (sw_hang)
);

pll pll
(
	.refclk(PLL_UPCLK),
	.permit_cal(PLL_UPLOCKED),
	.refclk_ntsc(PLL_REFCLK),
	.rst_ntsc(PLL_REFRST),
	.clk_fab(CLK_50M),
	.rst(1'b0),
	.ntsc(rq_ntsc),
	.parked(mm_parked),
	.ddr_idle(mm_ddr_idle),
	.quiesce(mm_quiesce),
	.outclk_0(clk_114),
	.outclk_1(clk_sys),
	.outclk_2(clk_sdram),
	.locked(locked),
	.status(pll_status)
);

// ram1's reset as Minimig.sv makes it: the PLL's locked (low across a switch), the OSD reset and the shell's RESET
wire reset = ~locked | buttons[1] | RESET;
reg  reset_d;
always @(posedge clk_sys, posedge reset) begin
	reg [7:0] reset_s;
	reg rs_;
	if (reset) reset_s <= '1;
	else begin
		reset_s <= reset_s << 1;
		rs_ <= reset_s[7];
		reset_d <= rs_;
	end
end

wire clk7_en, clk7n_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk amiga_clk
(
	.clk_28  (clk_sys),
	.clk7_en (clk7_en),
	.clk7n_en(clk7n_en),
	.c1      (c1),
	.c3      (c3),
	.cck     (cck),
	.eclk    (eclk),
	.reset_n (~reset)
);

reg  [1:0] rst_s = 2'b00;
always @(posedge clk_114) rst_s <= {rst_s[0], status[0] | buttons[1] | RESET};

wire [15:0] passcount;
wire [31:0] failcount;
wire  [3:0] failphase;
wire  [2:0] failflags;
wire  [7:0] switches;
wire  [2:0] tphase;
mm_sdt_core sdt
(
	.clk       (clk_114),
	.c_7m      (c1),
	.ctl_rst_n (~reset_d),
	.rst       (rst_s[1]),
	.drain     (drain),
	.drained   (drained),
	.quiesce   (mm_quiesce),
	.parked    (mm_parked),
	.ntsc      (pll_status[4]),
	.passcount (passcount),
	.failcount (failcount),
	.failphase (failphase),
	.failflags (failflags),
	.switches  (switches),
	.phase_out (tphase),
	.SDRAM_A   (SDRAM_A),
	.SDRAM_BA  (SDRAM_BA),
	.SDRAM_DQ  (SDRAM_DQ),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_nCS (SDRAM_nCS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nWE (SDRAM_nWE),
	.SDRAM_CKE (SDRAM_CKE)
);
de25_sdram_clk sdram_clk(.clk(clk_sdram), .SDRAM_CLK(SDRAM_CLK));

/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// DDRAM2 on clk_114 as the core has it: one read at a time after calibration, none while quiesced; a lost reply flags

reg  [1:0] dq_s = 2'b00;
reg        cal_seen = 1'b0, drd = 1'b0, dwait = 1'b0, ddr_to = 1'b0, ddr_idle_r = 1'b1;
reg  [5:0] dt = 6'd0;
reg [28:0] da = 29'd0;
reg [19:0] dtmo = 20'd0;
reg [63:0] dacc = 64'd0;
always @(posedge clk_114) begin
	dq_s <= {dq_s[0], mm_quiesce};
	dt <= dt + 6'd1;
	if (~DDRAM2_BUSY) cal_seen <= 1'b1;
	if (drd & ~DDRAM2_BUSY) begin drd <= 1'b0; dwait <= 1'b1; dtmo <= 20'd0; end
	if (dwait) dtmo <= dtmo + 20'd1;
	if (DDRAM2_DOUT_READY) begin dwait <= 1'b0; dacc <= dacc ^ DDRAM2_DOUT; end
	else if (dwait && &dtmo) begin dwait <= 1'b0; ddr_to <= 1'b1; end
	if (&dt && cal_seen && ~drd && ~dwait && ~dq_s[1]) begin drd <= 1'b1; da <= da + 29'd8; end
	ddr_idle_r <= ~drd & ~dwait;
	if (rst_s[1]) ddr_to <= 1'b0;
end
assign mm_ddr_idle = ddr_idle_r;
assign DDRAM2_CLK = clk_114;
assign DDRAM2_ADDR = da;
assign DDRAM2_BURSTCNT = 8'd1;
assign DDRAM2_RD = drd;
assign DDRAM2_WE = 1'b0;
assign DDRAM2_DIN = '0;
assign DDRAM2_BE = 8'hFF;

/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// the screen (MemTest's): clk_114 measured per 100 us of CLK_50M, elapsed minutes, the counters

function [19:0] bcd_inc(input [19:0] v);
	integer i;
	reg c;
	begin
		bcd_inc = v;
		c = 1'b1;
		for (i = 0; i < 5; i = i + 1) if (c) begin
			if (v[i*4 +: 4] == 4'd9) bcd_inc[i*4 +: 4] = 4'd0;
			else begin bcd_inc[i*4 +: 4] = v[i*4 +: 4] + 4'd1; c = 1'b0; end
		end
	end
endfunction

reg [12:0] gate_cnt = 13'd0;
reg        gate_tg = 1'b0;
reg [31:0] min = 32'd0, sec = 32'd0;
reg [15:0] mins = 16'd0, secs = 16'd0;
wire [19:0] mins_n = bcd_inc({4'd0, mins});
always @(posedge CLK_50M) begin
	gate_cnt <= (gate_cnt == 13'd4999) ? 13'd0 : gate_cnt + 13'd1;
	if (gate_cnt == 13'd4999) gate_tg <= ~gate_tg;
	min <= min + 32'd1;
	if (min == 32'd2999999999) begin
		min <= 32'd0;
		mins <= mins_n[15:0];
	end
	sec <= sec + 32'd1;
	if (sec == 32'd4999999) begin sec <= 32'd0; secs <= secs + 16'd1; end
	if (rst50_s[1]) begin min <= 32'd0; mins <= 16'd0; sec <= 32'd0; secs <= 16'd0; end
end

reg  [2:0] gate_s = 3'd0;
reg [19:0] f_cnt = 20'd0, f_meas = 20'd0;
always @(posedge clk_114) begin
	gate_s <= {gate_s[1:0], gate_tg};
	f_cnt  <= bcd_inc(f_cnt);
	if (gate_s[2] ^ gate_s[1]) begin f_meas <= f_cnt; f_cnt <= 20'd1; end
end

// the counters into the screen's clock: a frame may show a half-updated value (de25/TESTER.md)
reg [31:0] disp_r1 = 32'd0, disp_r2 = 32'd0;
reg  [1:0] disp_r3 = 2'd0;
reg [15:0] disp_freq = 16'd0, disp_el = 16'd0;
reg  [7:0] disp_mark = 8'd0;
always @(posedge clk_sys) begin
	disp_r1   <= {failphase, {ddr_to, failflags[2] | sw_hang, failflags[1:0]}, switches, passcount};
	disp_r2   <= failcount;
	disp_r3   <= {drain, pll_status[4]};
	disp_freq <= {4'hF, |f_meas[19:16] ? f_meas[19:8] : f_meas[15:4]};
	disp_el   <= mins;
	disp_mark <= 8'h80 >> secs[2:0];
end

wire [1:0] b, r, g;
vgaout showrez
(
	.clk(clk_sys),
	.scandoubler(forced_scandoubler),
	.rez1(disp_r1),
	.rez2(disp_r2),
	.rez3(disp_r3),
	.bg(6'b000001),
	.freq(disp_freq),
	.elapsed(disp_el),
	.mark(disp_mark),
	.ce(CE_PIXEL),
	.hs(VGA_HS),
	.vs(VGA_VS),
	.de(VGA_DE),
	.b(b),
	.r(r),
	.g(g)
);
assign CLK_VIDEO = clk_sys;
assign VGA_B = {4{b}};
assign VGA_R = {4{r}};
assign VGA_G = {4{g}};

assign LED_USER = |failphase | |failflags | sw_hang | ddr_to;

endmodule
