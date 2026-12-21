// SPDX-License-Identifier: GPL-3.0-or-later
// G1 clock-skeleton probe (de25/SPEC.md 2.3, de25/probe/README.md): the real de25/rtl/pll.sv (both PLLs, three
// selectors, the region FSM), SDRAM_CLK from the third selector, the DDRAM2 EMIF in use, and a few registers per
// clock with a clk_114 <-> clk_sys pair. Never a core image: it only answers the fit questions of gate G1.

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

localparam CONF_STR = {"G1PROBE;", `SYS_LW_CAPS ";", "O[1],Region,PAL,NTSC;", "V,v000000"};

wire clk_114, clk_sys, clk_sdr, locked, quiesce;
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

reg parked = 1'b0, ddr_idle = 1'b0;
pll pll
(
	.refclk(PLL_UPCLK),
	.permit_cal(PLL_UPLOCKED),
	.refclk_ntsc(PLL_REFCLK),
	.rst_ntsc(PLL_REFRST),
	.clk_fab(CLK_50M),
	.rst(1'b0),
	.ntsc(status[1]),
	.parked(parked),
	.ddr_idle(ddr_idle),
	.quiesce(quiesce),
	.outclk_0(clk_114),
	.outclk_1(clk_sys),
	.outclk_2(clk_sdr),
	.locked(locked),
	.status(pll_status)
);

// the clk_sys -> clk_114 -> clk_sys pair Minimig has everywhere (CPU phases, ram_ready)
reg [3:0] div = 0;
reg c1 = 0, c1d = 0, ph = 0, ack = 0;
reg [15:0] cnt_sys = 0, cnt_114 = 0;
always @(posedge clk_sys) begin
	c1 <= ~c1;
	cnt_sys <= cnt_sys + {15'd0, ph};
	ack <= cnt_114[0];
end
always @(posedge clk_114) begin
	c1d <= c1;
	div <= (~c1d & c1) ? 4'd3 : div + 4'd1;
	ph <= (div[1:0] == 2'b10);
	cnt_114 <= cnt_114 + {15'd0, ack ^ cnt_sys[0]};
	parked <= quiesce;
	ddr_idle <= quiesce;
end

// SDRAM pins: S1's form, commands from clk_114 output registers, SDRAM_CLK from the third selector
reg [12:0] sa = 0;
reg  [3:0] cmd = 4'hF;
reg [15:0] dq_o = 0;
reg        dq_oe = 0;
reg [15:0] dq_i = 0;
always @(posedge clk_114) begin
	sa <= sa + 13'd1;
	cmd <= cnt_114[3:0];
	dq_o <= cnt_114;
	dq_oe <= cnt_114[4];
	dq_i <= SDRAM_DQ;
end
assign {SDRAM_nCS, SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} = cmd;
assign SDRAM_A = sa;
assign SDRAM_BA = sa[1:0];
assign {SDRAM_DQMH, SDRAM_DQML} = sa[3:2];
assign SDRAM_CKE = 1'b1;
assign SDRAM_DQ = dq_oe ? dq_o : 16'hZZZZ;
`ifdef MINIMIG_DE25_S0
reg sdclk = 0;
always @(posedge clk_114) sdclk <= ~sdclk;
assign SDRAM_CLK = sdclk;
`else
de25_sdram_clk sdramclk(.clk(clk_sdr), .SDRAM_CLK(SDRAM_CLK));
`endif

// DDRAM2 on the selected clk_114, as the split will have it: a read every 64 cycles, data folded into a LED
`ifdef MISTER_DE25_DDRAM2
reg  [5:0] dt = 0;
reg [28:0] da = 0;
reg        drd = 0;
reg [63:0] dacc = 0;
always @(posedge clk_114) begin
	dt <= dt + 6'd1;
	if (~DDRAM2_BUSY) drd <= 1'b0;
	if (&dt & ~drd) begin drd <= 1'b1; da <= da + 29'd1; end
	if (DDRAM2_DOUT_READY) dacc <= dacc ^ DDRAM2_DOUT ^ {48'd0, dq_i};
end
assign DDRAM2_CLK = clk_114;
assign DDRAM2_ADDR = da;
assign DDRAM2_BURSTCNT = 8'd1;
assign DDRAM2_RD = drd;
assign DDRAM2_WE = 1'b0;
assign DDRAM2_DIN = '0;
assign DDRAM2_BE = 8'hFF;
wire dfold = ^dacc;
`else
wire dfold = ^dq_i;
`endif

assign LED_USER = ^cnt_sys ^ dfold ^ ^pll_status ^ locked;

// a blank 7 MHz picture on CLK_VIDEO = clk_114, so the shell's video path is built as with the core
reg [9:0] hc = 0, vc = 0;
reg [3:0] pd = 0;
reg ce = 0;
always @(posedge clk_114) begin
	pd <= pd + 4'd1;
	ce <= &pd;
	if (ce) begin
		hc <= (hc == 10'd453) ? 10'd0 : hc + 10'd1;
		if (hc == 10'd453) vc <= (vc == 10'd312) ? 10'd0 : vc + 10'd1;
	end
end
assign CLK_VIDEO = clk_114;
assign CE_PIXEL = ce;
assign VGA_HS = (hc >= 10'd400) && (hc < 10'd432);
assign VGA_VS = (vc >= 10'd290) && (vc < 10'd293);
assign VGA_DE = (hc < 10'd360) && (vc < 10'd280);
assign {VGA_R, VGA_G, VGA_B} = {hc[7:0], vc[7:0], cnt_sys[7:0]};

endmodule
