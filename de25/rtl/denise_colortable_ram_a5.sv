// SPDX-License-Identifier: GPL-3.0-or-later
// rtl/denise_colortable_ram_mf.v as inferred M20K: simple dual port, one clock under one clock enable,
// byte enables on the write port, mixed-port old data, zero at power-up (de25/SPEC.md 7 #4).

module denise_colortable_ram_mf (
	input  [3:0] byteena_a,
	input        clock,
	input [31:0] data,
	input        enable,
	input  [7:0] rdaddress,
	input  [7:0] wraddress,
	input        wren,
	output [31:0] q
);

(* ramstyle = "M20K" *) reg [3:0][7:0] mem [0:255];
reg [31:0] qr;

initial begin : zi
	integer i;
	for (i = 0; i < 256; i = i + 1) mem[i] = '0;
end

always @(posedge clock) begin
	if (enable) begin
		if (wren) begin
			if (byteena_a[0]) mem[wraddress][0] <= data[7:0];
			if (byteena_a[1]) mem[wraddress][1] <= data[15:8];
			if (byteena_a[2]) mem[wraddress][2] <= data[23:16];
			if (byteena_a[3]) mem[wraddress][3] <= data[31:24];
		end
		qr <= mem[rdaddress];
	end
end

assign q = qr;

endmodule
