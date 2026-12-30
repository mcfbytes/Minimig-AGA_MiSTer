// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  disk_tb.sv -- the disk lane (docs/DE25-DISK.md): tb/de25/disk.sh builds and runs it
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

// The real master (patched), de25_disk and hps_io on an on-chip RAM model, with a host by the rules of
// docs/DE25-DISK.md, the link's host and a core. Every byte is a function of slot, LBA and place (pat).

`timescale 1ns/1ps
`default_nettype none

module disk_tb;

parameter integer VD    = 2;
parameter integer WIDE  = 0;
parameter integer BLKSZ = 1;
parameter integer HPS   = 15625;     // clk_sys's half period, ps
parameter integer DLY   = 2;         // the buffer's read delay in clocks, WGAP - 2 at most
parameter integer LAT   = 9;         // the RAM's answer in clk cycles; a random 0-3 is added
parameter integer SEED  = 1;
parameter integer PART  = 0;         // a share of a long arm. 1: cases 1-5; 2: 1, 7 and 6's first half; 3: 1 and 6's second;
                                     // 4: 1 and 8, with the events tier and a reader on consumer port 0; 5: 1-4 and 9; 6: 1 and 8h
parameter integer STOP  = 0;         // 1: end at the first failure (disk.sh F)

`ifdef MISTER_OCRAM_DISK_GAP
localparam integer GAP = `MISTER_OCRAM_DISK_GAP;
`else
localparam integer GAP = 4;
`endif
`ifdef MISTER_OCRAM_DISK_WGAP
localparam integer WGAP = `MISTER_OCRAM_DISK_WGAP;
`else
localparam integer WGAP = 8;
`endif
localparam integer AMAX = WIDE ? 8191 : 16383;
localparam integer S    = WIDE ? 2 : 4;            // strobes a word
localparam integer DWN  = WIDE ? 16 : 8;
localparam integer CX   = (BLKSZ > 5) ? 1 : 3;    // a block count within 16 KB

integer checks = 0, fails = 0, seed = SEED;
task fail(input string what); begin fails = fails + 1; $display("FAIL %s (t=%0t)", what, $time); if (STOP) $finish; end endtask
task check(input string what, input [31:0] got, input [31:0] exp);
	begin
		checks = checks + 1;
		if (got !== exp) begin
			fails = fails + 1;
			$display("FAIL %s: got %08h exp %08h (t=%0t)", what, got, exp, $time);
			if (STOP) $finish;
		end
	end
endtask
function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

reg clk = 1'b0, clk_sys = 1'b0, sys_on = 1'b1, clk_on = 1'b1;
always #5 if (clk_on) clk = ~clk;
always #(HPS / 1000.0) if (sys_on) clk_sys = ~clk_sys;

////////////////////////////////  the core  ////////////////////////////////

function [31:0] pat(input [3:0] s, input [31:0] l, input integer i);
	pat = {l[7:0] ^ {l[11:8], 4'h9}, s, i[11:8], i[7:0] ^ 8'h33, i[7:0]};
endfunction
function [DWN-1:0] lane(input [31:0] w, input integer n); lane = w >> (DWN * n); endfunction

reg   [VD-1:0] rd = 0, wr = 0;
reg     [31:0] lba_r [0:VD-1];
reg      [5:0] cnt_r [0:VD-1];
wire    [31:0] lba [VD];
wire     [5:0] cnt [VD];
wire [DWN-1:0] din [VD];
wire  [VD-1:0] ack;
wire [(WIDE ? 12 : 13):0] ba;
wire [DWN-1:0] bd;
wire           bw;
reg  [(WIDE ? 12 : 13):0] ba_d [0:31];
integer q;
always @(posedge clk_sys) begin ba_d[1] <= ba; for (q = 2; q < 32; q = q + 1) ba_d[q] <= ba_d[q-1]; end
genvar g;
generate
	for (g = 0; g < VD; g = g + 1) begin : slots
		assign lba[g] = lba_r[g];
		assign cnt[g] = cnt_r[g];
		// a write's buffer: the pattern of the LBA held at the acknowledge's rise, DLY clocks after the address
		reg [31:0] wl = 0;
		always @(posedge clk_sys) if (!ack[g]) wl <= lba_r[g];
		assign din[g] = lane(pat(g, wl, ba_d[DLY] / S), ba_d[DLY] % S);
	end
endgenerate

// the strobes as they come, and the rules of every clock
reg     [15:0] tr_a [0:65535];
reg     [15:0] tr_d [0:65535];
reg      [3:0] tr_s [0:65535];
integer        tr_n = 0, since = 99, ack_up = 0, ack_dn = 0, n_ack = 0, i_s;
reg   [VD-1:0] ack_d = 0;
reg            bw_d = 0;
reg            on_link = 0;           // the link strobes: its own spacing, no lead asked
reg     [15:0] ba_1 = 0, bd_1 = 0;
always @(posedge clk_sys) begin
	ack_d <= ack; bw_d <= bw; ba_1 <= ba; bd_1 <= bd;
	n_ack = 0;
	for (i_s = 0; i_s < VD; i_s = i_s + 1) if (ack[i_s] === 1'b1) n_ack = n_ack + 1;
	if (n_ack > 1 || ^ack === 1'bx) fail("more than one acknowledge, or X");
	if (|(ack & ~ack_d)) ack_up = ack_up + 1;
	if (|(ack_d & ~ack)) ack_dn = ack_dn + 1;
	since = since + 1;
	if (bw !== 1'b0) begin
		if (n_ack != 1) fail("a strobe without an acknowledge");
		if (bw_d) fail("a strobe of two clocks");
		if (!on_link) begin
			if (since < GAP) fail("two strobes closer than GAP");
			if (ba_1 !== ba || bd_1 !== bd) fail("address or data moved with the strobe");
		end
		for (i_s = 0; i_s < VD; i_s = i_s + 1) if (ack[i_s]) tr_s[tr_n] = i_s;
		tr_a[tr_n] = ba; tr_d[tr_n] = bd;
		tr_n = tr_n + 1;
		since = 0;
	end
	if (bw_d && !on_link && ba_1 !== ba) fail("the address moved in the clock after a strobe");
end

////////////////////////////////  the lane  ////////////////////////////////

reg     [31:0] gpo = 32'd0;
reg            hrst_n = 1'b0;
wire   [383:0] bus;
assign (weak0, weak1) bus[383:46] = 338'd0;
assign bus[45:38] = 8'd0;
reg            io_st = 0, io_en = 0;
reg     [15:0] io_di = 0;
assign bus[35:33] = {1'b0, io_en, io_st};
assign bus[31:16] = io_di;
wire    [35:0] ext;
assign ext[32] = 1'b0;
assign ext[15:0] = 16'd0;

hps_io #(.CONF_STR("DSK;;"), .WIDE(WIDE), .VDNUM(VD), .BLKSZ(BLKSZ)) dut_io
(
	.clk_sys(clk_sys), .HPS_BUS(bus), .EXT_BUS(ext),
	.sd_lba(lba), .sd_blk_cnt(cnt), .sd_rd(rd), .sd_wr(wr), .sd_ack(ack),
	.sd_buff_addr(ba), .sd_buff_dout(bd), .sd_buff_din(din), .sd_buff_wr(bw), .img_mounted(mnt)
);
wire [VD-1:0] mnt;
reg  [VD-1:0] mnt_d = 0;
integer       n_mnt = 0, n_mntack = 0;       // mount notices the core saw; those under the slot's own acknowledge
always @(posedge clk_sys) begin
	mnt_d <= mnt;
	if (|(mnt & ~mnt_d)) begin n_mnt = n_mnt + 1; if (|(mnt & ack)) n_mntack = n_mntack + 1; end
end

initial dut_io.uio_block.b_wr = 3'd0;  // as the FPGA powers up; upstream's text gives it no initial value

wire        s_live, s_tick, evt_stop, dk_rest, dk_fault, dk_mid, dk_bound, dk_req, dk_we, dk_grant, dk_done, c_ok;
wire [15:0] dk_off, dk_etail, dk_ehead;
wire [31:0] dk_wdata, dk_hdr, dk_wd, c_rdata;
wire        dk_post, dk_wv, dk_start, dk_wtake, dk_pub;
wire        awvalid, wvalid, bready, arvalid, rready;
wire [31:0] awaddr, wdata, araddr;
reg         awready = 0, bvalid = 0, arready = 0, rvalid = 0;
reg   [1:0] bresp = 0, rresp = 0;
reg  [31:0] rdata = 0;

hps_ocram_master master
(
	.clk(clk), .hps_rst_n(hrst_n), .gp_out(gpo),
	.c0_req(m_req), .c0_grant(m_grant), .c0_done(m_done), .c0_we(1'b0), .c0_off(16'h0018), .c0_wdata(32'd0), .c0_ok(c_ok), .c0_rdata(c_rdata),
	.s_live(s_live), .s_tick(s_tick), .c0_rest(1'b1), .c0_fault(1'b0), .c0_mid(1'b0), .c0_open(1'b0),
	.osd_rows(16'd0), .osd_deepest(16'd0), .evt_stop(evt_stop), .c0_sfault(1'b0), .c0_smid(1'b0), .c0_sbind(3'd0),
	.c0_wide(1'b0), .rq_post(1'b0), .rq_lba(32'd0), .c0_mfault(1'b0), .c0_mmid(1'b0), .m_post(1'b0), .m_write(1'b0),
	.m_arg(8'd0), .m_len(11'd0), .m_lba(32'd0), .m_wv(1'b0), .m_wd(32'd0), .f_tail(16'd0), .c0_ffault(1'b0),
	.c0_fmid(1'b0), .e_ask(e_ask), .e_v(e_v), .e_d({2'd3, 8'd0, 16'd0, e_n}), .p_post(1'b0), .p_arg(8'd0), .p_n(11'd0), .p_wv(1'b0), .p_wd(32'd0),
	.dk_rest(dk_rest), .dk_fault(dk_fault), .dk_mid(dk_mid), .dk_bound(dk_bound), .dk_req(dk_req), .dk_we(dk_we),
	.dk_off(dk_off), .dk_wdata(dk_wdata), .dk_grant(dk_grant), .dk_done(dk_done), .dk_post(dk_post), .dk_hdr(dk_hdr),
	.dk_wv(dk_wv), .dk_wd(dk_wd), .dk_start(dk_start), .dk_wtake(dk_wtake), .dk_pub(dk_pub), .dk_etail(dk_etail),
	.dk_ehead(dk_ehead),
	.awaddr(awaddr), .awvalid(awvalid), .awready(awready), .wdata(wdata), .wvalid(wvalid), .wready(awready),
	.bid(8'd0), .bresp(bresp), .bvalid(bvalid), .bready(bready), .araddr(araddr), .arvalid(arvalid),
	.arready(arready), .rid(8'd0), .rdata(rdata), .rresp(rresp), .rlast(1'b1), .rvalid(rvalid), .rready(rready)
);

de25_disk lane_u
(
	.clk(clk), .s_live(s_live), .s_tick(s_tick), .evt_stop(evt_stop), .c_bound(dk_bound), .c_rest(dk_rest),
	.c_fault(dk_fault), .c_mid(dk_mid), .c_req(dk_req), .c_we(dk_we), .c_off(dk_off), .c_wdata(dk_wdata),
	.c_grant(dk_grant), .c_done(dk_done), .c_ok(c_ok), .c_rdata(c_rdata), .r_post(dk_post), .r_hdr(dk_hdr),
	.r_wv(dk_wv), .r_wd(dk_wd), .r_start(dk_start), .r_wtake(dk_wtake), .r_pub(dk_pub), .e_tail(dk_etail),
	.e_head_nx(dk_ehead), .gp_view(gpo[31]), .gp_run(gpo[28]), .clk_sys(clk_sys), .f_lane(bus[218:132]),
	.t_lane(bus[131:95])
);

// an events tier that always has one more RUMBLE, 20 us after it is asked, and a walker that always wants one more word
wire        e_ask, m_grant, m_done;
reg         e_on = 0, e_v = 0, e_p = 0, m_on = 0, m_req = 0, m_busy = 0;
reg  [15:0] e_n = 0;
integer     e_t = 0, m_n = 0, m_w = 0, m_max = 0;
always @(posedge clk) begin
	e_v <= 0; e_t <= e_t + 1;
	if (e_ask) begin e_p <= 1; e_t <= 0; end
	else if (e_p && e_on && e_t > 2000) begin e_v <= 1; e_n <= e_n + 1; e_p <= 0; end
	m_w <= m_w + 1;
	if (m_grant) m_req <= 0;
	if (m_done) begin m_busy <= 0; m_n = m_n + 1; if (m_w > m_max) m_max = m_w; end
	else if (m_on && !m_busy) begin m_busy <= 1; m_req <= 1; m_w <= 0; end
end

// the longest time under an acknowledge in which neither index the host can see moved (C_IDX[3], C_IDX[4])
time        g_t = 0, g_max = 0;
reg  [31:0] g_ix = 0;
always @(posedge clk) begin
	if (ack === 0 || g_ix !== {mem[39][15:0], mem[40][15:0]}) begin g_ix <= {mem[39][15:0], mem[40][15:0]}; g_t = $time; end
	else if ($time - g_t > g_max) g_max = $time - g_t;
end

// a crossing launched while busy loses its word: docs/DE25-DISK.md says it cannot be
always @(posedge clk) if (lane_u.x_word.s_go && lane_u.x_word.s_busy) fail("x_word launched while busy");
always @(posedge clk_sys) begin
	if (lane_u.x_ans.s_go && lane_u.x_ans.s_busy) fail("x_ans launched while busy");
	if (lane_u.x_req.s_go && lane_u.x_req.s_busy) fail("x_req launched while busy");
end

// the on-chip RAM: 64 KB, one transaction at a time. err_n > 0: that many answers in a row are SLVERR
reg  [31:0] mem [0:16383];
reg   [1:0] as = 0;
reg  [13:0] ao = 0;
reg  [31:0] ad = 0;
integer     ac = 0, err_n = 0, err_at = -1;
always @(posedge clk) begin
	awready <= 0; arready <= 0;
	case (as)
	0: if (arvalid) begin
			arready <= 1; ao <= araddr[15:2]; ac <= LAT + rnd(4); as <= 1;
			if (araddr[31:16] != 0 || araddr[15:2] >= 'h3C00) fail("a read outside the mailbox");
		end
		else if (awvalid && wvalid) begin
			awready <= 1; ao <= awaddr[15:2]; ad <= wdata; ac <= LAT + rnd(4); as <= 2;
			if (awaddr[31:16] != 0 || !(awaddr[15:0] >= 16'h0080 && awaddr[15:0] < 16'h0100) &&
			    !(awaddr[15:0] >= 16'h4000 && awaddr[15:0] < 16'h6000)) fail("a store outside the fabric's words");
		end
	1: if (rvalid) begin if (rready) begin rvalid <= 0; as <= 0; end end
		else if (ac > 0) ac <= ac - 1;
		else begin
			rvalid <= 1; rdata <= mem[ao]; rresp <= 0;
			if (err_n > 0 && (err_at < 0 || ao == err_at)) begin rresp <= 2; rdata <= 32'hDEAD0000; err_n = err_n - 1; end
		end
	2: if (bvalid) begin if (bready) begin bvalid <= 0; as <= 0; end end
		else if (ac > 0) ac <= ac - 1;
		else begin
			bvalid <= 1; bresp <= 0;
			if (err_n > 0 && (err_at < 0 ? ao != M_CIDX3 : ao == err_at)) begin bresp <= 2; err_n = err_n - 1; end
			else mem[ao] <= ad;
		end
	default: as <= 0;
	endcase
end

////////////////////////////////  the host  ////////////////////////////////

localparam integer M_HSEC = 3, M_HIDX3 = 7, M_HIDX4 = 8, M_CHELLO = 32, M_CCAPS = 34, M_CSTATE = 35,
                   M_CIDX3 = 39, M_CIDX4 = 40, M_CBIND = 41, M_CRING4 = 48;
reg         host_on = 0;             // the host answers by itself
reg         h_stop = 0;              // it leaves the record in hand, as a host that died
integer     h_wait = 0;              // ns before an answer
integer     h_seg = 512;             // the largest DSEG
integer     h_len = 0;               // an answer's words, 0: as asked
integer     h_twait = 0;             // ns from a record read to its tail store
reg         h_hold = 0;              // it reads a DREQ and answers nothing
integer     n_ev = 0;                // the RUMBLE records it read
reg         h_hoard = 0;             // it keeps the tails of a write's segments to itself
reg  [15:0] h_skip = 0;              // the slots it has no answer for
reg  [15:0] et = 0, h4 = 0;          // its EVT tail and ring 4 head
reg   [3:0] d_tag = 0;               // the last DREQ
reg  [15:0] d_st = 0;
reg  [31:0] d_lba = 0;
integer     n_dreq = 0, n_skip = 0, n_wdone = 0, wn = 0;
reg   [3:0] w_tag = 0;
reg  [31:0] wbuf [0:8191];
time        t_wtail = 0;             // the store of the tail past a write's last segment

function integer words_of(input [15:0] st);
	begin words_of = (st[14:9] + 1) << (st[8:6] + 5); if (words_of > 4096) words_of = 4096; end
endfunction
task put4(input [31:0] w); begin mem['h1C00 + (h4 & 8191)] = w; h4 = h4 + 1; end endtask
task pub4; mem[M_HIDX4] = h4; endtask
task seg(input last, input [3:0] tag, input [3:0] s, input [31:0] l, input integer from, input integer n);
	integer i;
	begin
		put4({8'h12, last, 3'd0, tag, n[15:0]});
		for (i = 0; i < n; i = i + 1) put4(pat(s, l, from + i));
		pub4;
	end
endtask
function newer(input integer dummy);     // a DREQ waits behind the record in hand
	newer = mem[M_CIDX3][15:0] !== et && mem['h1000 + (et & 2047)][31:24] == 8'h2B;
endfunction
task h_answer;
	integer at, n, tot;
	begin
		tot = (h_len != 0) ? h_len : words_of(d_st);
		at = 0;
		while (at < tot && !newer(0) && s_live && !h_stop) begin
			n = (at == 0 && h_seg > 128) ? 128 : h_seg;
			if (n > tot - at) n = tot - at;
			seg(at + n == tot, d_tag, d_st[5:2], d_lba, at, n);
			at = at + n;
			#(rnd(3000));
		end
	end
endtask
task h_record;
	reg [31:0] h;
	integer    i;
	begin
		h = mem['h1000 + (et & 2047)];
		if (h[31:24] == 8'h2B) begin
			check("DREQ's length", h[15:0], 2);
			d_tag = h[19:16]; d_st = mem['h1000 + ((et + 1) & 2047)][15:0]; d_lba = mem['h1000 + ((et + 2) & 2047)];
			n_dreq = n_dreq + 1;
			et = et + 3; mem[M_HIDX3] = et;
			#(h_wait);
			if (newer(0) || !s_live || h_stop || h_hold) ;
			else if (h_skip[d_st[5:2]]) begin n_skip = n_skip + 1; put4({8'h13, 4'd0, d_tag, 16'd0}); pub4; end
			else if (d_st[1:0] == 2'b10) begin wn = 0; w_tag = d_tag; put4({8'h14, 4'd0, d_tag, 16'd0}); pub4; end
			else h_answer;
		end
		else if (h[31:24] == 8'h2C) begin
			if (h[19:16] !== w_tag) fail("a DWSEG with a tag the host did not take");
			if (h[15:0] > 128 || (h[23] && h[15:0] == 0)) fail("a DWSEG's length");
			for (i = 0; i < h[15:0]; i = i + 1) begin wbuf[wn] = mem['h1000 + ((et + 1 + i) & 2047)]; wn = wn + 1; end
			#(h_twait);
			et = et + h[15:0] + 1;
			if (h[23]) t_wtail = $time;
			if (!h_stop && !h_hoard) mem[M_HIDX3] = et;
			if (h[23]) begin
				check("a write's length", wn, words_of(d_st));
				for (i = 0; i < wn; i = i + 1)
					if (wbuf[i] !== pat(d_st[5:2], d_lba, i)) begin
						check("a write's word", wbuf[i], pat(d_st[5:2], d_lba, i)); i = wn;
					end
				checks = checks + 1;
				n_wdone = n_wdone + 1;
			end
		end
		else if ((PART == 4 || PART == 6) && h[31:24] == 8'h2A) begin
			n_ev = n_ev + 1;
			check("a RUMBLE, none lost", {h[15:0], mem['h1000 + ((et + 1) & 2047)][15:0]}, {16'd1, n_ev[15:0]});
			et = et + 2; mem[M_HIDX3] = et;
		end
		else begin fail("an unknown record on the EVT ring"); host_on = 0; end
	end
endtask
always @(negedge clk) if (host_on && s_live && mem[M_CIDX3][15:0] !== et) h_record;

task hello(input [15:0] nonce);
	integer i;
	begin
		host_on = 0; h_stop = 1;
		gpo = 32'h8000_0000; #8000;
		for (i = 0; i < 64; i = i + 1) mem[i] = 0;
		et = 0; h4 = 0; #100;
		gpo = 32'h9000_0000;
		for (i = 0; i < 4000 && mem[M_CHELLO] !== 32'h4F43_0000; i = i + 1) #10;
		mem[0] = {16'h4F43, nonce};
		for (i = 0; i < 100000 && mem[M_CHELLO] !== {16'h4F43, nonce}; i = i + 1) #10;
		check("the hello's echo", mem[M_CHELLO], {16'h4F43, nonce});
		h_stop = 0;
	end
endtask
task dobind(input on);
	integer i;
	begin
		mem[M_HSEC] = on ? 8 : 0;
		for (i = 0; i < 400000 && mem[M_CBIND][3] !== on; i = i + 1) #10;
		check("C_BIND bit 3", mem[M_CBIND] & ~32'h100, on ? 8 : 0);
	end
endtask

////////////////////////////////  the link  ////////////////////////////////

task word(input [15:0] w, output [15:0] r);
	begin
		@(negedge clk_sys); io_di = w; io_st = 1;
		@(negedge clk_sys); io_st = 0;
		repeat (DLY + 4) @(negedge clk_sys); r = bus[15:0];
	end
endtask
task ltx(input on); begin @(negedge clk_sys); io_en = on; repeat (4) @(negedge clk_sys); end endtask
reg  [15:0] l_st, l_r;
reg  [31:0] l_lba;
task sdstat;
	begin
		ltx(1); word(16'h0016, l_st); word(0, l_r); word(0, l_r); l_lba[15:0] = l_r; word(0, l_r); l_lba[31:16] = l_r;
		ltx(0);
	end
endtask
// one GET_SDSTAT and the block it shows, as Main serves it
task lserve(output integer op);
	integer i, n;
	reg [31:0] w;
	begin
		on_link = 1;
		sdstat;
		op = l_st[1:0];
		n = ((h_len != 0) ? h_len : words_of(l_st)) * S;
		if (op != 0) begin
			ltx(1);
			word((op == 2 ? 16'h0018 : 16'h0017) | {4'd0, l_st[5:2], 8'd0}, l_r);
			for (i = 0; i < n; i = i + 1) begin
				w = pat(l_st[5:2], l_lba, i / S);
				word(op == 2 ? 16'd0 : lane(w, i % S), l_r);
				if (op == 2 && l_r[DWN-1:0] !== lane(w, i % S)) begin
					check("a write's word over the link", l_r[DWN-1:0], lane(w, i % S)); i = n;
				end
			end
			ltx(0);
		end
		repeat (4) @(negedge clk_sys);
		on_link = 0;
	end
endtask

// a mount notice as Main sends it: the size, then the slot; size 0 is an eject
task mount(input integer s, input [15:0] size);
	begin
		ltx(1); word(16'h001D, l_r); word(size, l_r); word(0, l_r); word(0, l_r); word(0, l_r); ltx(0);
		ltx(1); word(16'h001C, l_r); word(16'd1 << s, l_r); ltx(0);
	end
endtask

////////////////////////////////  the cases  ///////////////////////////////

// the strobes of one read, first to last, as hps_io makes them
task trace(input string what, input [3:0] s, input [31:0] l, input integer words);
	integer i, bad;
	begin
		check({what, ": strobes"}, tr_n, words * S);
		bad = 0;
		for (i = 0; i < tr_n && !bad; i = i + 1)
			if (tr_s[i] !== s || tr_a[i] !== ((i > AMAX) ? AMAX : i) || tr_d[i] !== lane(pat(s, l, i / S), i % S)) begin
				bad = 1;
				$display("   strobe %0d: slot %0d address %0h data %0h, not %0h", i, tr_s[i], tr_a[i], tr_d[i],
				         lane(pat(s, l, i / S), i % S));
			end
		check({what, ": every strobe"}, bad, 0);
	end
endtask
task ask(input integer s, input op, input [31:0] l, input integer c);     // op 1 writes
	begin @(negedge clk_sys); lba_r[s] = l; cnt_r[s] = c; if (op) wr[s] = 1; else rd[s] = 1; end
endtask
task unask(input integer s); begin rd[s] = 0; wr[s] = 0; end endtask
task until_up(input integer s, output integer ok);
	begin ok = 0; for (tmo = 0; tmo < 400000 && !ok; tmo = tmo + 1) begin @(negedge clk_sys); ok = ack[s] === 1'b1; end end
endtask
task until_dn(input integer s, output integer ok);
	begin ok = 0; for (tmo = 0; tmo < 2000000 && !ok; tmo = tmo + 1) begin @(negedge clk_sys); ok = ack[s] === 1'b0; end end
endtask
reg [15:0] h4s;
reg auto = 0;                        // the core drops slot 0's request at the acknowledge's fall
always @(negedge clk_sys) if (auto && ack_d[0] && !ack[0]) begin rd[0] = 0; wr[0] = 0; end
integer tmo, ok, op, i, j, k, n, n0, w0, a0, q0;
time    t0;
// a whole request; late: the clocks after the acknowledge's fall at which the core drops it, -1: at its rise
task whole(input string what, input integer s, input wrq, input [31:0] l, input integer c, input integer late);
	begin
		tr_n = 0; a0 = ack_up; w0 = n_wdone; n0 = n_dreq; t0 = $time;
		ask(s, wrq, l, c);
		until_up(s, ok); check({what, ": acknowledged"}, ok, 1);
		if (late < 0) unask(s);
		until_dn(s, ok); check({what, ": ended"}, ok, 1);
		if (wrq) begin
			check({what, ": the host has it"}, n_wdone - w0, 1);
			check({what, ": the acknowledge fell after the host's tail"}, $time > t_wtail && t_wtail > t0, 1);
		end
		else trace(what, s, l, (h_len != 0) ? h_len : ((c + 1) << (BLKSZ + 5)));
		$display("   %s: %0d ns", what, $time - t0);
		if (late > 0) repeat (late) @(negedge clk_sys);
		unask(s);
		repeat (300) @(negedge clk_sys);
		check({what, ": served once"}, ack_up - a0, 1);
		check({what, ": asked once"}, n_dreq - n0, 1);
	end
endtask

initial begin
	for (i = 0; i < VD; i = i + 1) begin lba_r[i] = 0; cnt_r[i] = 0; end
	for (i = 0; i < 16384; i = i + 1) mem[i] = $random(seed);
	#200 hrst_n = 1;

	$display("-- 1: the hello's words; unbound, the link serves");
	hello(1);
	check("C_CAPS bits 13 and 4", mem[M_CCAPS] & 32'h2010, 32'h2010);
	check("C_RING[4]", mem[M_CRING4], 32'h38341C00);
	tr_n = 0; ask(VD - 1, 0, 32'h0001_0203, 0);
	if (PART == 5) begin
		sdstat; check("no link block arms: a request is not shown", l_st, 0);
		ltx(1); word(16'h0017 | ((VD - 1) << 8), l_r); word(16'h1234, l_r); check("and 0x17 raises nothing", ack, 0); ltx(0);
		check("C_CAPS bit 16", mem[M_CCAPS][16], 1); unask(VD - 1);
	end
	else begin lserve(op); unask(VD - 1); end
	if (PART != 5) check("the link shows the read", op, 1);
	if (PART != 5) trace("a read over the link", VD - 1, 32'h0001_0203, 1 << (BLKSZ + 5));

	if (PART < 2 || PART == 5) begin
	$display("-- 2: reads and writes of every size, early and late drops");
	dobind(1); host_on = 1;
	sdstat; check("bound: the link shows none", l_st[1:0], 0);
	for (i = 0; i < 5; i = i + 1) begin
		n = (i == 0) ? 0 : (i == 1) ? 1 : (i == 2) ? 30 : (i == 3) ? 31 : 63;
		if ((n + 1) << (BLKSZ + 7) <= 16384) begin
			h_seg = (i & 1) ? 128 : 512; h_twait = (i & 1) ? 3000 : 0;
			whole($sformatf("read %0d", n + 1), i % VD, 0, 32'h100 + i, n, (i & 1) ? 100 : -1);
			whole($sformatf("write %0d", n + 1), i % VD, 1, 32'h8000_0100 + i, n, (i & 1) ? 100 : -1);
		end
	end
	h_twait = 0;
	h_len = 588; whole("one 2,352-byte transfer, count 0", 0, 0, 32'h77, 0, -1);
	h_len = 3672; h_seg = 512; whole("14,688 bytes, count 5", 0, 0, 32'h78, 5, -1);
	h_len = 4096; whole("16,384 bytes", 0, 0, 32'h79, 0, -1);
	h_len = 0; h_wait = 200000; whole("a host 200 us late", 0, 0, 32'h7A, 0, -1); h_wait = 0;
	// 8,192 bytes are 16 segments and the ring holds 15: a host that keeps their tails stops the write
	h_hoard = 1; w0 = n_wdone; a0 = ack_up;
	ask(0, 1, 32'h180, (64 >> BLKSZ) - 1); until_up(0, ok); unask(0);
	for (tmo = 0; tmo < 4000000 && wn !== 1920; tmo = tmo + 1) @(negedge clk_sys);
	repeat (3 * 128 * S * WGAP + 20000) @(negedge clk_sys);
	check("the tails kept: 15 segments and no more", wn, 1920);
	check("the tails kept: the acknowledge stays up, no end", {ack[0] === 1'b1, n_wdone === w0}, 2'b11);
	h_hoard = 0; mem[M_HIDX3] = et;
	until_dn(0, ok); check("the tail stored: the write ends", ok, 1);
	check("the tail stored: the host has it once", {n_wdone - w0 == 1, ack_up - a0 == 1}, 2'b11);
	repeat (300) @(negedge clk_sys);

	$display("-- 3: every slot at once; slots without an answer hold nobody up");
	a0 = ack_up;
	for (i = 0; i < VD; i = i + 1) ask(i, i & 1, 32'h200 + i, 0);
	for (tmo = 0; tmo < 2000000 && (rd | wr) != 0; tmo = tmo + 1) begin
		@(negedge clk_sys);
		for (i = 0; i < VD; i = i + 1) if (ack[i]) unask(i);
	end
	repeat (400) @(negedge clk_sys); wait (ack == 0);
	check("every slot served once", ack_up - a0, VD);
	if (VD > 1) begin
		h_skip = 16'hFFFE; n_skip = 0;
		for (i = 1; i < VD; i = i + 1) ask(i, i & 1, 32'h300 + i, 0);
		for (j = 0; j < 4; j = j + 1) begin
			tr_n = 0; a0 = ack_up;
			ask(0, 0, 32'h310 + j, 0); until_up(0, ok); unask(0); check("slot 0 beside empty slots", ok, 1);
			until_dn(0, ok);
			trace("slot 0 beside empty slots", 0, 32'h310 + j, 1 << (BLKSZ + 5));
			check("no other slot acknowledged", ack_up - a0, 1);
		end
		n = n_skip; repeat (66000) @(negedge clk_sys);
		check("the empty slots are asked again, once in 65,536 clocks", n_skip - n >= VD - 1 && n_skip - n <= 2 * VD, 1);
		h_skip = 0;
		for (i = 1; i < VD; i = i + 1) begin until_up(i, ok); check("then answered", ok, 1); unask(i); until_dn(i, ok); end
	end

	$display("-- 4: an LBA that moves after the request, and requests withdrawn");
	i = 0;
	for (j = 0; j < 126; j = j + ((SEED & 1) ? 7 : 11)) for (k = 0; k < 2; k = k + 1) begin
		repeat (140) @(negedge clk_sys);               // past the slot's hold: a request is then posted at about clock 70
		h_wait = 20 * j; tr_n = 0; w0 = n_wdone; h4s = h4; n0 = n_dreq;
		ask(0, k, 32'h400, 0); repeat (j) @(negedge clk_sys);
		if (h4 === h4s) begin                          // the host has not answered yet
			lba_r[0] = 32'h500 + j; until_up(0, ok); unask(0); until_dn(0, ok);
			if (k) begin check("a moved write", n_wdone - w0, 1); check("its LBA", d_lba, 32'h500 + j); end
			else trace("a moved read", 0, 32'h500 + j, 1 << (BLKSZ + 5));
			if (n_dreq - n0 == 2) i = i + 1;
		end
		else begin until_up(0, ok); unask(0); until_dn(0, ok); end
	end
	check("some requests moved after their DREQ was out", i > 1, 1);
	h_wait = 0;
	// answers to 20 withdrawn requests lie in the ring before the one that counts is answered
	host_on = 0; tr_n = 0;
	for (j = 0; j < 20; j = j + 1) begin
		ask(0, 0, 32'h600 + j, 0);
		for (tmo = 0; tmo < 200000 && mem[M_CIDX3][15:0] === et; tmo = tmo + 1) #10;
		d_tag = mem['h1000 + (et & 2047)][19:16];
		if (j < 19) begin
			unask(0); repeat (8) @(negedge clk_sys);
			seg(1, d_tag, 0, 32'h600 + j, 0, 32);
		end
		et = et + 3; mem[M_HIDX3] = et; n_dreq = n_dreq + 1;
	end
	seg(0, d_tag + 4'd1, 0, 32'hBAD, 0, 32);           // a tag of the future, a kind and an arg nobody knows
	put4({8'h55, 8'd0, 16'd3}); put4(1); put4(2); put4(3); put4({8'h12, 4'h9, d_tag, 16'd1}); put4(9); pub4;
	#20000 check("none of them reached the core", tr_n, 0);
	seg(1, d_tag, 0, 32'h600 + 19, 0, 1 << (BLKSZ + 5));
	until_up(0, ok); unask(0); until_dn(0, ok);
	trace("the one that counts", 0, 32'h600 + 19, 1 << (BLKSZ + 5));
	host_on = 1;
	end

	if (PART < 2) begin
	$display("-- 5: bind and unbind at any moment");
	auto = 1;
	for (j = 0; j < 12; j = j + 1) begin
		tr_n = 0; a0 = ack_up; w0 = n_wdone;
		ask(0, j & 1, 32'h700 + j, CX); h_wait = rnd(3000);
		#(rnd(40000)); dobind(0);
		if (ack_up == a0) begin
			host_on = 0; lserve(op); host_on = 1;
			check("the link shows it after the unbind", op, (j & 1) ? 2 : 1);
		end
		else begin wait (ack == 0); if (j & 1) check("a write under the unbind", n_wdone - w0, 1); end
		unask(0);
		if (!(j & 1)) trace("a read across an unbind", 0, 32'h700 + j, (CX + 1) << (BLKSZ + 5));
		check("served once", ack_up - a0, 1);
		repeat (200) @(negedge clk_sys);
		dobind(1);
	end
	h_wait = 0;
	end

	if (PART != 1 && PART < 4) begin
	if (PART != 0) begin dobind(1); host_on = 1; auto = 1; end
	$display("-- 6: the session dies in a transfer; the link finishes it");
	for (j = (PART == 3) ? 20 : 0; j < ((PART == 2) ? 20 : 40); j = j + 1) begin
		tr_n = 0; a0 = ack_up; i = ack_dn; w0 = n_wdone;
		h_seg = 32 + rnd(100);
		ask(0, j & 1, 32'h800 + j, 1);
		until_up(0, ok); if (j & 2) unask(0);
		lba_r[0] = 32'hFFFF;                              // a core may move it now
		#(rnd((2 << (BLKSZ + 5)) * S * GAP * (HPS / 1000) * 2));
		if (ack[0]) begin
			case (j % 5)
				0: gpo[28] = 0;                             // RUN
				1: gpo = 0;                                 // the ID view
				2: mem[0] = 0;                              // the hello withdrawn
				3: begin host_on = 0; h_stop = 1; mem[M_HIDX3] = et + 16'h4000; end   // the EVT ring's fault
				4: begin if (!(j & 1)) begin host_on = 0; h_stop = 1; end mem[M_HIDX4] = h4 + 16'h4000; end   // ring 4's
			endcase
			#((j % 5) < 2 ? 1000 : 200000);
			// the lane reads ring 4's bad head once it has played what the ring holds, which may be the whole answer
			if ((j % 5) == 4 && !(j & 1)) begin
				for (tmo = 0; tmo < 400000 && ack[0] && !mem[M_CSTATE][12]; tmo = tmo + 1) #10;
				check("ring 4's bad head is seen, or the read ended first", tmo < 400000, 1);
				#2000;
			end
			if (ack[0] && !((j % 5) == 4 && (j & 1))) begin
				host_on = 0;
				check("the acknowledge has not fallen", ack_dn - i, 0);
				lserve(op);
				check("the link shows the cut request", {l_lba[15:0], l_st}, {16'h800 + j[15:0],
				      1'b1, 6'd1, BLKSZ[2:0], 4'd0, (j & 1) ? 2'b10 : 2'b01});
			end
			else if ((j % 5) == 4 && (j & 1)) begin until_dn(0, ok); check("a write goes on without ring 4", ok, 1); end
		end
		until_dn(0, ok); unask(0);
		if (!(j & 1)) trace("a read cut and finished", 0, 32'h800 + j, 2 << (BLKSZ + 5));
		check("one acknowledge for it", ack_up - a0, 1);
		hello(16'h100 + j); dobind(1); host_on = 1;
	end
	h_seg = 512;
	end

	if (PART == 0 || PART == 2) begin
	$display("-- 7: a mount ends a cut transfer; clk_sys stopped; bus errors");
	ask(0, 1, 32'h900, CX); until_up(0, ok); unask(0); #3000 gpo[28] = 0; #5000;
	check("cut", ack[0], 1);
	ltx(1); word(16'h001C, l_r); word(16'h0001, l_r); ltx(0);
	check("the mount ends it", ack[0], 0);
	sdstat; check("and nothing is shown", l_st[1:0], 0);
	hello(16'h200); dobind(1);
	// ring 4's fault with half of an answer in it: the read is cut, whatever the lane's speed
	tr_n = 0; a0 = ack_up; i = ack_dn;
	ask(0, 0, 32'h908, CX);
	for (tmo = 0; tmo < 200000 && mem[M_CIDX3][15:0] === et; tmo = tmo + 1) #10;
	seg(0, mem['h1000 + (et & 2047)][19:16], 0, 32'h908, 0, (CX + 1) << (BLKSZ + 4));
	until_up(0, ok); check("ring 4's fault: the answer has begun", ok, 1); unask(0);
	mem[M_HIDX4] = h4 + 16'h4000;                      // only now: the lane has read the good head
	for (tmo = 0; tmo < 400000 && !mem[M_CSTATE][12]; tmo = tmo + 1) #10;
	#2000 check("ring 4's fault cuts the read under its acknowledge", {ack[0] === 1'b1, ack_dn === i}, 2'b11);
	lserve(op); check("the link shows the read", {l_lba, op[1:0]}, {32'h908, 2'd1});
	until_dn(0, ok); trace("a read cut by ring 4's fault", 0, 32'h908, (CX + 1) << (BLKSZ + 5));
	check("one acknowledge for the read", ack_up - a0, 1);
	hello(16'h202); dobind(1); host_on = 1;
	// a new host after one that died in a transfer (docs, "Cut transfers"): the link's round first, then the mount, then the bind
	for (j = 0; j < 2; j = j + 1) begin
		tr_n = 0; a0 = ack_up; i = ack_dn;
		ask(0, j & 1, 32'h930 + j, CX); until_up(0, ok); unask(0); #3000 gpo[28] = 0; #5000;
		hello(16'h210 + j);
		check("the cut outlives the hello", {ack[0] === 1'b1, ack_dn === i}, 2'b11);
		mem[M_HSEC] = 8; #200000 check("no bind over a cut transfer", mem[M_CBIND][3], 0);
		mem[M_HSEC] = 0; #100000 lserve(op);
		check("the new host is shown it", op, j ? 2 : 1);
		until_dn(0, ok); check("and ends it", ok, 1);
		if (j == 0) trace("a read finished by a new host", 0, 32'h930, (CX + 1) << (BLKSZ + 5));
		check("one acknowledge across the two hosts", ack_up - a0, 1);
		ltx(1); word(16'h001C, l_r); word(16'h0001, l_r); ltx(0);
		dobind(1); host_on = 1;
	end
	ask(0, 0, 32'h905, CX); tr_n = 0; a0 = ack_up; until_up(0, ok); unask(0);
	#3000 clk_on = 0; #1000 gpo[28] = 0; #2000;       // the mailbox's clock dies, then the host ends the run
	host_on = 0; h_stop = 1;
	lserve(op); check("the link shows it without clk", op, 1);
	until_dn(0, ok); trace("a read finished without clk", 0, 32'h905, (CX + 1) << (BLKSZ + 5));
	check("one acknowledge", ack_up - a0, 1);
	clk_on = 1;
	hello(16'h201); dobind(1); host_on = 1;
	ask(0, 0, 32'h910, CX); tr_n = 0; until_up(0, ok); unask(0);
	#4000 sys_on = 0; #300000 sys_on = 1;
	until_dn(0, ok); trace("clk_sys stopped for 300 us", 0, 32'h910, (CX + 1) << (BLKSZ + 5));
	err_at = M_CIDX3; err_n = 1; tr_n = 0; a0 = ack_up; n0 = n_dreq;
	ask(0, 0, 32'h915, 0); until_up(0, ok); unask(0); until_dn(0, ok); err_at = -1;
	trace("the DREQ's head store failed", 0, 32'h915, 1 << (BLKSZ + 5));
	repeat (300) @(negedge clk_sys);
	check("it is posted twice, served once", {n_dreq - n0 == 2, ack_up - a0 == 1}, 2'b11);
	err_n = 7; whole("seven errors in a row", 0, 0, 32'h920, 1, -1);
	err_n = 5; whole("errors in a write", 0, 1, 32'h921, 1, -1);
	if (BLKSZ <= 2) begin
		h4s = h4; w0 = n_wdone; a0 = ack_up;
		ask(0, 1, 32'h922, 0);
		for (tmo = 0; tmo < 200000 && h4 === h4s; tmo = tmo + 1) #10;
		err_at = M_CIDX3; err_n = 1;
		until_up(0, ok); unask(0); until_dn(0, ok); err_at = -1;
		check("a write whose last head store failed ends", ok, 1);
		check("its error was taken", err_n, 0);
		check("the host has it once", {n_wdone - w0 == 1, ack_up - a0 == 1}, 2'b11);
	end
	host_on = 0; err_at = M_HIDX4; err_n = 100; #400000 err_n = 0; err_at = -1;
	check("C_STATE bit 12 after eight", mem[M_CSTATE][12], 1);
	check("and the slots go back to the link", mem[M_CBIND][3], 0);
	end

	if (PART == 4) begin
	mem[1] = 32'h100; dobind(1); host_on = 1; e_on = 1;
	n = CX + 1; i = n << (BLKSZ + 5);                  // a request's words
	$display("-- 8a: a mount and an eject on a bound slot with nothing open");
	for (j = 0; j < 4; j = j + 1) begin
		n0 = n_dreq; k = n_mnt; a0 = ack_up;
		mount(0, (j & 1) ? 0 : 16'h1000);
		repeat (300) @(negedge clk_sys);
		check("8a: the core has the notice, no request, no acknowledge", {n_mnt - k == 1, n_dreq == n0, ack_up == a0}, 3'b111);
		check("8a: the bind stands", mem[M_CBIND][3], 1);
		whole("8a: a read after it", 0, 0, 32'hA00 + j, CX, -1);
		whole("8a: a write after it", 0, 1, 32'hA10 + j, CX, -1);
	end
	$display("-- 8b: a mount on slot 0 while slot 1 has a transfer open");
	op = 0;
	for (j = 0; j < 12; j = j + 1) begin
		repeat (300) @(negedge clk_sys);
		tr_n = 0; a0 = ack_up; w0 = n_wdone; n0 = n_dreq; k = n_mnt;
		ask(1, j & 1, 32'hB00 + j, CX); until_up(1, ok); unask(1);
		#(rnd(i * S * ((j & 1) ? WGAP : GAP) * 2 * (HPS / 1000)));
		if (ack[1]) op = op + 1;
		mount(0, 16'h2000);
		until_dn(1, ok); check("8b: it ends", ok, 1);
		if (j & 1) check("8b: the write is whole", n_wdone - w0, 1); else trace("8b: the read", 1, 32'hB00 + j, i);
		repeat (200) @(negedge clk_sys);
		check("8b: one DREQ, one acknowledge, one notice", {n_dreq - n0 == 1, ack_up - a0 == 1, n_mnt - k == 1}, 3'b111);
	end
	check("8b: most notices fell into the transfer", op >= 6, 1);
	$display("-- 8c: a mount on a slot whose DREQ is posted and unanswered");
	h_hold = 1;
	for (j = 0; j < 6; j = j + 1) begin
		repeat (300) @(negedge clk_sys);
		tr_n = 0; a0 = ack_up; w0 = n_wdone; n0 = n_dreq; h_hold = 1;
		ask(0, j & 1, 32'hC00 + j, CX);
		for (tmo = 0; tmo < 200000 && n_dreq == n0; tmo = tmo + 1) #10;
		h4s = d_tag;
		mount(0, 16'h3000);
		if (j >= 4) begin unask(0); @(negedge clk_sys); if (j & 1) wr[0] = 1; else rd[0] = 1; end   // the core drops it for one clock
		repeat (3000) @(negedge clk_sys);
		check("8c: it stands, or is asked again under a new tag", {n_dreq - n0, 28'd0, d_tag},
		      {(j >= 4) ? 32'd2 : 32'd1, 28'd0, h4s[3:0] + ((j >= 4) ? 4'd1 : 4'd0)});
		check("8c: no acknowledge yet", ack_up - a0, 0);
		if (j >= 4) begin
			if (j & 1) begin put4({8'h14, 4'd0, h4s[3:0], 16'd0}); pub4; end else seg(1, h4s[3:0], 0, 32'hBAD, 0, 32);
			repeat (1000) @(negedge clk_sys);
			check("8c: the old tag's answer is refused", ack_up - a0, 0);
		end
		h_hold = 0;
		if (j & 1) begin wn = 0; w_tag = d_tag; put4({8'h14, 4'd0, d_tag, 16'd0}); pub4; end else h_answer;
		until_up(0, ok); unask(0); until_dn(0, ok);
		if (j & 1) check("8c: the write, once", n_wdone - w0, 1); else trace("8c: the read", 0, 32'hC00 + j, i);
	end
	repeat (300) @(negedge clk_sys);
	h_skip = 1; k = n_skip; ask(0, 0, 32'hC20, 0);
	for (tmo = 0; tmo < 200000 && n_skip == k; tmo = tmo + 1) #10;
	#3000 mount(0, 16'h3000); h_skip = 0; t0 = $time; tr_n = 0;
	until_up(0, ok); unask(0); until_dn(0, ok);
	trace("8c: skipped before the mount, asked again after it", 0, 32'hC20, 1 << (BLKSZ + 5));
	$display("   asked again %0d ns after the notice", $time - t0);
	$display("-- 8d: a mount as soon as the host has stored an answer's last word, or a write's last tail");
	for (j = 0; j < 4; j = j + 1) begin
		repeat (300) @(negedge clk_sys);
		tr_n = 0; a0 = ack_up; w0 = n_wdone; k = n_mntack; h4s = h4;
		ask(0, j & 1, 32'hD00 + j, CX); until_up(0, ok); unask(0);
		if (j & 1) wait (n_wdone != w0); else while (mem[M_HIDX4][15:0] - h4s < i || h4 !== mem[M_HIDX4][15:0]) #10;
		t0 = $time; check("8d: the acknowledge is still up", ack[0], 1);
		if (j < 2) begin mount(0, 16'h4000); check("8d: the notice came under it", n_mntack - k, 1); end
		if (!(j & 1)) begin
			while (mem[M_CIDX4][15:0] !== h4) #10;
			$display("   8d: C_IDX[4] at the head %0d ns after the last store", $time - t0); t0 = $time;
		end
		until_dn(0, ok); $display("   8d: %s: the acknowledge fell %0d ns later", (j & 1) ? "write" : "read", $time - t0);
		check("8d: within 100 us", $time - t0 < 100000, 1);
		if (j & 1) check("8d: the write, once", n_wdone - w0, 1); else trace("8d: the read", 0, 32'hD00 + j, i);
		check("8d: one acknowledge", ack_up - a0, 1);
	end
	$display("-- 8e: a write withdrawn before its DTAKE: no record tells the host");
	repeat (300) @(negedge clk_sys);
	h_hold = 1; n0 = n_dreq; a0 = ack_up; ask(0, 1, 32'hE00, CX);
	for (tmo = 0; tmo < 200000 && n_dreq == n0; tmo = tmo + 1) #10;
	unask(0); repeat (8) @(negedge clk_sys);
	wn = 0; w_tag = d_tag; put4({8'h14, 4'd0, d_tag, 16'd0}); pub4;
	#2000000 check("8e: the DTAKE is read past", mem[M_CIDX4][15:0], h4);
	check("8e: no acknowledge, no DWSEG, no DREQ in 2 ms", {ack_up == a0, wn == 0, n_dreq - n0 == 1}, 3'b111);
	h_hold = 0; whole("8e: the next request", 1, 0, 32'hE01, 0, -1);
	$display("-- 8f: a request that stands unanswered");
	m_on = 1; #50000 m_n = 0; m_max = 0; k = n_ev; #1000000 op = m_n; q0 = n_ev - k;
	$display("   nothing asked: %0d walker reads, longest %0d clk, %0d events in 1 ms", m_n, m_max, q0);
	h_hold = 1; n0 = n_dreq; a0 = ack_up; ask(0, 0, 32'hF00, CX); ask(1, 1, 32'hF01, CX);
	#50000 for (j = 0; j < 8; j = j + 1) begin
		m_n = 0; m_max = 0; k = n_ev; #1000000;
		if (j == 0) $display("   one stands: %0d walker reads, longest %0d clk, %0d events in 1 ms", m_n, m_max, n_ev - k);
		check("8f: the events go on", (n_ev - k) * 10 >= q0 * 9, 1);
		check("8f: the walker keeps eight tenths of its reads", m_n * 10 >= op * 8, 1);
	end
	check("8f: asked once, no acknowledge, the other slot not asked", {n_dreq - n0 == 1, ack_up == a0, d_st[5:2] == 0 || d_st[5:2] == 1}, 3'b111);
	h_hold = 0; w0 = n_wdone; j = d_st[5:2]; tr_n = 0; m_n = 0; m_max = 0; t0 = $time;
	if (j == 0) h_answer; else begin wn = 0; w_tag = d_tag; put4({8'h14, 4'd0, d_tag, 16'd0}); pub4; end
	until_up(j, ok); unask(j); until_dn(j, ok); check("8f: then served", ok, 1);
	$display("   in the %s: %0d walker reads in %0d ns, longest %0d clk", j ? "write" : "read", m_n, $time - t0, m_max);
	m_n = 0; m_max = 0; t0 = $time;
	until_up(1 - j, ok); unask(1 - j); until_dn(1 - j, ok); check("8f: the other slot after it", ok, 1);
	$display("   in the %s: %0d walker reads in %0d ns, longest %0d clk", j ? "read" : "write", m_n, $time - t0, m_max);
	trace("8f: the read", 0, 32'hF00, i); check("8f: the write", n_wdone - w0, 1);
	end

	if (PART == 4 && VD > 1) begin
	$display("-- 8g: the design's order: slot 0's request is skipped, slot 1 has a transfer open, then slot 0's notice");
	m_on = 0;
	for (j = 0; j < 8; j = j + 1) begin
		repeat (300) @(negedge clk_sys);
		h_skip = 1; k = n_skip; w0 = n_wdone; q0 = n_mnt;
		ask(0, j[1], 32'h1000 + j, 0);
		for (tmo = 0; tmo < 200000 && n_skip == k; tmo = tmo + 1) #10;
		tr_n = 0; a0 = ack_up;
		ask(1, j & 1, 32'h1100 + j, CX); until_up(1, ok); unask(1);
		#(rnd(i * S * ((j & 1) ? WGAP : GAP) * (HPS / 1000)));
		check("8g: slot 1 is open, slot 0 is not", {ack[1], ack[0]}, 2'b10);
		mount(0, 16'h6000); until_dn(1, ok);
		check("8g: one acknowledge, one notice", {ack_up - a0 == 1, n_mnt - q0 == 1}, 2'b11);
		if (j & 1) check("8g: slot 1's write", n_wdone - w0, 1); else trace("8g: slot 1's read", 1, 32'h1100 + j, i);
		w0 = n_wdone; tr_n = 0; h_skip = 0;
		until_up(0, ok); check("8g: slot 0 is asked again after it", ok, 1); unask(0); until_dn(0, ok);
		if (j & 2) check("8g: slot 0's write, once", n_wdone - w0, 1);
		else trace("8g: slot 0's read", 0, 32'h1000 + j, 1 << (BLKSZ + 5));
	end
	end

	if (PART == 4 || PART == 6) begin
	if (PART == 6) begin mem[1] = 32'h100; dobind(1); host_on = 1; e_on = 1; end
	$display("-- 8h: the longest time without a step of either index, the walker busy");
	e_on = 0; m_on = 1; h_seg = 512; i = 2048 * S; repeat (300) @(negedge clk_sys);
	for (j = 0; j < 2; j = j + 1) begin
		tr_n = 0; w0 = n_wdone; ask(0, j, 32'h1200, (64 >> BLKSZ) - 1); until_up(0, ok); unask(0); g_max = 0; until_dn(0, ok);
		t0 = (j ? 128 * WGAP : 512 * GAP) * S * (HPS / 500) + (j ? 128 : 512) * 1000 + 50000;
		$display("   8h: 8,192 bytes %s: %0d ns, %0d allowed", j ? "written" : "read", g_max, t0);
		check("8h: a segment's time at most", g_max < t0, 1);
		if (j) check("8h: the write", n_wdone - w0, 1); else trace("8h: the read", 0, 32'h1200, 2048);
		repeat (300) @(negedge clk_sys);
	end
	end

	if (PART == 5) begin
	$display("-- 9: no link block arms: a cut transfer ends with a mount alone");
	for (j = 0; j < 2; j = j + 1) begin
		repeat (300) @(negedge clk_sys);
		a0 = ack_up; i = ack_dn;
		ask(0, j, 32'h950 + j, CX); until_up(0, ok); unask(0); #3000 gpo[28] = 0; #5000;
		sdstat; check("9: GET_SDSTAT shows nothing, a cut request neither", l_st, 0);
		ltx(1); word(j ? 16'h0018 : 16'h0017, l_r); for (k = 0; k < 32; k = k + 1) word(0, l_r); ltx(0);
		#20000 check("9: 0x17 and 0x18 do not end it", {ack[0] === 1'b1, ack_dn === i}, 2'b11);
		hello(16'h300 + j); mem[M_HSEC] = 8; #200000 check("9: no bind over it", mem[M_CBIND][3], 0);
		mount(0, 16'h5000); #5000 check("9: the mount ends it", {ack[0] === 1'b0, ack_dn - i == 1}, 2'b11);
		dobind(1); host_on = 1;
		whole("9: a read in the new session", 0, 0, 32'h960 + j, CX, -1);
		whole("9: a write in the new session", 0, 1, 32'h970 + j, CX, -1);
	end
	end

	$display("%s: %0d checks, %0d failures", fails ? "FAILED" : "PASSED", checks, fails);
	$finish;
end

initial begin #2000000000 fail("the bench did not end"); $display("FAILED: a hang"); $finish; end

endmodule

`default_nettype wire
