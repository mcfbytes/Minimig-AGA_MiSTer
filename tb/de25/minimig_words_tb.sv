// SPDX-License-Identifier: GPL-3.0-or-later
// The WORDS block in lw_sys_window (tb/de25/minimig_words.sh): the directory entry, the role table, mirrored reads
// with no side effect, write roles' stores to clk_sys, the gate; PAD K9's code set beside it.
`timescale 1ns/1ps
module minimig_words_tb;
parameter integer N = 4;
reg clk = 0, clk_sys = 0;
always #5 clk = ~clk;                   // clk_100m
always #17.6 clk_sys = ~clk_sys;

reg  [20:0] raddr = 0, waddr = 0;
reg  [31:0] wdata = 0;
reg   [3:0] be = 4'hF;
reg         write = 0, hrst = 1, idv = 0;
wire [31:0] rdata;
wire [383:46] bus;
assign bus[375] = 1'b1;                 // hps_io's LW write arm is present: PAD listed
assign bus[376] = 1'b0;
assign bus[381:377] = 5'd0;
wire        we;
wire  [3:0] wi;
wire [31:0] wd;
reg  [32*N-1:0] role, rd;
initial begin
	role = {32'h0000_0007, 32'h0000_0006, 32'h0000_0005, 32'h0100_0004};
	rd   = {32'h0030_0000, 32'h27C0_0000, 32'h0000_0000, 32'hFFFF_FFFF};   // a write role's value is never shown
end

lw_sys_window #(.PAD_EN(1), .WORDS_N(N)) win
(
	.clk(clk), .lw_raddr(raddr), .lw_rdata(rdata), .lw_waddr(waddr), .lw_write(write), .lw_wdata(wdata), .lw_be(be),
	.lw_wburst(1'b0), .lw_hrst(hrst), .lw_freed(2'b00), .lw_idv(idv), .held(), .lines(), .clk_sys(clk_sys),
	.hps_lw(bus), .io_wide(1'b1),
	.lane_busy(1'b0), .lane_wait(1'b0), .lane_dout(16'd0), .lane_own(), .lane_hold(), .lane_sel(), .lane_strobe(),
	.lane_din(), .osd_sel(2'b00), .osd_view(1'b0), .osd_we(), .osd_addr(), .osd_byte(),
	.xsec_en(1'b0), .xsec_ack(1'b0), .xsec_wr(1'b0), .xsec_dat(16'd0), .xsec_adr(14'd0), .xsec_reset(),
	.xsec_hps_ack(), .xsec_req(), .xsec_lba(), .xsec_commit(), .xmnt_en(2'd0), .xmnt_ack(2'd0), .xmnt_hps_ack(),
	.xmnt_rd(), .xmnt_wr(), .xmnt_lba(),
	.words_role(role), .words_rd(rd), .words_we(we), .words_wi(wi), .words_wd(wd)
);

integer errors = 0, checks = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s at %0t", s, $time);
end endtask
task automatic rd32(input [20:0] a, output [31:0] v); begin
	@(negedge clk); raddr = a; @(posedge clk); #1 v = rdata;
end endtask
task automatic chk(input [20:0] a, input [31:0] e, input string what); reg [31:0] v; begin
	rd32(a, v); checks = checks + 1;
	if (v !== e) fail($sformatf("%s: [%h] = %h, expected %h", what, a, v, e));
end endtask
task automatic st32(input [20:0] a, input [31:0] d, input [3:0] b); begin
	@(negedge clk); waddr = a; wdata = d; be = b; write = 1; @(negedge clk); write = 0; be = 4'hF;
end endtask

// every clk_sys store pulse, logged
integer nwe = 0;
reg [3:0] log_i [0:63];
reg [31:0] log_d [0:63];
always @(posedge clk_sys) if (we === 1'b1) begin
	if (nwe < 64) begin log_i[nwe] = wi; log_d[nwe] = wd; end
	nwe = nwe + 1;
end

localparam [20:0] W = 21'h40000, DIR = W, E0 = W + 21'h40, WB = W + 21'h01000;
integer i, k, base;
real t0, lat, lat_max = 0.0;
reg [31:0] v;
initial begin
	repeat (8) @(posedge clk); hrst = 0; repeat (8) @(posedge clk);
	// the directory: PAD (entry 0) then WORDS (entry 1), count 2
	chk(DIR + 21'h0C, 32'd2, "COUNT");
	chk(E0 + 21'h80 + 21'h00, 32'd6, "WORDS KIND");
	chk(E0 + 21'h80 + 21'h04, 32'h0002_0000, "WORDS VERSION");
	chk(E0 + 21'h80 + 21'h08, 32'h0000_1000, "WORDS OFFSET");
	chk(E0 + 21'h80 + 21'h0C, 32'h0000_0100, "WORDS SIZE");
	chk(E0 + 21'h80 + 21'h10, 32'd0, "WORDS CAUSE");
	chk(E0 + 21'h80 + 21'h14, 32'd0, "WORDS LINE");
	chk(E0 + 21'h80 + 21'h24, 32'd0, "WORDS PAD K9 neighbour");
	chk(E0 + 21'h24 + 21'h20, 32'h0000_0002, "PAD K9 (code set 1 in bits 2:1)");
	// the role table
	chk(WB, N, "count");
	for (i = 0; i < N; i = i + 1) begin
		chk(WB + 4 + 8 * i, role[32 * i +: 32], $sformatf("descriptor %0d", i));
		chk(WB + 8 + 8 * i, 32'h80 + 4 * i, $sformatf("offset %0d", i));
	end
	chk(WB + 4 + 8 * N, 32'd0, "past the table");
	chk(WB + 21'h7C, 32'd0, "the table's last word");
	// mirrors: a read role shows the core's value after one sweep; the write role reads 0
	repeat (60) @(posedge clk);
	chk(WB + 21'h80, 32'd0, "the doorbell (a write role) reads 0");
	chk(WB + 21'h84, 32'h0000_0000, "DONE");
	chk(WB + 21'h88, 32'h27C0_0000, "StageBase");
	chk(WB + 21'h8C, 32'h0030_0000, "StageSize");
	chk(WB + 21'h90, 32'd0, "past the roles");
	chk(W + 21'h01100, 32'hDEADBEEF, "outside the block");
	// DONE changes on clk_sys: the mirror follows within a sweep, and reads cause no store
	for (k = 0; k < 20; k = k + 1) begin
		@(negedge clk_sys); rd[63:32] = {k[23:0], 8'h01};
		base = nwe; t0 = $realtime;
		rd32(WB + 21'h84, v);
		while (v !== {k[23:0], 8'h01} && $realtime - t0 < 5000.0) rd32(WB + 21'h84, v);
		lat = $realtime - t0; if (lat > lat_max) lat_max = lat;
		checks = checks + 1;
		if (v !== {k[23:0], 8'h01}) fail($sformatf("DONE mirror %h, expected %h", v, {k[23:0], 8'h01}));
		// the bound: one sweep, N handshakes of at most 6 clk_sys cycles
		if (lat > N * 6 * 35.2 + 20.0) fail($sformatf("DONE mirror after %0.0f ns", lat));
		for (i = 0; i < 20; i = i + 1) rd32(WB + 21'h84, v);
		if (nwe != base) fail("a read made a store");
	end
	// a store before ENABLE is dropped
	st32(WB + 21'h80, 32'h1111_1111, 4'hF);
	repeat (40) @(posedge clk);
	checks = checks + 1;
	if (nwe != 0) fail("a store before ENABLE reached the core");
	// ENABLE, then the doorbell: one pulse {0, word}
	st32(DIR + 21'h18, 32'h4C57_0001, 4'hF);
	st32(WB + 21'h80, 32'h0000_0005, 4'hF);
	repeat (40) @(posedge clk);
	checks = checks + 1;
	if (nwe != 1 || log_i[0] !== 4'd0 || log_d[0] !== 32'd5) fail($sformatf("doorbell: %0d pulses, first {%0d, %h}", nwe, log_i[0], log_d[0]));
	// ignored: a partial store, a store to a read role, to the table, past the roles
	st32(WB + 21'h80, 32'h0000_0006, 4'h3);
	st32(WB + 21'h84, 32'h0000_0007, 4'hF);
	st32(WB + 21'h04, 32'h0000_0008, 4'hF);
	st32(WB + 21'h90, 32'h0000_0009, 4'hF);
	repeat (40) @(posedge clk);
	checks = checks + 1;
	if (nwe != 1) fail($sformatf("an ignored store reached the core (%0d pulses)", nwe));
	// back-to-back stores: latest wins, never a lost last word
	for (k = 0; k < 8; k = k + 1) st32(WB + 21'h80, 32'h100 + k, 4'hF);
	repeat (60) @(posedge clk);
	checks = checks + 1;
	if (nwe < 2 || log_d[nwe - 1] !== 32'h107) fail($sformatf("burst: %0d pulses, last %h", nwe, log_d[nwe - 1]));
	for (i = 1; i < nwe && i < 64; i = i + 1) if (i > 1 && log_d[i] <= log_d[i - 1]) fail("burst stores out of order");
	$display("minimig_words: %0d checks, %0d store pulses, mirror latency max %0.0f ns", checks, nwe, lat_max);
	if (errors == 0) $display("PASS minimig_words"); else $display("FAILED minimig_words: %0d errors", errors);
	$finish;
end
initial begin #(64'd5_000_000); $display("FAILED minimig_words: timeout"); $finish; end
endmodule
