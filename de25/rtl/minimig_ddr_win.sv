// SPDX-License-Identifier: GPL-3.0-or-later
// The HPS DDR window offset of de25/SPEC.md 4.4: an address inside the core's 16 MiB window
// [MM_DDR_WIN_LO, +MM_DDR_WIN_WORDS) moves by MM_DDR_WIN_WBASE - MM_DDR_WIN_LO where it leaves the core; any other
// address passes unchanged. With the default map (WBASE = LO) both modules are wires.

`default_nettype none
`include "de25/rtl/minimig_ddr_map.vh"

// a byte address: the FB_BASE the core hands to the scaler
module minimig_ddr_win
(
	input  wire [31:0] core_byte,
	output wire [31:0] ddr_byte
);

localparam [28:0] LW = `MM_DDR_WIN_LO, HW = `MM_DDR_WIN_LO + `MM_DDR_WIN_WORDS, BW = `MM_DDR_WIN_WBASE;
localparam [31:0] LO = {LW, 3'b000};
localparam [31:0] HI = {HW, 3'b000};
localparam [31:0] WB = {BW, 3'b000};

assign ddr_byte = (core_byte >= LO && core_byte < HI) ? core_byte - LO + WB : core_byte;

endmodule

// a word address: DDRAM_ADDR
module minimig_ddr_win_w
(
	input  wire [28:0] core_word,
	output wire [28:0] ddr_word
);

localparam [28:0] LO = `MM_DDR_WIN_LO;
localparam [28:0] HI = `MM_DDR_WIN_LO + `MM_DDR_WIN_WORDS;
localparam [28:0] WB = `MM_DDR_WIN_WBASE;

assign ddr_word = (core_word >= LO && core_word < HI) ? core_word - LO + WB : core_word;

endmodule

`default_nettype wire
