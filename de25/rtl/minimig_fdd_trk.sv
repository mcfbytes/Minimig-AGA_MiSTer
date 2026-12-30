// SPDX-License-Identifier: GPL-3.0-or-later
// The floppy's track opcode 0x0064 on the UIO select and its DiskStanding store, as paula_floppy strobes (BUILD3.md).

`default_nettype none

module minimig_fdd_trk
(
	input  wire        clk,
	input  wire        clk7_en,
	input  wire        uio,            // the link's UIO select (ring 1's select 0)
	input  wire        strobe,
	input  wire [15:0] din,
	input  wire [15:0] status,         // DiskRequest's low half, live
	output reg         io_wait = 1'b0,
	output reg         t_stb = 1'b0,   // one clk7_en sample: a track data word in t_d
	output reg  [15:0] t_d = 16'd0,
	output reg   [9:0] t_tag = 10'd0,  // the record's {drive, track}, from its tag
	input  wire        s_we,           // a DiskStanding store
	input  wire [15:0] s_wd,
	output reg         s_stb = 1'b0,   // one clk7_en sample: the stored word in s_d
	output reg  [15:0] s_d = 16'd0
);

reg [1:0] n   = 2'd0;                  // the record's link words so far, saturating at 2
reg       trk = 1'b0;                  // word 0 was the opcode
reg       ok  = 1'b0;                  // and word 1, the tag, matched the status under 0x01FF

always @(posedge clk) begin
	if (!uio) begin
		n       <= 2'd0;
		trk     <= 1'b0;
		ok      <= 1'b0;
		io_wait <= 1'b0;
		t_stb   <= 1'b0;
	end
	else begin
		if (strobe) begin
			if (n != 2'd2) n <= n + 2'd1;
			if (n == 2'd0) trk <= din == 16'h0064;
			if (n == 2'd1) t_tag <= {din[15:14], din[7:0]};
			if (n == 2'd1) ok <= trk && ((din ^ status) & 16'h01FF) == 16'd0;
			if (n == 2'd2 && ok) begin
				t_d     <= din;
				io_wait <= 1'b1;
			end
		end
		// paula_floppy's own select-1 pacing: the word is taken at the first clk7_en, released at the second
		if (clk7_en && io_wait) begin
			if (!t_stb) t_stb <= 1'b1;
			else begin
				t_stb   <= 1'b0;
				io_wait <= 1'b0;
			end
		end
	end
end

always @(posedge clk) begin
	if (s_we) begin
		s_d   <= s_wd;
		s_stb <= 1'b1;
	end
	else if (clk7_en) s_stb <= 1'b0;
end

endmodule

`default_nettype wire
