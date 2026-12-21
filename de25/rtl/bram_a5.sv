// SPDX-License-Identifier: GPL-3.0-or-later
// rtl/bram.vhd's dpram as inferred M20K (de25/SPEC.md 7 #4): one clock, both ports registered, same-port new data.
// The DE25 build lists this file instead of bram.vhd; spram, dpram_dif and dpram_difclk have no user in the core.

module dpram #(
	parameter addr_width    = 8,
	parameter data_width    = 8,
	parameter mem_init_file = " "
)
(
	input                       clock,

	input      [addr_width-1:0] address_a,
	input      [data_width-1:0] data_a = '0,
	input                       enable_a = 1'b1,
	input                       wren_a = 1'b0,
	output     [data_width-1:0] q_a,
	input                       cs_a = 1'b1,

	input      [addr_width-1:0] address_b = '0,
	input      [data_width-1:0] data_b = '0,
	input                       enable_b = 1'b1,
	input                       wren_b = 1'b0,
	output     [data_width-1:0] q_b,
	input                       cs_b = 1'b1
);

(* ramstyle = "M20K, no_rw_check" *) reg [data_width-1:0] mem [0:(1<<addr_width)-1];
reg [data_width-1:0] qa, qb;

// power_up_uninitialized FALSE: zero, or the init file (a $readmemh .hex in the DE25 build)
generate
	if (mem_init_file == " ") begin : z
		initial begin : zi
			integer i;
			for (i = 0; i < (1<<addr_width); i = i + 1) mem[i] = '0;
		end
	end else begin : f
		initial $readmemh(mem_init_file, mem);
	end
endgenerate

always @(posedge clock) begin
	if (enable_a) begin
		if (wren_a & cs_a) begin
			mem[address_a] <= data_a;
			qa <= data_a;
		end
		else qa <= mem[address_a];
	end
end

always @(posedge clock) begin
	if (enable_b) begin
		if (wren_b & cs_b) begin
			mem[address_b] <= data_b;
			qb <= data_b;
		end
		else qb <= mem[address_b];
	end
end

assign q_a = cs_a ? qa : '1;
assign q_b = cs_b ? qb : '1;

endmodule
