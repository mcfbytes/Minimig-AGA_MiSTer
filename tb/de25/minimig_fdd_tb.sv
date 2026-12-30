// SPDX-License-Identifier: GPL-3.0-or-later
// The floppy on WORDS and ring 1 (tb/de25/minimig_fdd.sh, de25/BUILD3.md 3-5): two paula_floppy, L fed by the link's
// select-1 beat as today, R by DiskStanding stores and 0x0064 records; the same Amiga drives both, and they must agree.
`timescale 1ns/1ps
module minimig_fdd_tb;
parameter integer GAP = 5;
parameter integer SEED = 1;

integer seed = SEED;
reg clk = 0;
always #17.6 clk = ~clk;
reg [1:0] ph = 0;
always @(posedge clk) ph <= ph + 2'd1;
wire clk7_en = ph == 2'd3, clk7n_en = ph == 2'd1;

localparam [8:1] DSKLEN = 9'h024 >> 1, DSKSYNC = 9'h07e >> 1, DSKDAT = 9'h026 >> 1, DSKDATR = 9'h008 >> 1,
                 NOREG = 8'hFF;
reg         reset = 1;
reg   [8:1] ra = NOREG;
reg  [15:0] dbus = 0;
reg   [3:0] _sel = 4'b1110;
reg         _step = 1, direc = 1, side = 1, _motor = 0, wsync = 0, zact = 0;
reg   [1:0] drives = 2'd1;
reg         drain_l = 0, drain_r = 0;   // the Amiga's DMA reads DSKDATR, per instance

// L: the link only
reg         ena_l = 0, stb_l = 0;
reg  [15:0] din_l = 0;
wire        wait_l, twait_l, blk_l, sync_l, dmal_l;
wire [15:0] dout_l, bus_l;
wire [47:0] rd_l;
paula_floppy L(.clk(clk), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .reset(reset), .ntsc(1'b0), .sof(1'b0), .enable(1'b1),
	.reg_address_in(drain_l ? DSKDATR : ra), .data_in(dbus), .data_out(bus_l), .dmal(dmal_l), .dmas(), ._step(_step),
	.direc(direc), ._sel(_sel), .side(side), ._motor(_motor), ._track0(), ._change(), ._ready(), ._wprot(), .index(),
	.blckint(blk_l), .syncint(sync_l), .wordsync(wsync), .IO_ENA(ena_l), .IO_STROBE(stb_l), .IO_WAIT(wait_l),
	.IO_DIN(din_l), .IO_DOUT(dout_l), .fdd_led(), .floppy_drives(drives), .floppy_zero_active(zact),
	.floppy_ext_drive(12'd0), .floppy_speed_allowed(1'b0), .floppy_speed(), .enable_mister_floppy(1'b0), .trackdisp(),
	.secdisp(), .floppy_fwr(), .floppy_frd(), .precomp(2'd0), .USER_IN(7'h7F), .USER_OUT(), .mister_floppy_status(),
	.drive_snd(), .IO_UIO(1'b0), .fdd_lw_wait(twait_l), .fdd_lw_we(1'b0), .fdd_lw_std(16'd0), .fdd_lw_rd(rd_l));

// R: WORDS and ring 1, with its link arm for interleaved polls and the write capture
reg         ena_r = 0, uio_r = 0, stb_r = 0, we_r = 0;
reg  [15:0] din_r = 0, std_r = 0;
wire        wait_r, twait_r, blk_r, sync_r, dmal_r;
wire [15:0] dout_r, bus_r;
wire [47:0] rd_r;
paula_floppy R(.clk(clk), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .reset(reset), .ntsc(1'b0), .sof(1'b0), .enable(1'b1),
	.reg_address_in(drain_r ? DSKDATR : ra), .data_in(dbus), .data_out(bus_r), .dmal(dmal_r), .dmas(), ._step(_step),
	.direc(direc), ._sel(_sel), .side(side), ._motor(_motor), ._track0(), ._change(), ._ready(), ._wprot(), .index(),
	.blckint(blk_r), .syncint(sync_r), .wordsync(wsync), .IO_ENA(ena_r), .IO_STROBE(stb_r), .IO_WAIT(wait_r),
	.IO_DIN(din_r), .IO_DOUT(dout_r), .fdd_led(), .floppy_drives(drives), .floppy_zero_active(zact),
	.floppy_ext_drive(12'd0), .floppy_speed_allowed(1'b0), .floppy_speed(), .enable_mister_floppy(1'b0), .trackdisp(),
	.secdisp(), .floppy_fwr(), .floppy_frd(), .precomp(2'd0), .USER_IN(7'h7F), .USER_OUT(), .mister_floppy_status(),
	.drive_snd(), .IO_UIO(uio_r), .fdd_lw_wait(twait_r), .fdd_lw_we(we_r), .fdd_lw_std(std_r), .fdd_lw_rd(rd_r));

reg [15:0] dat [0:8191];               // the data words, the same for L and R
integer errors = 0, checks = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 16) $display("FAIL %s at %0t", s, $time);
end endtask
task automatic chk(input bit ok, input string s); begin
	checks = checks + 1;
	if (!ok) fail(s);
end endtask

// events counted per instance
integer nblk_l = 0, nblk_r = 0, nsync_l = 0, nsync_r = 0, nwr_l = 0, nwr_r = 0, npop_r = 0;
always @(posedge clk) if (clk7_en) begin
	if (blk_l) nblk_l = nblk_l + 1;
	if (blk_r) nblk_r = nblk_r + 1;
	if (sync_l) nsync_l = nsync_l + 1;
	if (sync_r) nsync_r = nsync_r + 1;
	if (L.paula_fifo_wr & ~L.fifo_full) nwr_l = nwr_l + 1;
	if (R.paula_fifo_wr & ~R.fifo_full) nwr_r = nwr_r + 1;
	if (R.paula_fifo_rd & ~R.fifo_empty) npop_r = npop_r + 1;
end
// R never sees a track word while its trk_wait is down, nor IO_WAIT late (the player's GAP - 3 rule)
// and IO_WAIT stands while paula samples the word (BUILD3.md 5: held while paula_floppy takes it)
integer early = 0;
always @(posedge clk) if (clk7_en && R.trk_stb && !twait_r) early = early + 1;
integer lowrun = 1000, wlat = 0, wlat_max = 0, strobes_in_wait = 0, nstb = 0, ndata = 0;
reg     wpend = 0;
always @(posedge clk) begin
	if (stb_r && uio_r && twait_r) strobes_in_wait = strobes_in_wait + 1;
	if ((stb_r && uio_r) || twait_r) lowrun = 0; else lowrun = lowrun + 1;
	if (stb_r && uio_r && nstb >= 2) begin wpend = 1; wlat = 0; ndata = ndata + 1; end
	else if (wpend) begin
		wlat = wlat + 1;
		if (twait_r) begin wpend = 0; if (wlat > wlat_max) wlat_max = wlat; end
		else if (wlat > GAP) wpend = 0;
	end
end

task automatic clk7(input integer n); begin repeat (4 * n) @(posedge clk); end endtask
task automatic amiga_wr(input [8:1] a, input [15:0] d); begin
	@(posedge clk); while (!clk7_en) @(posedge clk);
	#1 ra = a; dbus = d;
	@(posedge clk); while (!clk7_en) @(posedge clk);
	#1 ra = NOREG;
end endtask

// the link: one select-1 transaction, each word acknowledged when IO_WAIT falls; replies in rp
reg [15:0] rp [0:3];
task automatic link(input integer k, input integer n, input [15:0] w0, input [15:0] w1, input [15:0] w2,
                    input integer nd, input integer base);
	integer i; reg [15:0] w; begin
	@(negedge clk); if (k == 0) ena_l = 1; else ena_r = 1;
	repeat (3) @(negedge clk);
	for (i = 0; i < n + nd; i = i + 1) begin
		w = i == 0 ? w0 : i == 1 ? w1 : i == 2 ? w2 : dat[base + i - 3];
		if (k == 0) begin din_l = w; stb_l = 1; end else begin din_r = w; stb_r = 1; end
		@(negedge clk); stb_l = 0; stb_r = 0;
		@(negedge clk);
		while ((k == 0 ? wait_l : wait_r) === 1'b1) @(negedge clk);
		if (i < 4) rp[i] = k == 0 ? dout_l : dout_r;
		repeat (2) @(negedge clk);
	end
	ena_l = 0; ena_r = 0;
	repeat (4) @(negedge clk);
end endtask

// ring 1, select 0: the player's pacing (each strobe, then GAP cycles with IO_WAIT low)
task automatic rword(input [15:0] w); begin
	while (lowrun < GAP) @(negedge clk);
	din_r = w; stb_r = 1; nstb = nstb + 1;
	@(negedge clk); stb_r = 0;
end endtask
task automatic record(input [15:0] tag, input integer nd, input integer base); integer i; begin
	@(negedge clk); uio_r = 1; nstb = 0; repeat (2) @(negedge clk);
	rword(16'h0064); rword(tag);
	for (i = 0; i < nd; i = i + 1) rword(dat[base + i]);
	while (lowrun < GAP) @(negedge clk);
	uio_r = 0; repeat (3) @(negedge clk);
end endtask
task automatic store(input [15:0] w); begin
	@(negedge clk); std_r = w; we_r = 1; @(negedge clk); we_r = 0;
	clk7(3);
end endtask

// an act both ways: L's beat with the data, R's store, then its record tagged with R's DiskRequest
task automatic act(input integer nd, input integer base); begin
	link(0, 3, 16'h1001, 16'h0000, 16'h0000, nd, base);
	store(16'h1001);
	record(rd_r[15:0], nd, base);
end endtask

integer i, j, k, cnt0, wr0;

// the instances agree: FIFO pointers, every word written, DMA state, interrupts
task automatic same(input string what); integer a; reg ok; begin
	ok = L.db1.in_ptr === R.db1.in_ptr && L.db1.out_ptr === R.db1.out_ptr && L.dsklen === R.dsklen &&
	     L.dmaen === R.dmaen && L.dskstate === R.dskstate && L.trackrdok === R.trackrdok &&
	     nblk_l == nblk_r && nsync_l == nsync_r && nwr_l == nwr_r;
	for (a = 0; a < 2048; a = a + 1) if (L.db1.mem[a] !== R.db1.mem[a]) ok = 0;
	chk(ok, $sformatf("%s: L {in %0d out %0d len %h st %0d ok %0d wr %0d sync %0d blk %0d} R {in %0d out %0d len %h st %0d ok %0d wr %0d sync %0d blk %0d}",
		what, L.db1.in_ptr, L.db1.out_ptr, L.dsklen, L.dskstate, L.trackrdok, nwr_l, nsync_l, nblk_l,
		R.db1.in_ptr, R.db1.out_ptr, R.dsklen, R.dskstate, R.trackrdok, nwr_r, nsync_r, nblk_r));
end endtask
// R's mirrors equal what R's own link beat answers now (a poll interleaved with ring records)
task automatic mirror(input string what); reg [47:0] m; begin
	m = rd_r;
	link(1, 3, 16'h1001, 16'h0000, 16'h0000, 0, 0);
	chk(m === {rp[2], rp[1], rp[0]} && rd_r === m, $sformatf("%s: mirror {fifo %h sync %h req %h}, link {%h %h %h}",
		what, m[47:32], m[31:16], m[15:0], rp[2], rp[1], rp[0]));
end endtask
task automatic restart(input bit ws); begin
	reset = 1; wsync = ws; clk7(4); reset = 0; clk7(2);
	nblk_l = 0; nblk_r = 0; nsync_l = 0; nsync_r = 0; nwr_l = 0; nwr_r = 0; npop_r = 0;
	link(0, 1, 16'h1001, 0, 0, 0, 0);
	store(16'h1001);
	amiga_wr(DSKSYNC, 16'h4489);
end endtask
task automatic arm(input [15:0] len); begin amiga_wr(DSKLEN, len); amiga_wr(DSKLEN, len); end endtask
task automatic drain(input integer n); integer q; begin   // both FIFOs, n words each, in step
	for (q = 0; q < n; q = q + 1) begin
		@(posedge clk); while (!clk7_en) @(posedge clk);
		#1 drain_l = 1; drain_r = 1;
		@(posedge clk); while (!clk7_en) @(posedge clk);
		#1 drain_l = 0; drain_r = 0;
		clk7(1);
	end
end endtask

initial begin
	// registers with no reset (an FPGA powers them up at 0)
	for (i = 0; i < 4; i = i + 1) begin L.dsktrack[i] = 0; R.dsktrack[i] = 0; end
	L.step_ena_cnt = 0; R.step_ena_cnt = 0; L.vfloppy_settle_cnt = 0; R.vfloppy_settle_cnt = 0;
	for (i = 0; i < 8192; i = i + 1) dat[i] = $random(seed);
	dat[105] = 16'h4489;                                   // a sync word inside S2's record
	for (i = 0; i < 8192; i = i + 1) if (i != 105 && dat[i] == 16'h4489) dat[i] = 16'h1234;
	repeat (20) @(posedge clk);

	// S0: the standing store does what the link's word 0 does, and is the poll's DMA start
	restart(0);
	chk(R.disk_present === L.disk_present && R.disk_present === 4'b0001, "standing store sets present as the link's word");
	store(16'h1F35);
	chk(R.disk_fluxmode === 4'hF && R.disk_writable === 4'h3 && R.disk_present === 4'h5, "standing store's 12 bits");
	store(16'h2006);
	chk(R.disk_fluxdensitymode === 4'h6, "standing store 0x2xxx: flux density, as the link's word 0");
	store(16'h0000);
	chk(R.disk_fluxdensitymode === 4'h6 && R.disk_present === 4'h5, "standing store 0x0xxx changes no bit");
	restart(0);
	arm(16'h8000 | 16'd300);
	clk7(500);
	chk(R.dskstate == 2'b00 && rd_r[8] == 1'b0, "no store, no poll: DMA stays IDLE");
	store(16'h1001);
	chk(R.dskstate == 2'b10 && rd_r[8] == 1'b1, "the store started the DMA, the read request is up");
	link(0, 3, 16'h1001, 0, 0, 0, 0);
	mirror("S0 read request");
	same("S0");

	// S1: one word, no wordsync
	act(1, 0);
	same("S1 one word");
	chk(nwr_r == 1, $sformatf("S1: %0d FIFO writes", nwr_r));
	mirror("S1");

	// S2: 256 words, wordsync, the sync at word 5
	restart(1); arm(16'h8000 | 16'd3000);
	link(0, 3, 16'h1001, 0, 0, 0, 0); store(16'h1001);
	act(256, 100);
	same("S2 256 words, wordsync");
	chk(nsync_r == 1 && nwr_r == 250, $sformatf("S2: %0d syncs, %0d writes", nsync_r, nwr_r));
	mirror("S2");

	// S3: the length runs out mid-record; then the Amiga drains both, the DMA ends
	restart(0); arm(16'h8000 | 16'd20);
	link(0, 3, 16'h1001, 0, 0, 0, 0); store(16'h1001);
	act(256, 400);
	same("S3 length 20");
	chk(nwr_r == 20, $sformatf("S3: %0d writes", nwr_r));
	mirror("S3 lenzero");
	drain(20); clk7(8);
	same("S3 drained");
	chk(nblk_r == 1 && rd_r[8] == 0 && R.dskstate == 2'b00, "S3: DSKBLK once, the request dropped");
	mirror("S3 done");

	// S4, S5: a tag off the live status drops the record (another track; the read bit clear)
	restart(0); arm(16'h8000 | 16'd3000);
	link(0, 3, 16'h1001, 0, 0, 0, 0); store(16'h1001);
	wr0 = nwr_r;
	record(rd_r[15:0] ^ 16'h0001, 64, 800);
	record(rd_r[15:0] ^ 16'h0040, 64, 800);
	record(rd_r[15:0] & ~16'h0100, 64, 800);
	chk(nwr_r == wr0, $sformatf("S4/S5: a mismatched tag wrote %0d words", nwr_r - wr0));
	record(rd_r[15:0] ^ 16'hC000, 4, 800);                 // the drive bits are carried, not compared
	link(0, 3, 16'h1001, 0, 0, 4, 800);
	same("S4 drive bits not compared");
	mirror("S4");

	// S6: four acts of 250 words, a fifth crossing 1,024, then the request drops and Main's stale tag is dropped
	restart(0); arm(16'h8000 | 16'h3FFF);
	link(0, 3, 16'h1001, 0, 0, 0, 0); store(16'h1001);
	for (k = 0; k < 4; k = k + 1) begin act(250, 1000 + 250 * k); mirror($sformatf("S6 act %0d", k)); end
	act(256, 2000);
	same("S6 crossing 1024");
	chk(R.fifo_cnt == 12'd1256 && rd_r[8] == 1'b0, $sformatf("S6: count %0d, request %b", R.fifo_cnt, rd_r[8]));
	mirror("S6 full half");
	wr0 = nwr_r;
	record(rd_r[15:0] | 16'h0100, 256, 2300);
	chk(nwr_r == wr0, "S6: a record tagged with the dropped request wrote");
	// S7: overflow as on the link: a tag with the read bit clear matches now, the FIFO fills and drops the rest
	for (k = 0; k < 4; k = k + 1) begin
		link(0, 3, 16'h1001, 0, 0, 256, 3000 + 256 * k);
		store(16'h1001);
		record(rd_r[15:0], 256, 3000 + 256 * k);
	end
	same("S7 overflow");
	chk(R.fifo_cnt == 12'd2048 && R.fifo_full, $sformatf("S7: count %0d", R.fifo_cnt));
	mirror("S7");

	// S8: a write request: DiskFifo is the count; a track word never pops, the link's capture still does
	restart(0); arm(16'hC000 | 16'd64);
	link(0, 3, 16'h1001, 0, 0, 0, 0); store(16'h1001);
	for (k = 0; k < 10; k = k + 1) amiga_wr(DSKDAT, 16'hA000 + k);
	clk7(4);
	chk(rd_r[9] == 1'b1 && rd_r[47:32] == {1'b1, 3'b000, 12'd10}, $sformatf("S8: request %h fifo %h", rd_r[15:0], rd_r[47:32]));
	mirror("S8 write request");
	j = npop_r; cnt0 = R.fifo_cnt;
	record(rd_r[15:0], 16, 5000);
	chk(npop_r == j && R.fifo_cnt == cnt0, $sformatf("S8: track words popped %0d", npop_r - j));
	link(1, 3, 16'h1001, 0, 0, 2, 0);
	chk(npop_r == j + 2 && rp[3] === 16'hA000, $sformatf("S8: link capture popped %0d, first %h", npop_r - j, rp[3]));
	mirror("S8 after capture");
	// S8b: the same in flux mode, where paula writes every select-1 data word: a track word is still discarded
	restart(0); link(0, 1, 16'h1101, 0, 0, 0, 0); store(16'h1101);
	arm(16'hC000 | 16'd64);
	link(0, 3, 16'h1101, 0, 0, 0, 0); store(16'h1101);
	clk7(20);
	wr0 = nwr_r; j = npop_r;
	chk(R.virtualFloppyMode === 1'b1 && R.trackwr === 1'b1, "S8b: flux mode with a write request");
	record(rd_r[15:0], 16, 5100);
	chk(nwr_r == wr0, $sformatf("S8b: %0d track words written during a write request", nwr_r - wr0));
	store(16'h1001);

	// S10: a flux image's block with the head changed in its middle: the rest is the other side's, dropped (cd7b8c1)
	restart(0); link(0, 1, 16'h1101, 0, 0, 0, 0); store(16'h1101);
	clk7(20);
	chk(R.virtualFloppyMode === 1'b1 && L.virtualFloppyMode === 1'b1, "S10: flux mode");
	for (k = 0; k < 2; k = k + 1) begin
		cnt0 = nwr_r; wr0 = 0; j = nwr_l;
		fork
			begin if (k == 0) record(rd_r[15:0], 100, 5200); else link(0, 3, 16'h1101, 0, 0, 100, 5200); end
			begin
				for (i = 0; i < 5000 && (k == 0 ? nwr_r - cnt0 : nwr_l - j) < 40; i = i + 1) @(negedge clk);
				chk((k == 0 ? nwr_r - cnt0 : nwr_l - j) == 40, $sformatf("S10.%0d: the block's first words", k));
				side = ~side; clk7(3);
				wr0 = k == 0 ? nwr_r : nwr_l;
				chk((k == 0 ? R.fifo_cnt : L.fifo_cnt) == 0, $sformatf("S10.%0d: the FIFO holds the old side's words", k));
			end
		join
		chk((k == 0 ? nwr_r : nwr_l) == wr0, $sformatf("S10.%0d: %0d words of the old side written", k, (k == 0 ? nwr_r : nwr_l) - wr0));
		cnt0 = nwr_r;
		if (k == 0) begin record(rd_r[15:0], 10, 5400); chk(nwr_r == cnt0 + 10, $sformatf("S10: a block of the new side wrote %0d of 10", nwr_r - cnt0)); end
	end
	side = 1; store(16'h1001); link(0, 1, 16'h1001, 0, 0, 0, 0);

	// S9: the status across drive, head, track, sync, drives and zero-active
	restart(0);
	_sel = 4'b1101; clk7(4); mirror("S9 drive 1");
	_sel = 4'b1011; side = 0; clk7(4); mirror("S9 drive 2, head 1");
	direc = 0;
	for (k = 0; k < 5; k = k + 1) begin _step = 0; clk7(2); _step = 1; clk7(600); end
	direc = 1; _step = 0; clk7(2); _step = 1; clk7(600);
	mirror("S9 stepped");
	chk(rd_r[7:1] == 7'd4, $sformatf("S9: cylinder %0d after 5 in, 1 out", rd_r[7:1]));
	amiga_wr(DSKSYNC, 16'h5A5A); clk7(2); mirror("S9 DSKSYNC");
	zact = 1; drives = 2'd3; reset = 1; clk7(4); reset = 0; clk7(4); mirror("S9 drives 4, zero active");
	_sel = 4'b1110; side = 1; zact = 0; clk7(4);

	repeat (50) @(posedge clk);
	if (twait_r) fail("trk_wait left high");
	$display("minimig_fdd: GAP %0d: %0d checks, %0d track words, IO_WAIT within %0d cycles (allowed %0d), strobes while waiting %0d",
		GAP, checks, ndata, wlat_max, GAP - 3, strobes_in_wait);
	if (wlat_max > GAP - 3) fail("IO_WAIT later than GAP - 3");
	if (strobes_in_wait != 0) fail("a strobe while waiting");
	if (early != 0) fail($sformatf("IO_WAIT fell before paula took the word (%0d)", early));
	if (errors == 0) $display("PASS minimig_fdd"); else $display("FAILED minimig_fdd: %0d errors", errors);
	$finish;
end
initial begin #(64'd400_000_000); $display("FAILED minimig_fdd: timeout"); $finish; end
endmodule
