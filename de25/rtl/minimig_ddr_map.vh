// Every HPS DDR address of the DE25 build (de25/SPEC.md 4.4); included only under MISTER_DE25.
// PROVISIONAL until Main's maintainer confirms the layout; MM_DDR_WIN_WBASE is the only value to move.
`ifndef MINIMIG_DDR_MAP_VH
`define MINIMIG_DDR_MAP_VH

// the port-A window as the core addresses it (64-bit words): core bytes 0x2700_0000-0x27FF_FFFF
`define MM_DDR_WIN_LO     29'h04E0_0000
`define MM_DDR_WIN_WORDS  29'h0020_0000
// where the window lands in HPS DDR (words): core 0x2700_0000, CPU 0xA700_0000, aperture offset 0x0700_0000
`define MM_DDR_WIN_WBASE  29'h04E0_0000

// regions inside the window, byte offsets
`define MM_DDR_RTG_OFS    24'h00_0000
`define MM_DDR_RTG_SIZE   24'h80_0000
`define MM_DDR_DS_OFS     24'h80_0000
`define MM_DDR_DS_SIZE    24'h40_0000
`define MM_DDR_A2065_OFS  24'hF0_0000
`define MM_DDR_A2065_SIZE 24'h01_0000
`define MM_DDR_SHARE_OFS  24'hFF_4000
`define MM_DDR_SHARE_SIZE 24'h00_2000

// the core-side word addresses the RTL uses (window base + offset / 8)
`define MM_DDR_RTG_WORD   (`MM_DDR_WIN_LO + (`MM_DDR_RTG_OFS >> 3))
`define MM_DDR_DS_BASE10  ((`MM_DDR_WIN_LO + (`MM_DDR_DS_OFS >> 3)) >> 19)
`define MM_DDR_A2065_WORD (`MM_DDR_WIN_LO + (`MM_DDR_A2065_OFS >> 3))

// port B (DDRAM2): Z3 RAM 0 core 0x2800_0000-0x2FFF_FFFF, Z2 / Z3 RAM 1 0x3000_0000-0x3FFF_FFFF
`define MM_DDR_FAST_LO    29'h0500_0000
`define MM_DDR_FAST_HI    29'h0800_0000

`endif
