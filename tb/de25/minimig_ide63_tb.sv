// SPDX-License-Identifier: GPL-3.0-or-later
// {DiskRequest, Ide} = the 0x63 answer (tb/de25/minimig_fdd.sh, de25/BUILD3.md 4), and the 0x0064 record's tag selects
// no 0x61/0x62 sink in hps_ext (an Akiko subcode select would end a subcode transfer at the select's fall).
`timescale 1ns/1ps
module minimig_ide63_tb;
integer seed = 7;
reg clk = 0;
always #17.6 clk = ~clk;

reg  [15:0] din = 0;
reg         strobe = 0, uio = 0;
wire [35:0] ext;
assign ext[31:16] = din;
assign ext[33] = strobe;
assign ext[34] = uio;
assign ext[35] = 1'b0;
reg   [5:0] ide_req = 0;
reg         cdda_req = 0, a_req = 0, a_sec = 0, a_busy = 0, a_nvr = 0, c_req = 0, c_nvr = 0, c_card = 0;
reg   [1:0] a_rst = 0;
wire [15:0] lw_ide;
wire        akiko_cs, akiko_cs_sec, akiko_cs_nvr, akiko_cs_subcode, cdtv_cs, cdtv_cs_sec, cdtv_cs_stch, cdtv_cs_nvr;
wire        cdtv_cs_card;
hps_ext ext_i(.clk_sys(clk), .EXT_BUS(ext), .io_strobe(), .io_fpga(), .io_uio(), .io_din(),
	.fpga_dout(16'h0), .ide_din(16'h0), .ide_dout(), .ide_addr(), .ide_rd(), .ide_wr(),
	.ide_req(ide_req), .mouse_buttons(), .kbd_mouse_level(), .kbd_mouse_type(), .kbd_mouse_data(), .scr_hbl_l(12'd0),
	.scr_hbl_r(12'd0), .scr_hsize(12'd0), .scr_vbl_t(12'd0), .scr_vbl_b(12'd0), .scr_vsize(12'd0), .scr_flg(7'd0),
	.scr_res(2'd0), .shbl_l(), .shbl_r(), .svbl_t(), .svbl_b(), .sset(), .cdda_req(cdda_req), .cdda_wr(),
	.cdda_dout(), .cdda_flush(), .akiko_din(16'h0), .akiko_dout(), .akiko_wr(), .akiko_rd(), .akiko_cs(akiko_cs),
	.akiko_cs_sec(akiko_cs_sec), .akiko_cs_nvr(akiko_cs_nvr), .akiko_cs_subcode(akiko_cs_subcode), .akiko_req(a_req),
	.akiko_sec_req(a_sec), .akiko_rx_busy(a_busy), .akiko_nvr_dirty(a_nvr), .akiko_rst_cnt(a_rst), .cdtv_din(16'h0),
	.cdtv_dout(), .cdtv_wr(), .cdtv_rd(), .cdtv_cs(cdtv_cs), .cdtv_cs_sec(cdtv_cs_sec), .cdtv_cs_stch(cdtv_cs_stch),
	.cdtv_cs_nvr(cdtv_cs_nvr), .cdtv_cs_card(cdtv_cs_card), .cdtv_req(c_req), .cdtv_nvr_dirty(c_nvr),
	.cdtv_card_dirty(c_card), .lw_ev(1'b0), .lw_ev_d(11'd0), .lw_ev_ack(), .lw_ide(lw_ide));

integer errors = 0, checks = 0, sel_seen = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s at %0t", s, $time);
end endtask
always @(posedge clk) if (akiko_cs | akiko_cs_sec | akiko_cs_nvr | akiko_cs_subcode | cdtv_cs | cdtv_cs_sec |
                          cdtv_cs_stch | cdtv_cs_nvr | cdtv_cs_card) sel_seen = sel_seen + 1;
task automatic word(input [15:0] w); begin
	din = w; strobe = 1; @(negedge clk); strobe = 0; repeat (5) @(negedge clk);
end endtask

integer i, s0;
reg [15:0] r, m;
initial begin
	repeat (10) @(negedge clk);
	for (i = 0; i < 200; i = i + 1) begin
		{ide_req, cdda_req, a_req, a_sec, a_busy, a_nvr, c_req, c_nvr, c_card, a_rst} = $random(seed);
		repeat (2) @(negedge clk);
		m = lw_ide;
		uio = 1; repeat (2) @(negedge clk);
		word(16'h0063); r = ext[15:0];
		word(16'h0000);
		uio = 0; repeat (3) @(negedge clk);
		checks = checks + 1;
		if (m !== r || lw_ide !== m) fail($sformatf("mirror %h, 0x63 answer %h, after %h", m, r, lw_ide));
	end
	// 0x0064's tag never selects a sink; 0x61 with the same word does (the control)
	s0 = sel_seen;
	for (i = 0; i < 4; i = i + 1) begin
		uio = 1; repeat (2) @(negedge clk);
		word(16'h0064); word(i == 0 ? 16'hF410 : i == 1 ? 16'hF100 : i == 2 ? 16'hF800 : 16'hF8C0); word(16'h1234);
		uio = 0; repeat (3) @(negedge clk);
	end
	checks = checks + 1;
	if (sel_seen != s0) fail($sformatf("a 0x0064 tag selected a sink (%0d cycles)", sel_seen - s0));
	uio = 1; repeat (2) @(negedge clk);
	word(16'h0061); word(16'hF410); word(16'h0000);
	uio = 0; repeat (3) @(negedge clk);
	checks = checks + 1;
	if (sel_seen == s0) fail("control: 0x61 with the same word selected nothing");
	$display("minimig_ide63: %0d checks", checks);
	if (errors == 0) $display("PASS minimig_ide63"); else $display("FAILED minimig_ide63: %0d errors", errors);
	$finish;
end
initial begin #(64'd50_000_000); $display("FAILED minimig_ide63: timeout"); $finish; end
endmodule
