// SPDX-License-Identifier: GPL-3.0-or-later
// The link sinks at the download player's pace: userio's 0xF0 writes through the bridge, hps_ext's 0x61 sinks, records
// cut at RUN's fall, 0xF0 with the emu RESET high (tb/de25/minimig_fio.sh, de25/ROUTEA-NOTES.md "Sink pacing").
`timescale 1ns/1ps
module minimig_fio_tb;
parameter integer GAP = 5;
parameter integer RESET_HIGH = 0;       // 1: amiga_clk held in reset, as emu RESET during calibration without SELF_HOLD
parameter integer SEED = 1;

integer seed = SEED;
reg clk = 0;
always #17.6 clk = ~clk;

reg  arst = 1;                          // emu RESET at power-up, then low unless RESET_HIGH
initial begin repeat (20) @(posedge clk); arst = RESET_HIGH ? 1'b1 : 1'b0; end
wire clk7_en, clk7n_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk aclk(.clk_28(clk), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.reset_n(~arst));

// the link nets as the shell's player drives them
reg  [15:0] din = 0;
reg         strobe = 0, uio = 0;
wire [35:0] ext;
assign ext[31:16] = din;
assign ext[33] = strobe;
assign ext[34] = uio;
assign ext[35] = 1'b0;
wire        io_strobe, io_fpga, io_uio;
wire [15:0] io_din;
wire [15:0] ide_dout, cdda_dout, akiko_dout, cdtv_dout;
wire  [4:0] ide_addr;
wire        ide_rd, ide_wr, cdda_wr, cdda_flush, akiko_wr, akiko_rd, akiko_cs, akiko_cs_sec, akiko_cs_nvr, akiko_cs_subcode;
wire        cdtv_wr, cdtv_rd, cdtv_cs, cdtv_cs_sec, cdtv_cs_stch, cdtv_cs_nvr, cdtv_cs_card;
hps_ext ext_i(.clk_sys(clk), .EXT_BUS(ext), .io_strobe(io_strobe), .io_fpga(io_fpga), .io_uio(io_uio), .io_din(io_din),
	.fpga_dout(16'h0), .ide_din(16'h0), .ide_dout(ide_dout), .ide_addr(ide_addr), .ide_rd(ide_rd), .ide_wr(ide_wr),
	.ide_req(6'd0), .mouse_buttons(), .kbd_mouse_level(), .kbd_mouse_type(), .kbd_mouse_data(), .scr_hbl_l(12'd0),
	.scr_hbl_r(12'd0), .scr_hsize(12'd0), .scr_vbl_t(12'd0), .scr_vbl_b(12'd0), .scr_vsize(12'd0), .scr_flg(7'd0),
	.scr_res(2'd0), .shbl_l(), .shbl_r(), .svbl_t(), .svbl_b(), .sset(), .cdda_req(1'b0), .cdda_wr(cdda_wr),
	.cdda_dout(cdda_dout), .cdda_flush(cdda_flush), .akiko_din(16'h0), .akiko_dout(akiko_dout), .akiko_wr(akiko_wr),
	.akiko_rd(akiko_rd), .akiko_cs(akiko_cs), .akiko_cs_sec(akiko_cs_sec), .akiko_cs_nvr(akiko_cs_nvr),
	.akiko_cs_subcode(akiko_cs_subcode), .akiko_req(1'b0), .akiko_sec_req(1'b0), .akiko_rx_busy(1'b0),
	.akiko_nvr_dirty(1'b0), .akiko_rst_cnt(2'd0), .cdtv_din(16'h0), .cdtv_dout(cdtv_dout), .cdtv_wr(cdtv_wr),
	.cdtv_rd(cdtv_rd), .cdtv_cs(cdtv_cs), .cdtv_cs_sec(cdtv_cs_sec), .cdtv_cs_stch(cdtv_cs_stch),
	.cdtv_cs_nvr(cdtv_cs_nvr), .cdtv_cs_card(cdtv_cs_card), .cdtv_req(1'b0), .cdtv_nvr_dirty(1'b0),
	.cdtv_card_dirty(1'b0));

wire        io_wait, host_cs, host_we, host_ack, cpuhlt;
wire [23:0] host_adr;
wire  [1:0] host_bs;
wire [15:0] host_wdat, host_rdat;
userio uio_i(.clk(clk), .reset(1'b1), .clk7_en(clk7_en), .reg_address_in(8'd0), .data_in(16'd0), .data_out(),
	.pot_cnt_en(1'b0), ._fire0(), ._fire1(), ._fire0_dat(1'b1), ._fire1_dat(1'b1), ._joy1(16'hFFFF), ._joy2(16'hFFFF),
	.joy_ana1(16'd0), .joy_ana2(16'd0), .mouse_btn(3'd0), .kms_level(1'b0), .kbd_mouse_type(2'd0), .kbd_mouse_data(8'd0),
	.aud_mix(), .IO_ENA(io_uio), .IO_STROBE(io_strobe), .IO_WAIT(io_wait), .IO_DIN(io_din), .memory_config(),
	.chipset_config(), .floppy_config(), .floppy_ext_drive(), .user_port_mode(), .snac_port(), .snac_af(), .scanline(),
	.ar(), .blver(), .ide_config(), .cpu_config(), .cache_config(), .bootrom(), .usrrst(), .cpurst(), .cpuhlt(cpuhlt),
	.host_cs(host_cs), .host_adr(host_adr), .host_we(host_we), .host_bs(host_bs), .host_wdat(host_wdat),
	.host_rdat(host_rdat), .host_ack(host_ack));

// the 68k held and halted (Main's RST_CPU|HLT during an upload; the DDRAM2 hold adds nothing on this path)
wire        hwr, lwr, rd, rd_cyc, long_en, _dtack;
wire [23:1] a_out;
wire [15:0] d_out, data;
minimig_m68k_bridge br(.clk(clk), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.vpa(1'b0), .dbr(1'b0), .dbs(1'b0), .xbs(1'b0), .nrdy(1'b0), .bls(), .blit_nasty(1'b0), .memory_config(4'd0),
	._as(1'b1), ._lds(1'b1), ._uds(1'b1), .r_w(1'b1), .cpu_long(1'b0), .long_en(long_en), ._dtack(_dtack), .rd(rd),
	.rd_cyc(rd_cyc), .hwr(hwr), .lwr(lwr), .address(23'd0), .address_out(a_out), .cpudatain(16'd0), .data(data),
	.data_out(d_out), .data_in(16'd0), ._cpu_reset(1'b0), .cpu_halt(1'b1), .host_cs(host_cs), .host_adr(host_adr[23:1]),
	.host_we(host_we), .host_bs(host_bs), .host_wdat(host_wdat), .host_rdat(host_rdat), .host_ack(host_ack));

integer errors = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s at %0t", s, $time);
end endtask

// ---- the player (hps_ocram_fplay): each strobe, then GAP consecutive cycles with IO_WAIT low, then the next strobe;
//      a frame's select drops after its last word's GAP low cycles, or at once when the session's end cuts it
integer lowrun = 1000, words = 0, wlat = 0, wlat_max = 0, strobes_in_wait = 0;
reg     wpend = 0;
always @(posedge clk) begin
	if (strobe && io_wait) strobes_in_wait = strobes_in_wait + 1;
	if (strobe || io_wait) lowrun = 0; else lowrun = lowrun + 1;
	if (strobe) begin wpend = 1; wlat = 0; end
	else if (wpend) begin
		wlat = wlat + 1;
		if (io_wait) begin wpend = 0; if (wlat > wlat_max) wlat_max = wlat; end
		else if (wlat > GAP) wpend = 0;
	end
end
task automatic word(input [15:0] w); begin
	while (lowrun < GAP) @(negedge clk);
	din = w; strobe = 1; words = words + 1;
	@(negedge clk); strobe = 0;
end endtask
task automatic rec_begin; begin @(negedge clk); uio = 1; repeat (2) @(negedge clk); end endtask
task automatic rec_end(input integer cut); begin
	if (!cut) while (lowrun < GAP) @(negedge clk);
	uio = 0; repeat (3) @(negedge clk);
end endtask

// ---- 0xF0: the expected bus writes and the ones the bridge makes
reg  [23:0] exp_a [0:65535];
reg  [15:0] exp_d [0:65535];
reg         exp_o [0:65535];          // the last pair of a record cut right after it: may be dropped
integer     nopt = 0, ne = 0, nw = 0, ix = 0, skipped = 0, acks = 0;
reg         wr_d = 0, ack_d = 0;
always @(posedge clk) begin
	wr_d <= hwr | lwr;
	ack_d <= host_ack;
	if (host_ack & ~ack_d) acks = acks + 1;
	if ((hwr | lwr) & ~wr_d) begin
		if (!hwr || !lwr) fail("a host write with one byte strobe");
		while (ix < ne && exp_o[ix] && ({a_out, 1'b0} !== exp_a[ix] || d_out !== exp_d[ix])) begin ix = ix + 1; skipped = skipped + 1; end
		if (ix < ne) begin
			if ({a_out, 1'b0} !== exp_a[ix] || d_out !== exp_d[ix])
				fail($sformatf("write %0d: %h=%h, expected %h=%h", ix, {a_out, 1'b0}, d_out, exp_a[ix], exp_d[ix]));
		end else fail("a write nobody sent");
		nw = nw + 1; ix = ix + 1;
	end
end
task automatic f0(input [23:0] a, input integer n, input integer cut); // n data bytes; cut: stop after that many
	integer k; reg [15:0] w; begin
	rec_begin;
	word(16'h00F0);
	word({8'h00, a[7:0]}); word({8'h00, a[15:8]}); word({8'h00, a[23:16]}); word(16'h0000);
	for (k = 0; k < n && k < cut; k = k + 1) begin
		if (k % 2 == 0) w[15:8] = $random(seed); else begin
			w[7:0] = $random(seed); exp_a[ne] = a + k - 1; exp_d[ne] = w; exp_o[ne] = (k + 1 == cut); nopt = nopt + exp_o[ne]; ne = ne + 1;
		end
		word({8'h00, k % 2 ? w[7:0] : w[15:8]});
	end
	rec_end(cut < n);
end endtask

// ---- 0x61: each word from the fourth on is one write pulse to the selected sink, its data held a cycle beyond
integer p_ide = 0, p_cdda = 0, p_akiko = 0, p_cdtv = 0, last_pulse = -10, cyc = 0;
reg [15:0] last_d;
reg        pulse_d = 0;
wire       any_wr = ide_wr | cdda_wr | akiko_wr | cdtv_wr;
always @(posedge clk) begin
	cyc = cyc + 1;
	if (any_wr) begin
		if (cyc - last_pulse < 2) fail("0x61 write pulses closer than two cycles");
		last_pulse = cyc;
		if (ide_wr) p_ide = p_ide + 1;
		if (cdda_wr) p_cdda = p_cdda + 1;
		if (akiko_wr) p_akiko = p_akiko + 1;
		if (cdtv_wr) p_cdtv = p_cdtv + 1;
		last_d = ide_wr ? ide_dout : cdda_wr ? cdda_dout : akiko_wr ? akiko_dout : cdtv_dout;
	end
	if (pulse_d && (ide_dout !== last_d || cdda_dout !== last_d || akiko_dout !== last_d || cdtv_dout !== last_d))
		fail("0x61 data changed the cycle after its pulse (the NVRAM high byte)");
	pulse_d <= any_wr;
end
task automatic x61(input [15:0] sel, input integer n, input integer cut); integer k; begin
	rec_begin;
	word(16'h0061); word(sel); word(16'h0000);
	for (k = 0; k < n && k < cut; k = k + 1) word($random(seed));
	rec_end(cut < n);
end endtask

integer i, e_ide = 0, e_cdda = 0, e_akiko = 0, e_cdtv = 0, cutw = 0;
initial begin
	repeat (50) @(posedge clk);
	// a Kickstart-like upload: 0xF80000, 512 bytes per record
	for (i = 0; i < 16; i = i + 1) f0(24'hF80000 + i * 512, 512, 1 << 30);
	// records cut at RUN's fall: after an odd and an even data byte, then right on a write
	f0(24'h000100, 64, 9);  f0(24'h000200, 64, 10);  f0(24'h000300, 64, 2);
	for (i = 0; i < 4; i = i + 1) f0(24'h001000 + i * 64, 64, 1 << 30);
	// 0x61: IDE, CDDA, Akiko (sector, NVRAM), CDTV (command, NVRAM); one record cut short
	x61(16'hF000, 256, 1 << 30); e_ide = e_ide + 256;
	x61(16'hF200, 128, 1 << 30); e_cdda = e_cdda + 128;
	x61(16'hF500, 100, 1 << 30); e_akiko = e_akiko + 100;
	x61(16'hF440, 64, 1 << 30);  e_akiko = e_akiko + 64;
	x61(16'hF800, 32, 1 << 30);  e_cdtv = e_cdtv + 32;
	x61(16'hF880, 64, 1 << 30);  e_cdtv = e_cdtv + 64;
	x61(16'hF000, 256, 77);      e_ide = e_ide + 77;
	x61(16'hF200, 16, 1 << 30);  e_cdda = e_cdda + 16;
	repeat (400) @(posedge clk);
	if (host_cs) fail("host_cs left high after the last record");
	if (io_wait) fail("IO_WAIT left high after the last record");
	$display("minimig_fio: GAP %0d RESET_HIGH %0d: %0d words, 0xF0 writes %0d of %0d (%0d cut pairs dropped, acks %0d), IO_WAIT within %0d cycles (contract %0d), strobes while waiting %0d",
		GAP, RESET_HIGH, words, nw, ne, skipped, acks, wlat_max, GAP - 3, strobes_in_wait);
	$display("minimig_fio: 0x61 pulses IDE %0d/%0d CDDA %0d/%0d Akiko %0d/%0d CDTV %0d/%0d",
		p_ide, e_ide, p_cdda, e_cdda, p_akiko, e_akiko, p_cdtv, e_cdtv);
	if (RESET_HIGH) begin
		// the hazard: every pair acked, none written
		if (nw == 0 && acks + nopt >= ne && errors == 0) $display("PASS minimig_fio: emu RESET high loses every 0xF0 write (%0d acked, 0 written)", acks);
		else $display("FAILED minimig_fio: %0d written with RESET high", nw);
	end
	else if (errors == 0 && nw + skipped == ne && wlat_max <= GAP - 3 && strobes_in_wait == 0 && p_ide == e_ide && p_cdda == e_cdda &&
	         p_akiko == e_akiko && p_cdtv == e_cdtv && ne > 4000)
		$display("PASS minimig_fio");
	else $display("FAILED minimig_fio: %0d errors", errors);
	$finish;
end
initial begin #(64'd200_000_000); $display("FAILED minimig_fio: timeout (%0d words)", words); $finish; end
endmodule
