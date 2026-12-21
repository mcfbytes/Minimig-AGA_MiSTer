// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  pll.sv -- the Minimig core's clocks on the DE25-Nano (de25/SPEC.md 2)
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

`default_nettype none

// Minimig.sv's `pll` under MISTER_DE25: two fixed IOPLLs (PAL de25_pll_core, NTSC de25_pll_vid; de25/SPEC.md 2.2) and
// three selectors on one select, switched inside the core reset (de25/ROUTEA-NOTES.md, "The switch and reset").

module pll
(
	input  wire       refclk,       // PLL_UPCLK: pll_up's 14.566929 MHz
	input  wire       permit_cal,   // PLL_UPLOCKED
	input  wire       refclk_ntsc,  // PLL_REFCLK: BF23 from user mode
	input  wire       rst_ntsc,     // PLL_REFRST
	input  wire       clk_fab,      // CLK_50M: the FSM's clock; its first edges are the release
	input  wire       rst,
	input  wire       ntsc,         // the region the chipset latched (any domain)
	input  wire       parked,       // sdram_ctrl: no bank open, nothing pending (clk_114 domain)
	input  wire       ddr_idle,     // ddram_ctrl and the split drained (clk_114 domain)
	output reg        quiesce,      // to both memory controllers, held across a switch
	output wire       outclk_0,     // clk_114
	output wire       outclk_1,     // clk_sys
	output wire       outclk_2,     // the SDRAM clock at its phase
	output wire       locked,       // the selected PLL's, synchronised to clk_fab; low across a switch (the DE10's unlock)
	output wire [7:0] status        // {state[2:0], sel, ena, lk_ntsc, lk_pal, lk_up}
);

// the IOPLL leaves reset 15 CLK_50M cycles after the release, pll_up on the third (as PSX's pll.sv)
reg [3:0] por = 4'hF;
always @(posedge clk_fab) if (por != 4'd0) por <= por - 4'd1;

wire p0, p1, p2, n0, n1, n2, lk_pal_a, lk_ntsc_a;
`ifdef MINIMIG_DE25_S0
// S0 (de25/SPEC.md 3.2): two outputs per PLL, SDRAM_CLK is a fabric register on the selected clk_114
de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .permit_cal(permit_cal),
	.outclk_0(p0), .outclk_1(p1), .locked(lk_pal_a));
de25_pll_vid  pll_vid (.refclk(refclk_ntsc), .rst(rst_ntsc), .outclk_0(n0), .outclk_1(n1), .locked(lk_ntsc_a));
assign {p2, n2} = 2'b00;
`else
de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .permit_cal(permit_cal),
	.outclk_0(p0), .outclk_1(p1), .outclk_2(p2), .locked(lk_pal_a));
de25_pll_vid  pll_vid (.refclk(refclk_ntsc), .rst(rst_ntsc), .outclk_0(n0), .outclk_1(n1), .outclk_2(n2),
	.locked(lk_ntsc_a));
`endif

reg sel = 1'b0, ena = 1'b0;
mm_clkmux mux_114(.inclk0x(p0), .inclk1x(n0), .clkselect(sel), .outclk(outclk_0));
mm_clkmux mux_sys(.inclk0x(p1), .inclk1x(n1), .clkselect(sel), .outclk(outclk_1));
`ifdef MINIMIG_DE25_S0
assign outclk_2 = 1'b0;
`else
mm_clkmux mux_sdr(.inclk0x(p2), .inclk1x(n2), .clkselect(sel), .outclk(outclk_2));
`endif

// a slow toggle in each output domain, seen on clk_fab: running once each toggles again
reg [3:0] t0 = 4'd0, t1 = 4'd0, t2 = 4'd0;
always @(posedge outclk_0) t0 <= t0 + 4'd1;
always @(posedge outclk_1) t1 <= t1 + 4'd1;
always @(posedge outclk_2) t2 <= t2 + 4'd1;

reg  [2:0] ts0 = 3'd0, ts1 = 3'd0, ts2 = 3'd0;
reg  [5:0] q0 = 6'd0, q1 = 6'd0, q2 = 6'd0;
reg  [1:0] s_pal = 2'd0, s_ntsc = 2'd0, s_up = 2'd0, s_park = 2'd0, s_idle = 2'd0;
reg  [2:0] s_want = 3'd0;
always @(posedge clk_fab) begin
	ts0 <= {ts0[1:0], t0[3]};
	ts1 <= {ts1[1:0], t1[2]};
	ts2 <= {ts2[1:0], t2[3]};
	q0 <= (ts0[2] ^ ts0[1]) ? 6'd0 : q0 + {5'd0, ~&q0};
	q1 <= (ts1[2] ^ ts1[1]) ? 6'd0 : q1 + {5'd0, ~&q1};
	q2 <= (ts2[2] ^ ts2[1]) ? 6'd0 : q2 + {5'd0, ~&q2};
	s_pal  <= {s_pal[0], lk_pal_a};
	s_ntsc <= {s_ntsc[0], lk_ntsc_a};
	s_up   <= {s_up[0], permit_cal};
	s_park <= {s_park[0], parked};
	s_idle <= {s_idle[0], ddr_idle};
	s_want <= {s_want[1:0], ntsc};
end
`ifdef MINIMIG_DE25_S0
wire running = ~|q0[5:4] & ~|q1[5:4];
`else
wire running = ~|q0[5:4] & ~|q1[5:4] & ~|q2[5:4];
`endif

reg  rhold = 1'b0;   // the core reset held across a switch, from before the select moves until the new clock ran
assign locked = (sel ? s_ntsc[1] : s_pal[1]) & ~rhold;

localparam ST_IDLE = 3'd0, ST_DRAIN = 3'd1, ST_RST = 3'd2, ST_SEL = 3'd3, ST_RUN = 3'd4, ST_HOLD = 3'd5,
           ST_POST = 3'd6;
reg  [2:0] st = ST_IDLE;
reg  [6:0] cnt = 7'd0;
reg        tgt = 1'b0;
reg  [1:0] rel = 2'b00;
// the region asked for: stable over two samples, as the DE10's pll_cfg block takes it
wire want = s_want[2];
wire want_ok = (s_want[2] == s_want[1]) && (want ? s_ntsc[1] : s_pal[1]);

initial quiesce = 1'b0;
always @(posedge clk_fab) begin
	rel <= {rel[0], 1'b1};
	cnt <= cnt + 7'd1;
	case (st)
		ST_IDLE: begin
			if (rel[1] & ~ena) ena <= 1'b1;
			if (ena && want_ok && (want != sel)) begin
				tgt <= want; quiesce <= 1'b1; rhold <= 1'b1; st <= ST_DRAIN;
			end
		end
		// core reset and quiesce, memories parked, then the select (selectors without enable: G1, de25/ROUTEA-NOTES.md)
		ST_DRAIN: if (s_park[1] & s_idle[1]) begin cnt <= 7'd0; st <= ST_RST; end
		ST_RST:   if (cnt == 7'd31) begin ena <= 1'b0; sel <= tgt; cnt <= 7'd0; st <= ST_SEL; end
		ST_SEL:   if (&cnt) begin ena <= 1'b1; st <= ST_RUN; end
		ST_RUN:   if (running) begin cnt <= 7'd0; st <= ST_HOLD; end
		ST_HOLD:  if (&cnt) begin rhold <= 1'b0; cnt <= 7'd0; st <= ST_POST; end
		// quiesce outlives the reset_d pulse that follows the release (Minimig.sv), as the DE10's relock does
		ST_POST:  if (&cnt) begin quiesce <= 1'b0; st <= ST_IDLE; end
		default:  st <= ST_IDLE;
	endcase
end

assign status = {st, sel, ena, s_ntsc[1], s_pal[1], s_up[1]};

endmodule

`default_nettype wire
