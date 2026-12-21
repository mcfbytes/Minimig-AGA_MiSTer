// The DE10 LWO build's STAGE extent in HPS DDR (de10/README.md "STAGE"): core address = HPS physical on the DE10.
// PROVISIONAL until Main's maintainer confirms it; MM_DE10_STAGE_W is the only value to move.
`ifndef MINIMIG_DE10_DDR_MAP_VH
`define MINIMIG_DE10_DDR_MAP_VH

// the extent's first 64-bit word (core 0x27C0_0000, as on the DE25) and its size, 3 MiB to 0x27EF_FFFF
`define MM_DE10_STAGE_W    29'h04F8_0000
`define MM_DE10_STAGE_BASE {`MM_DE10_STAGE_W, 3'b000}
`define MM_DE10_STAGE_SIZE 32'h0030_0000

`endif
