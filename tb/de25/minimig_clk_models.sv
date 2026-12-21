// SPDX-License-Identifier: GPL-3.0-or-later
// Stand-ins for de25/rtl/pll.sv's IP (tb/de25/minimig_clksw.sh): the IOPLLs as fixed aligned clocks, and mm_clkmux as
// intelclkctrl's generated glitch-free selector without ENABLE (three flops per input, the last on the falling edge).
`timescale 1ps/1ps

module mm_pll_model #(parameter integer T = 8810, parameter integer P = 6000, parameter integer START = 0,
                      parameter integer LOCK = 200000)
(
	input      rst,
	output reg o0 = 1'b0,
	output reg o1 = 1'b0,
	output reg o2 = 1'b0,
	output reg locked = 1'b0
);
reg run = 1'b0;
reg ph = 1'b0;
initial begin
	#(START);
	run = 1'b1;
	forever begin
		#(T / 2);
		if (rst) begin o0 = 1'b0; o1 = 1'b0; ph = 1'b0; end
		else begin
			o0 = ~o0;
			if (o0) begin ph = ~ph; if (!ph) o1 = ~o1; end
		end
	end
end
always @(o0) o2 <= #(P) o0;
initial begin
	#(START + LOCK);
	forever begin @(posedge o0 or posedge rst); locked = ~rst; end
end
endmodule

module de25_pll_core
(
	input  wire refclk, rst, permit_cal,
	output wire outclk_0, outclk_1, outclk_2,
	output wire locked
);
parameter integer T = 8810, P = 6000, START = 0;
mm_pll_model #(.T(T), .P(P), .START(START)) m(.rst(rst), .o0(outclk_0), .o1(outclk_1), .o2(outclk_2), .locked(locked));
endmodule

module de25_pll_vid
(
	input  wire refclk, rst,
	output wire outclk_0, outclk_1, outclk_2,
	output wire locked
);
parameter integer T = 8730, P = 6000, START = 1234;
mm_pll_model #(.T(T), .P(P), .START(START)) m(.rst(rst), .o0(outclk_0), .o1(outclk_1), .o2(outclk_2), .locked(locked));
endmodule

`ifndef MM_CLKMUX_GEN
module mm_clkmux
(
	input  wire inclk0x, inclk1x, clkselect,
	output wire outclk
);
reg [1:0] e0 = 2'b00, e1 = 2'b00, e2 = 2'b00;
wire q0 = ~clkselect & ~e2[1];
wire q1 =  clkselect & ~e2[0];
always @(posedge inclk0x) begin e0[0] <= q0; e1[0] <= e0[0]; end
always @(negedge inclk0x) e2[0] <= e1[0];
always @(posedge inclk1x) begin e0[1] <= q1; e1[1] <= e0[1]; end
always @(negedge inclk1x) e2[1] <= e1[1];
assign outclk = (inclk0x & e2[0]) | (inclk1x & e2[1]);
endmodule
`else
// the generated intelclkctrl RTL is compiled beside this (MM_CLKMUX_GEN): its clock-network buffer as a wire
module GLOBAL(input wire in, output wire out);
assign out = in;
endmodule
`endif
