// SPDX-License-Identifier: GPL-3.0-or-later
// de25/rtl/bram_a5.sv (dpram) and denise_colortable_ram_a5.sv against Intel's altsyncram with bram.vhd's and
// denise_colortable_ram_mf.v's parameters: random traffic, every read compared where the reference is defined.
`timescale 1ns/1ps
module minimig_ram_tb;
reg clk = 0;
always #5 clk = ~clk;

localparam AW = 6, DW = 16;
reg  [AW-1:0] aa, ab;
reg  [DW-1:0] da, db;
reg           wa, wb, ea, eb;
wire [DW-1:0] qa_d, qb_d, qa_r, qb_r;

dpram #(AW, DW) dut (.clock(clk), .address_a(aa), .data_a(da), .enable_a(ea), .wren_a(wa), .q_a(qa_d),
	.address_b(ab), .data_b(db), .enable_b(eb), .wren_b(wb), .q_b(qb_d));

altsyncram #(.address_reg_b("CLOCK1"), .clock_enable_input_a("NORMAL"), .clock_enable_input_b("NORMAL"),
	.clock_enable_output_a("BYPASS"), .clock_enable_output_b("BYPASS"), .indata_reg_b("CLOCK1"),
	.intended_device_family("Cyclone V"), .lpm_type("altsyncram"), .numwords_a(1<<AW), .numwords_b(1<<AW),
	.operation_mode("BIDIR_DUAL_PORT"), .outdata_aclr_a("NONE"), .outdata_aclr_b("NONE"),
	.outdata_reg_a("UNREGISTERED"), .outdata_reg_b("UNREGISTERED"), .power_up_uninitialized("FALSE"),
	.read_during_write_mode_port_a("NEW_DATA_NO_NBE_READ"), .read_during_write_mode_port_b("NEW_DATA_NO_NBE_READ"),
	.widthad_a(AW), .widthad_b(AW), .width_a(DW), .width_b(DW), .width_byteena_a(1), .width_byteena_b(1),
	.wrcontrol_wraddress_reg_b("CLOCK1"))
ref_dp (.address_a(aa), .address_b(ab), .clock0(clk), .clock1(clk), .clocken0(ea), .clocken1(eb),
	.data_a(da), .data_b(db), .wren_a(wa), .wren_b(wb), .q_a(qa_r), .q_b(qb_r));

reg  [7:0]  cra, cwa;
reg  [31:0] cd;
reg  [3:0]  cbe;
reg         cwe, cen;
wire [31:0] cq_d, cq_r;

denise_colortable_ram_mf cdut (.byteena_a(cbe), .clock(clk), .data(cd), .enable(cen), .rdaddress(cra),
	.wraddress(cwa), .wren(cwe), .q(cq_d));

altsyncram #(.address_aclr_b("NONE"), .address_reg_b("CLOCK0"), .byte_size(8), .clock_enable_input_a("NORMAL"),
	.clock_enable_input_b("NORMAL"), .clock_enable_output_b("BYPASS"), .intended_device_family("Cyclone III"),
	.lpm_type("altsyncram"), .numwords_a(256), .numwords_b(256), .operation_mode("DUAL_PORT"),
	.outdata_aclr_b("NONE"), .outdata_reg_b("UNREGISTERED"), .power_up_uninitialized("FALSE"),
	.read_during_write_mode_mixed_ports("OLD_DATA"), .widthad_a(8), .widthad_b(8), .width_a(32), .width_b(32),
	.width_byteena_a(4))
ref_ct (.address_a(cwa), .byteena_a(cbe), .clock0(clk), .data_a(cd), .wren_a(cwe), .address_b(cra),
	.clocken0(cen), .q_b(cq_r));

integer i, err = 0, cmp = 0, ccmp = 0;
reg mixed_a, mixed_b;    // the other port wrote the address this port read: altsyncram leaves it undefined
reg live = 0;
always @(posedge clk) begin
	mixed_a <= ea & eb & wb & ~wa & (aa == ab);
	mixed_b <= ea & eb & wa & ~wb & (aa == ab);
	if (wa & wb & ea & eb & (aa == ab)) begin mixed_a <= 1; mixed_b <= 1; end
end
always @(negedge clk) if (live) begin
	if (!mixed_a && qa_r !== {DW{1'bx}}) begin cmp = cmp + 1; if (qa_d !== qa_r) begin err = err + 1;
		if (err < 10) $display("FAIL dpram q_a %h ref %h at %0t", qa_d, qa_r, $time); end end
	if (!mixed_b && qb_r !== {DW{1'bx}}) begin cmp = cmp + 1; if (qb_d !== qb_r) begin err = err + 1;
		if (err < 10) $display("FAIL dpram q_b %h ref %h at %0t", qb_d, qb_r, $time); end end
	ccmp = ccmp + 1;
	if (cq_d !== cq_r) begin err = err + 1;
		if (err < 10) $display("FAIL colortable q %h ref %h at %0t", cq_d, cq_r, $time); end
end

initial begin
	{aa, ab, da, db, wa, wb} = 0; ea = 1; eb = 1;
	{cra, cwa, cd, cbe, cwe} = 0; cen = 1;
	repeat (2) @(posedge clk);
	live = 1;
	for (i = 0; i < 200000; i = i + 1) begin
		@(posedge clk); #1;
		aa = $random; ab = (i % 3 == 0) ? aa : $random; da = $random; db = $random;
		wa = ($random % 3) == 0; wb = ($random % 4) == 0; ea = ($random % 8) != 0; eb = ($random % 8) != 0;
		cwa = $random % 32; cra = (i % 4 == 0) ? cwa : $random % 32; cd = $random; cbe = $random;
		cwe = ($random % 3) == 0; cen = ($random % 6) != 0;
	end
	@(posedge clk); #1;
	if (err == 0 && cmp > 100000 && ccmp > 100000)
		$display("PASS minimig_ram: dpram %0d reads, colortable %0d reads equal Intel's altsyncram", cmp, ccmp);
	else $display("FAILED minimig_ram: %0d mismatches (%0d / %0d compared)", err, cmp, ccmp);
	$finish;
end
endmodule
