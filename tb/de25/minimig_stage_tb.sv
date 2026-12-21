// SPDX-License-Identifier: GPL-3.0-or-later
// The STAGE copier (tb/de25/minimig_stage.sh): minimig_stage reads a DDR extent model through the drive-sounds
// arbiter and plays 0xF0 frames into the real userio and m68k bridge; the link's userio path beside it.
`timescale 1ns/1ps
module minimig_stage_tb;
parameter integer SEED = 1;
parameter integer VERBOSE = 0;
localparam [31:0] SIZE = 32'h0001_0000;          // a small extent: every check is relative to SIZE
`ifdef MM_TB_DE10
`include "de10/rtl/minimig_ddr_map.vh"
localparam [28:0] BASE_W = `MM_DE10_STAGE_W;     // the DE10 LWO extent (MM_TB_DE10: Minimig.sv's DE10 arm)
`else
localparam [28:0] BASE_W = 29'h04F8_0000;
`endif

integer seed = SEED;
reg clk114 = 0, clk = 0;
always #4.4 clk114 = ~clk114;
always @(posedge clk114) begin : div reg t = 0; t <= ~t; if (t) clk <= ~clk; end   // clk_sys = clk_114 / 4

reg  rst = 1, arst = 1;                 // arst: amiga_clk's reset, at power-up only
initial begin repeat (20) @(posedge clk); arst = 1'b0; end
wire clk7_en, clk7n_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk aclk(.clk_28(clk), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.reset_n(~arst));

// ---- the link's UIO select into userio, as the player drives it
reg  [15:0] l_din = 0;
reg         l_strobe = 0, l_uio = 0;
wire        l_wait;

// ---- the copier, its feed, userio and the bridge
reg         bell = 0;
reg  [31:0] bell_d = 0;
wire        hlt, own, f_ena, f_strobe, f_wait;
wire  [7:0] f_din;
wire [31:0] done;
wire [28:0] c_addr;
wire        c_read, c_valid, c_wait;
wire [63:0] c_rdata;
minimig_stage #(.BASE_W(BASE_W), .SIZE(SIZE)) dut
(
	.clk(clk), .reset(rst), .bell(bell), .bell_d(bell_d), .hlt(hlt), .done(done),
	.uio(l_uio), .own(own), .ena(f_ena), .strobe(f_strobe), .din(f_din), .wait_in(f_wait),
	.dclk(clk114), .d_addr(c_addr), .d_read(c_read), .d_rdata(c_rdata), .d_valid(c_valid), .d_wait(c_wait)
);
wire        u_ena, u_strobe, u_wait;
wire [15:0] u_din;
minimig_uio_feed feed(.own(own), .f_ena(f_ena), .f_strobe(f_strobe), .f_din(f_din), .f_wait(f_wait),
	.l_ena(l_uio), .l_strobe(l_strobe), .l_din(l_din), .l_wait(l_wait), .u_ena(u_ena), .u_strobe(u_strobe),
	.u_din(u_din), .u_wait(u_wait));

wire        host_cs, host_we, host_ack, cpurst;
wire [23:0] host_adr;
wire  [1:0] host_bs;
wire [15:0] host_wdat, host_rdat;
userio uio_i(.clk(clk), .reset(1'b1), .clk7_en(clk7_en), .reg_address_in(8'd0), .data_in(16'd0), .data_out(),
	.pot_cnt_en(1'b0), ._fire0(), ._fire1(), ._fire0_dat(1'b1), ._fire1_dat(1'b1), ._joy1(16'hFFFF), ._joy2(16'hFFFF),
	.joy_ana1(16'd0), .joy_ana2(16'd0), .mouse_btn(3'd0), .kms_level(1'b0), .kbd_mouse_type(2'd0), .kbd_mouse_data(8'd0),
	.aud_mix(), .IO_ENA(u_ena), .IO_STROBE(u_strobe), .IO_WAIT(u_wait), .IO_DIN(u_din), .memory_config(),
	.chipset_config(), .floppy_config(), .floppy_ext_drive(), .user_port_mode(), .snac_port(), .snac_af(), .scanline(),
	.ar(), .blver(), .ide_config(), .cpu_config(), .cache_config(), .bootrom(), .usrrst(), .cpurst(cpurst), .cpuhlt(hlt),
	.host_cs(host_cs), .host_adr(host_adr), .host_we(host_we), .host_bs(host_bs), .host_wdat(host_wdat),
	.host_rdat(host_rdat), .host_ack(host_ack));
wire        hwr, lwr, rd, rd_cyc, long_en, _dtack;
wire [23:1] a_out;
wire [15:0] d_out, data;
minimig_m68k_bridge br(.clk(clk), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.vpa(1'b0), .dbr(1'b0), .dbs(1'b0), .xbs(1'b0), .nrdy(1'b0), .bls(), .blit_nasty(1'b0), .memory_config(4'd0),
	._as(1'b1), ._lds(1'b1), ._uds(1'b1), .r_w(1'b1), .cpu_long(1'b0), .long_en(long_en), ._dtack(_dtack), .rd(rd),
	.rd_cyc(rd_cyc), .hwr(hwr), .lwr(lwr), .address(23'd0), .address_out(a_out), .cpudatain(16'd0), .data(data),
	.data_out(d_out), .data_in(16'd0), ._cpu_reset(1'b0), .cpu_halt(hlt), .host_cs(host_cs), .host_adr(host_adr[23:1]),
	.host_we(host_we), .host_bs(host_bs), .host_wdat(host_wdat), .host_rdat(host_rdat), .host_ack(host_ack));

// ---- the DDR side: the drive-sounds arbiter with a second reader, onto an Avalon model with random latency
reg  [28:0] o_addr = 0;
reg         o_read = 0;
wire [63:0] o_rdata;
wire        o_valid, o_wait;
wire [28:0] s_address;
wire  [7:0] s_burstcount, s_byteenable;
wire        s_read, s_write;
wire [63:0] s_writedata;
reg  [63:0] s_readdata = 0;
reg         s_readdatavalid = 0, s_wr_rand = 1;
wire        s_waitrequest;
`ifdef MM_TB_DE10
// the DE10 arm: the A2065's port (a card reader, priority) and the copier share stg_arb ahead of the arbiter
reg  [28:0] k_addr = 0;
reg         k_read = 0;
wire [63:0] k_rdata, g_readdata;
wire        k_valid, k_wait, g_read, g_write, g_readdatavalid, g_waitrequest;
wire [28:0] g_address;
wire  [7:0] g_burstcount, g_byteenable;
wire [63:0] g_writedata;
a2065_ddram_arbiter stg_arb(.clk(clk114), .rst(rst),
	.m0_address(k_addr), .m0_burstcount(8'd1), .m0_read(k_read), .m0_readdata(k_rdata), .m0_readdatavalid(k_valid),
	.m0_writedata(64'd0), .m0_byteenable(8'hFF), .m0_write(1'b0), .m0_waitrequest(k_wait),
	.m1_address(c_addr), .m1_burstcount(8'd1), .m1_read(c_read), .m1_readdata(c_rdata), .m1_readdatavalid(c_valid),
	.m1_writedata(64'd0), .m1_byteenable(8'hFF), .m1_write(1'b0), .m1_waitrequest(c_wait),
	.s_address(g_address), .s_burstcount(g_burstcount), .s_read(g_read), .s_readdata(g_readdata),
	.s_readdatavalid(g_readdatavalid), .s_writedata(g_writedata), .s_byteenable(g_byteenable), .s_write(g_write),
	.s_waitrequest(g_waitrequest));
integer k_n = 0;
reg [28:0] k_last = 0;
reg        k_pend = 0;         // the card is held in reset with the arbiters, as in Minimig.sv: no read across one
always @(posedge clk114) begin
	if (rst) begin k_read <= 1'b0; k_pend <= 1'b0; end
	else if (k_read && !k_wait) begin k_read <= 1'b0; k_last <= k_addr; k_pend <= 1'b1; end
	else if (!k_read && !k_pend && ($random(seed) & 127) == 0) begin
		k_addr <= 29'h03FE_0000 + ($random(seed) & 255); k_read <= 1'b1;
	end
	if (k_valid && !rst) begin
		k_n = k_n + 1; k_pend <= 1'b0;
		if (!k_pend) fail("the card's reader got a word it did not ask for");
		else if (k_rdata !== {k_last, 3'b101, k_last, 3'b011}) fail("the card's reader got another master's word");
	end
end
a2065_ddram_arbiter arb(.clk(clk114), .rst(rst),
	.m0_address(g_address), .m0_burstcount(g_burstcount), .m0_read(g_read), .m0_readdata(g_readdata),
	.m0_readdatavalid(g_readdatavalid), .m0_writedata(g_writedata), .m0_byteenable(g_byteenable), .m0_write(g_write),
	.m0_waitrequest(g_waitrequest),
`else
a2065_ddram_arbiter arb(.clk(clk114), .rst(rst),
	.m0_address(c_addr), .m0_burstcount(8'd1), .m0_read(c_read), .m0_readdata(c_rdata), .m0_readdatavalid(c_valid),
	.m0_writedata(64'd0), .m0_byteenable(8'hFF), .m0_write(1'b0), .m0_waitrequest(c_wait),
`endif
	.m1_address(o_addr), .m1_burstcount(8'd1), .m1_read(o_read), .m1_readdata(o_rdata), .m1_readdatavalid(o_valid),
	.m1_writedata(64'd0), .m1_byteenable(8'hFF), .m1_write(1'b0), .m1_waitrequest(o_wait),
	.s_address(s_address), .s_burstcount(s_burstcount), .s_read(s_read), .s_readdata(s_readdata),
	.s_readdatavalid(s_readdatavalid), .s_writedata(s_writedata), .s_byteenable(s_byteenable), .s_write(s_write),
	.s_waitrequest(s_waitrequest));

reg [7:0] ext [0:SIZE-1];
function automatic [63:0] word_at(input [28:0] a);
	integer b; reg [63:0] w; begin
	w = 0;
	if (a >= BASE_W && a < BASE_W + SIZE / 8)
		for (b = 0; b < 8; b = b + 1) w[8 * b +: 8] = ext[(a - BASE_W) * 8 + b];
	else w = {a, 3'b101, a, 3'b011};          // outside the extent: a pattern the second reader checks
	word_at = w;
end endfunction
integer errors = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 16) $display("FAIL %s at %0t", s, $time);
end endtask
integer lat = 0, outside = 0;
reg [28:0] pa = 0; reg pend = 0;
assign s_waitrequest = s_wr_rand | pend;   // one read outstanding
always @(posedge clk114) begin
	s_readdatavalid <= 1'b0;
	s_wr_rand       <= ($random(seed) & 3) == 0;
	if (s_read && !s_waitrequest) begin
		pend <= 1; pa <= s_address; lat <= 3 + ($random(seed) & 15);
		if (s_address == c_addr && c_read && (s_address < BASE_W || s_address >= BASE_W + SIZE / 8)) outside = outside + 1;
	end
	if (pend) begin
		if (lat == 0) begin s_readdatavalid <= 1'b1; s_readdata <= word_at(pa); pend <= 0; end
		else lat <= lat - 1;
	end
	if (s_write) fail("a write on the DDR port");
end
// the second reader: random single reads outside the extent, each answered with its own pattern
integer o_n = 0;
always @(posedge clk114) begin
	if (o_read && !o_wait) o_read <= 1'b0;
	else if (!o_read && ($random(seed) & 255) == 0) begin o_addr <= 29'h04C0_0000 + ($random(seed) & 255); o_read <= 1'b1; end
end
reg [28:0] o_last = 0;
always @(posedge clk114) begin
	if (o_read && !o_wait) o_last <= o_addr;
	if (o_valid) begin
		o_n = o_n + 1;
		if (o_rdata !== {o_last, 3'b101, o_last, 3'b011}) fail("the second reader got another master's word");
	end
end

// ---- every host write the bridge makes, against the expected list
reg  [23:0] exp_a [0:65535];
reg  [15:0] exp_d [0:65535];
integer ne = 0, nw = 0, ix = 0, last_w = 0, cyc = 0;
reg wr_d = 0, judge = 1;         // judge 0: a cut copy's writes are counted, not checked
always @(posedge clk) begin
	cyc = cyc + 1;
	wr_d <= hwr | lwr;
	if ((hwr | lwr) & ~wr_d) begin
		if (!hwr || !lwr) fail("a host write with one byte strobe");
		if (!judge) ;
		else if (ix < ne) begin
			if ({a_out, 1'b0} !== exp_a[ix] || d_out !== exp_d[ix])
				fail($sformatf("write %0d: %h=%h, expected %h=%h", ix, {a_out, 1'b0}, d_out, exp_a[ix], exp_d[ix]));
		end else fail($sformatf("an unexpected write %h=%h", {a_out, 1'b0}, d_out));
		nw = nw + 1; ix = ix + 1; last_w = cyc;
	end
end

// ---- the link: words at its gap, IO_WAIT honoured
integer lowrun = 100;
always @(posedge clk) if (l_strobe || l_wait) lowrun = 0; else lowrun = lowrun + 1;
task automatic lword(input [15:0] w); begin
	while (lowrun < 5) @(negedge clk);
	l_din = w; l_strobe = 1; @(negedge clk); l_strobe = 0;
end endtask
task automatic lbegin; begin @(negedge clk); l_uio = 1; repeat (2) @(negedge clk); end endtask
task automatic lend; begin while (lowrun < 5) @(negedge clk); l_uio = 0; repeat (3) @(negedge clk); end endtask
task automatic link_reset(input [2:0] bits); begin lbegin; lword(16'h00F1); lword({13'd0, bits}); lend; end endtask
task automatic link_f0(input [23:0] a, input integer n); integer k; reg [15:0] w; begin
	lbegin; lword(16'h00F0); lword(a[7:0]); lword(a[15:8]); lword(a[23:16]); lword(16'h0000);
	for (k = 0; k < n; k = k + 1) begin
		if (k % 2 == 0) w[15:8] = $random(seed);
		else begin w[7:0] = $random(seed); exp_a[ne] = a + k - 1; exp_d[ne] = w; ne = ne + 1; end
		lword({8'h00, k % 2 ? w[7:0] : w[15:8]});
	end
	lend;
end endtask

// ---- Main's side: bytes, entries, then the header; DOORBELL = seq
task automatic put32(input integer off, input [31:0] v); integer b; begin
	for (b = 0; b < 4; b = b + 1) ext[off + b] = v[8 * b +: 8];
end endtask
task automatic header(input [31:0] magic, input [31:0] seq, input [31:0] n); begin
	put32(0, magic); put32(4, seq); put32(8, n); put32(12, 0);
end endtask
task automatic entry(input integer k, input [31:0] dest, input [31:0] src, input [31:0] len); begin
	put32(16 + 16 * k, dest); put32(20 + 16 * k, src); put32(24 + 16 * k, len); put32(28 + 16 * k, 32'hA5A5_A5A5);
end endtask
task automatic image(input [31:0] dest, input [31:0] src, input [31:0] len, input integer expect_it); integer j; begin
	for (j = 0; j < len; j = j + 1) ext[src + j] = $random(seed);
	if (expect_it) for (j = 0; j + 1 < len; j = j + 2) begin
		exp_a[ne] = dest + j; exp_d[ne] = {ext[src + j], ext[src + j + 1]}; ne = ne + 1;
	end
end endtask
task automatic ring(input [31:0] seq); begin
	@(negedge clk); bell_d = seq; bell = 1; @(negedge clk); bell = 0;
end endtask
integer busy_seen = 0;
task automatic wait_done(input [31:0] seq, input [7:0] st, input string what); integer t; begin
	t = 0;
	@(negedge clk);
	while ((done[31:8] !== seq[23:0] || done[7:0] === 8'd0) && t < 200000) begin
		if (done === {seq[23:0], 8'd0}) busy_seen = busy_seen + 1;
		@(negedge clk); t = t + 1;
	end
	if (VERBOSE) $display("  run %0s: DONE %h at %0t, writes %0d/%0d", what, done, $time, ix, ne);
	if (done !== {seq[23:0], st}) fail($sformatf("%s: DONE %h, expected %h", what, done, {seq[23:0], st}));
	if (judge && ix != ne) fail($sformatf("%s: %0d of %0d writes", what, ix, ne));
end endtask

localparam [31:0] MAGIC = 32'h3147_5453;
localparam [7:0] BUSY = 0, DONE = 1, BADTABLE = 2, BADRANGE = 3, REFUSED = 4;
integer i, w0 = 0, runs = 0;
initial begin
	for (i = 0; i < SIZE; i = i + 1) ext[i] = 8'hEE;
	repeat (20) @(posedge clk); rst = 0; repeat (20) @(posedge clk);
	if (done !== 32'd0) fail("DONE out of reset");
	link_reset(3'b000);                               // userio's cpuhlt has no reset: as at power-up
	// not halted: Refused, nothing written
	header(MAGIC, 1, 1); entry(0, 24'h001000, 32'h100, 32); image(24'h001000, 32'h100, 32, 0);
	ring(1); wait_done(1, REFUSED, "not halted"); runs = runs + 1;
	// halted (0xF1, HLT|RST), then the link's 0xF0 path with the copier idle: the fallback
	link_reset(3'b110);
	link_f0(24'h000400, 64);
	repeat (200) @(posedge clk);
	if (ix != ne) fail("the link fallback's writes");
	// a table of four entries, odd source, a zero length, a custom-chip word; header last
	image(24'hF80000, 32'h400, 1024, 1);
	image(24'h000800, 32'h803, 6, 1);
	image(24'h000900, 32'h810, 0, 1);
	image(24'hDFF180, 32'h820, 2, 1);
	entry(0, 24'hF80000, 32'h400, 1024); entry(1, 24'h000800, 32'h803, 6); entry(2, 24'h000900, 32'h810, 0);
	entry(3, 24'hDFF180, 32'h820, 2);
	header(MAGIC, 32'h0100_0002, 4);
	ring(32'h0100_0002);
	repeat (300) @(posedge clk);
	if (done !== {24'h000002, BUSY}) fail($sformatf("DONE while copying %h", done));
	ring(32'h99);                                   // a doorbell while Busy is ignored
	wait_done(32'h0100_0002, DONE, "four entries"); runs = runs + 1;
	// header last: the entries are new, the header still the last run's: BadTable, nothing written
	image(24'h002000, 32'h400, 64, 0); entry(0, 24'h002000, 32'h400, 64);
	ring(3); wait_done(3, BADTABLE, "stale header"); runs = runs + 1;
	header(32'h3147_5454, 4, 1); ring(4); wait_done(4, BADTABLE, "bad magic"); runs = runs + 1;
	// BadRange: each entry's own check, and a bad second entry after a good first one; nothing written
	header(MAGIC, 5, 1); entry(0, 24'h002000, SIZE - 32, 34); ring(5); wait_done(5, BADRANGE, "past the extent"); runs = runs + 1;
	header(MAGIC, 6, 1); entry(0, 32'h00FF_FFF0, 32'h400, 32); ring(6); wait_done(6, BADRANGE, "past 24 bits"); runs = runs + 1;
	header(MAGIC, 7, 1); entry(0, 32'h0100_0000, 32'h400, 2); ring(7); wait_done(7, BADRANGE, "dest bit 24"); runs = runs + 1;
	header(MAGIC, 8, 1); entry(0, 24'h002001, 32'h400, 32); ring(8); wait_done(8, BADRANGE, "odd dest"); runs = runs + 1;
	header(MAGIC, 9, 1); entry(0, 24'h002000, 32'h400, 33); ring(9); wait_done(9, BADRANGE, "odd length"); runs = runs + 1;
	header(MAGIC, 10, 1); entry(0, 24'h002000, SIZE, 0); ring(10); wait_done(10, BADRANGE, "source at the end"); runs = runs + 1;
	header(MAGIC, 11, (SIZE - 16) / 16 + 1); ring(11); wait_done(11, BADRANGE, "table past the extent"); runs = runs + 1;
	header(MAGIC, 12, 2); entry(0, 24'h002000, 32'h400, 64); entry(1, 24'h003000, SIZE - 2, 4);
	ring(12); wait_done(12, BADRANGE, "a bad second entry"); runs = runs + 1;
	header(MAGIC, 13, 0); ring(13); wait_done(13, DONE, "count 0"); runs = runs + 1;
	// a link UIO transaction across the copy's end: the copier keeps userio until the select drops
	image(24'h004000, 32'h1000, 48, 1); entry(0, 24'h004000, 32'h1000, 48); header(MAGIC, 14, 1);
	ring(14);
	while (!own) @(negedge clk);
	lbegin; lword(16'h0063);
	for (i = 0; i < 700; i = i + 1) lword(i % 2 ? 16'h0000 : 16'h00F1);
	if (done[7:0] !== BUSY) fail("DONE before the link's select dropped");
	lend;
	wait_done(14, DONE, "across a link transaction"); runs = runs + 1;
	if (!hlt) fail("the link's words reached userio during the copy (the halt fell)");
	link_f0(24'h000500, 32);                         // the link path after a copy
	repeat (300) @(posedge clk);
	if (ix != ne) fail("the link after a copy");
	// the halt falls mid-copy (Main's 0xF1 0): Refused; the frame is cut, at most the write in flight follows
	judge = 0;
	image(24'h010000, 32'h2000, 4000, 0); entry(0, 24'h010000, 32'h2000, 4000); header(MAGIC, 15, 1);
	ring(15);
	repeat (3000) @(posedge clk);
	if (!own) fail("the copier did not own userio mid-copy");
	force minimig_stage_tb.uio_i.cpuhlt = 1'b0;            // the halt falls, as no link frame can make it here
	@(negedge clk); release minimig_stage_tb.uio_i.cpuhlt;
	w0 = nw;
	wait_done(15, REFUSED, "halt fell"); runs = runs + 1;
	if (own) fail("the copier kept userio after Refused");
	repeat (500) @(posedge clk);
	if (nw > w0 + 1) fail($sformatf("%0d writes after the halt fell", nw - w0));
	if (nw < 10) fail("the cut copy wrote nothing before the halt fell");
	ix = nw; ne = nw;
	link_reset(3'b110);
	// reset mid-copy (RUN's fall): DONE {0, Busy}; then a run works
	image(24'h010000, 32'h2000, 512, 0); entry(0, 24'h010000, 32'h2000, 512); header(MAGIC, 16, 1);
	ring(16); repeat (2000) @(posedge clk);
	@(negedge clk); rst = 1; if (VERBOSE) $display("  reset at %0t, %0d writes", $time, nw); repeat (10) @(negedge clk); rst = 0; repeat (40) @(negedge clk);
	if (done !== 32'd0) fail("DONE after reset");
	// userio holds a cut frame's last pair until its next frame (host_cs updates only under IO_ENA): the link's
	// own cut-record case; one late write is allowed
	w0 = nw;
	link_reset(3'b110);
	repeat (200) @(posedge clk);
	if (nw > w0 + 1) fail($sformatf("%0d writes after the reset", nw - w0));
	ix = nw; ne = nw; judge = 1;
	image(24'h020000, 32'h3000, 128, 1); entry(0, 24'h020000, 32'h3000, 128); header(MAGIC, 17, 1);
	ring(17); wait_done(17, DONE, "after a reset"); runs = runs + 1;
	repeat (100) @(posedge clk);
	if (outside) fail($sformatf("%0d copier reads outside the extent", outside));
	$display("minimig_stage: %0d runs, %0d host writes, %0d second-reader words, Busy seen %0d cycles", runs, nw, o_n,
		busy_seen);
`ifdef MM_TB_DE10
	$display("minimig_stage: DE10 arm, extent word %h, %0d card-reader words", BASE_W, k_n);
	if (k_n <= 10) fail("the card's reader starved");
`endif
	if (errors == 0 && busy_seen > 0 && o_n > 10) $display("PASS minimig_stage");
	else $display("FAILED minimig_stage: %0d errors", errors);
	$finish;
end
initial begin #(64'd60_000_000); $display("FAILED minimig_stage: timeout"); $finish; end
endmodule
