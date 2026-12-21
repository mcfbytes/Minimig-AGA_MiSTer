// SPDX-License-Identifier: GPL-3.0-or-later
// userio's IO port: the link's, or the STAGE copier's while it owns userio; the link then sees no userio wait.

`default_nettype none

module minimig_uio_feed
(
	input  wire        own,
	input  wire        f_ena, f_strobe,
	input  wire  [7:0] f_din,
	output wire        f_wait,
	input  wire        l_ena, l_strobe,
	input  wire [15:0] l_din,
	output wire        l_wait,         // userio's share of the link's IO_WAIT
	output wire        u_ena, u_strobe,
	output wire [15:0] u_din,
	input  wire        u_wait          // userio's IO_WAIT
);

assign u_ena    = own ? f_ena : l_ena;
assign u_strobe = own ? f_strobe : l_strobe;
assign u_din    = own ? {8'd0, f_din} : l_din;
assign l_wait   = u_wait & ~own;
assign f_wait   = u_wait & own;

endmodule

`default_nettype wire
