// SPDX-License-Identifier: GPL-3.0-or-later
// The Amiga KBM adapter (tb/de25/minimig_kbm.sh): the same keys and mouse reports over the link (0x05, 0x04) and as
// PAD stores (lw_pad, minimig_lw_kbm); hps_ext's event trace and userio's mouse sums must be the link's.
`timescale 1ns/1ps
module minimig_kbm_tb;
parameter integer GAP = 32;
reg clk = 0, clk100 = 0;
always #17.6 clk = ~clk;
always #5 clk100 = ~clk100;
wire clk7_en, clk7n_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk aclk(.clk_28(clk), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.reset_n(1'b1));

// ---- the PAD block and the adapter
reg  [17:2] waddr = 0;
reg  [31:0] wdata = 0;
reg         write = 0;
wire [48:0] pad_q;
lw_pad pad(.clk(clk100), .raddr(18'd0), .rdata(), .waddr(waddr), .wsel(1'b1), .write(write), .wdata(wdata),
	.be(4'hF), .clk_sys(clk), .q(pad_q));
reg         rst = 1;
wire        ev, ev_ack;
wire [10:0] ev_d;
wire  [7:0] drops;
minimig_lw_kbm #(.GAP(GAP)) kbm(.clk(clk), .reset(rst), .pad(pad_q), .ev(ev), .ev_d(ev_d), .ev_ack(ev_ack),
	.drops(drops));

// ---- hps_ext on the link, with the adapter's events
reg  [15:0] din = 0;
reg         strobe = 0, uio = 0;
wire [35:0] ext;
assign ext[31:16] = din;
assign ext[33] = strobe;
assign ext[34] = uio;
assign ext[35] = 1'b0;
wire        io_strobe, io_fpga, io_uio;
wire [15:0] io_din;
wire  [2:0] mouse_buttons;
wire        kms_level;
wire  [1:0] kms_type;
wire  [7:0] kms_data;
hps_ext ext_i(.clk_sys(clk), .EXT_BUS(ext), .io_strobe(io_strobe), .io_fpga(io_fpga), .io_uio(io_uio), .io_din(io_din),
	.fpga_dout(16'h0), .ide_din(16'h0), .ide_dout(), .ide_addr(), .ide_rd(), .ide_wr(),
	.ide_req(6'd0), .mouse_buttons(mouse_buttons), .kbd_mouse_level(kms_level), .kbd_mouse_type(kms_type),
	.kbd_mouse_data(kms_data), .scr_hbl_l(12'd0),
	.scr_hbl_r(12'd0), .scr_hsize(12'd0), .scr_vbl_t(12'd0), .scr_vbl_b(12'd0), .scr_vsize(12'd0), .scr_flg(7'd0),
	.scr_res(2'd0), .shbl_l(), .shbl_r(), .svbl_t(), .svbl_b(), .sset(), .cdda_req(1'b0), .cdda_wr(),
	.cdda_dout(), .cdda_flush(), .akiko_din(16'h0), .akiko_dout(), .akiko_wr(),
	.akiko_rd(), .akiko_cs(), .akiko_cs_sec(), .akiko_cs_nvr(),
	.akiko_cs_subcode(), .akiko_req(1'b0), .akiko_sec_req(1'b0), .akiko_rx_busy(1'b0),
	.akiko_nvr_dirty(1'b0), .akiko_rst_cnt(2'd0), .cdtv_din(16'h0), .cdtv_dout(), .cdtv_wr(),
	.cdtv_rd(), .cdtv_cs(), .cdtv_cs_sec(), .cdtv_cs_stch(),
	.cdtv_cs_nvr(), .cdtv_cs_card(), .cdtv_req(1'b0), .cdtv_nvr_dirty(1'b0),
	.cdtv_card_dirty(1'b0), .lw_ev(ev), .lw_ev_d(ev_d), .lw_ev_ack(ev_ack));

// userio: the mouse counters and the wheel (no pot counting: the pending sums keep every delta)
wire [15:0] udata;
reg   [8:1] reg_addr = 8'd0;
userio uio_i(.clk(clk), .reset(rst), .clk7_en(clk7_en), .reg_address_in(reg_addr), .data_in(16'd0), .data_out(udata),
	.pot_cnt_en(1'b0), ._fire0(), ._fire1(), ._fire0_dat(1'b1), ._fire1_dat(1'b1), ._joy1(16'hFFFF), ._joy2(16'hFFFF),
	.joy_ana1(16'd0), .joy_ana2(16'd0), .mouse_btn(mouse_buttons), .kms_level(kms_level), .kbd_mouse_type(kms_type),
	.kbd_mouse_data(kms_data), .aud_mix(), .IO_ENA(1'b0), .IO_STROBE(1'b0), .IO_WAIT(), .IO_DIN(16'd0),
	.memory_config(), .chipset_config(), .floppy_config(), .floppy_ext_drive(), .user_port_mode(), .snac_port(),
	.snac_af(), .scanline(), .ar(), .blver(), .ide_config(), .cpu_config(), .cache_config(), .bootrom(), .usrrst(),
	.cpurst(), .cpuhlt(), .host_cs(), .host_adr(), .host_we(), .host_bs(), .host_wdat(), .host_rdat(16'd0), .host_ack(1'b0));

integer errors = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s at %0t", s, $time);
end endtask

// ---- the trace: each level toggle {type, data}, each button change {3, buttons}
reg [10:0] tr [0:1][0:255];
integer    nt [0:1];
integer    run = 0, cyc = 0, last_t = -1000, gap_min = 1000;
reg        lvl_d = 0;
reg  [2:0] btn_d = 0;
always @(posedge clk) begin
	cyc = cyc + 1;
	lvl_d <= kms_level; btn_d <= mouse_buttons;
	if (kms_level !== lvl_d) begin
		tr[run][nt[run]] = {1'b0, kms_type, kms_data}; nt[run] = nt[run] + 1;
		if (run == 1) begin if (cyc - last_t < gap_min) gap_min = cyc - last_t; last_t = cyc; end
	end
	if (mouse_buttons !== btn_d) begin tr[run][nt[run]] = {3'b100, 5'd0, mouse_buttons}; nt[run] = nt[run] + 1; end
end

// ---- the link's frames
task automatic word(input [15:0] w); begin repeat (5) @(negedge clk); din = w; strobe = 1; @(negedge clk); strobe = 0; end endtask
task automatic lkey(input [7:0] k); begin
	@(negedge clk); uio = 1; word(16'h0005); word(k); repeat (5) @(negedge clk); uio = 0; repeat (20) @(negedge clk);
end endtask
task automatic lmouse(input [7:0] b, input [7:0] x, input [7:0] y, input [7:0] w); begin
	@(negedge clk); uio = 1; word(16'h0004); word(x); word(y); word(b); word(w); repeat (5) @(negedge clk); uio = 0;
	repeat (20) @(negedge clk);
end endtask
// ---- the PAD stores, back to back as Main's posted stores may come
task automatic st(input [7:0] op, input [7:0] idx, input [31:0] d); begin
	@(negedge clk100); waddr = {op, idx}; wdata = d; write = 1; @(negedge clk100); write = 0;
end endtask
task automatic pkey(input [7:0] k); begin st(8'h05, 8'h00, {24'd0, k}); end endtask
task automatic pmouse(input [7:0] b, input [7:0] x, input [7:0] y, input [7:0] w); begin
	st(8'h04, 8'h01, {24'd0, w}); st(8'h04, 8'h00, {8'd0, y, x, b});
end endtask

// every key a make and its break (bit 7), caps lock as the toggle sends it; mouse reports with negative deltas
localparam integer NK = 6, NM = 6;
reg [7:0] keys [0:NK-1];
reg [31:0] mice [0:NM-1];
initial begin
	keys[0] = 8'h45; keys[1] = 8'hC5; keys[2] = 8'h62; keys[3] = 8'h20; keys[4] = 8'hA0; keys[5] = 8'hE2;
	mice[0] = {8'h01, 8'h05, 8'hFD, 8'h01};   // {buttons, dx, dy, wheel}
	mice[1] = {8'h00, 8'h80, 8'h7F, 8'hFF};
	mice[2] = {8'h07, 8'h00, 8'h00, 8'h00};
	mice[3] = {8'h02, 8'hFF, 8'h01, 8'h03};
	mice[4] = {8'h02, 8'h10, 8'hF0, 8'h00};
	mice[5] = {8'h04, 8'hC0, 8'h40, 8'hFE};
end

integer i, sx [0:1], sy [0:1];
reg [7:0] scr [0:1];
initial begin
	nt[0] = 0; nt[1] = 0;
	ext_i.kbd_mouse_level = 1'b0; ext_i.mouse_buttons = 3'd0;   // power-up 0 (hps_ext has no reset)
	repeat (10) @(posedge clk); rst = 0; repeat (10) @(posedge clk);
	for (run = 0; run < 2; run = run + 1) begin
		if (run == 0) begin
			for (i = 0; i < NK; i = i + 1) lkey(keys[i]);
			for (i = 0; i < NM; i = i + 1) lmouse(mice[i][31:24], mice[i][23:16], mice[i][15:8], mice[i][7:0]);
		end
		else begin
			// bursts as Main's posted stores come, within PAD's 16-entry FIFO: the keys, then the mouse reports
			for (i = 0; i < NK; i = i + 1) pkey(keys[i]);
			repeat (400) @(posedge clk);
			for (i = 0; i < NM; i = i + 1) pmouse(mice[i][31:24], mice[i][23:16], mice[i][15:8], mice[i][7:0]);
		end
		repeat (3000) @(posedge clk);
		sx[run] = uio_i.mouse_x_pending; sy[run] = uio_i.mouse_y_pending;
		reg_addr = 8'hF8; #1 scr[run] = udata[7:0]; reg_addr = 8'd0;   // SCRDAT
		if (run == 0) begin           // userio's sums from zero again; the buttons as the link left them
			@(negedge clk); rst = 1; @(negedge clk); rst = 0;
			repeat (100) @(posedge clk);
		end
	end
	run = 2;
	$display("minimig_kbm: link trace %0d events, LW trace %0d, mouse x %0d/%0d y %0d/%0d wheel %0d/%0d, LW event gap min %0d cycles, drops %0d",
		nt[0], nt[1], sx[0], sx[1], sy[0], sy[1], scr[0], scr[1], gap_min, drops);
	if (nt[1] == 0) fail("no LW events");
	for (i = 0; i < nt[1] || i < nt[0]; i = i + 1)
		if (i < 200 && tr[0][i] !== tr[1][i]) fail($sformatf("event %0d: LW %h, link %h", i, tr[1][i], tr[0][i]));
	if (sx[0] != sx[1] || sy[0] != sy[1]) fail("the mouse sums differ");
	if (scr[0] !== scr[1]) fail("the wheel count differs");
	if (gap_min < 16) fail($sformatf("LW events %0d cycles apart (the CIA samples every 4)", gap_min));
	if (drops != 0 || pad.sdrop != 0) fail($sformatf("stores dropped: adapter %0d, PAD FIFO %0d", drops, pad.sdrop));
	if (errors == 0) $display("PASS minimig_kbm"); else $display("FAILED minimig_kbm: %0d errors", errors);
	$finish;
end
initial begin #(64'd50_000_000); $display("FAILED minimig_kbm: timeout"); $finish; end
endmodule
