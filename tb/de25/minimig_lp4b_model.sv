// SPDX-License-Identifier: GPL-3.0-or-later
// DDRAM2 as the build makes it: the framework's ddr_ll (or ddr_axi4) in front of a model of the LPDDR4B controller, with
// ddr_lat_tb.sv's DRAM timing and, with STALL, random waits and the worst read/write order AXI allows (minimig_split.sh).
`timescale 1ns/1ps
module mm_lp4b #(
	parameter integer SEED = 1, STALL = 1, LL = 1, AP = 1, CHECK = 1,
	parameter real    KP = 3.75, TCK = 0.75, FIX = 14.0, PIPE = 97.0, BFIX = 80.0, CAL = 3000.0,
	parameter integer CYC = 11, RL = 28, BCYC = 6
)
(
	input         clk,
	output        busy,
	input   [7:0] bcnt,
	input  [28:0] addr,
	output [63:0] dout,
	output        dout_ready,
	input         rd,
	input  [63:0] din,
	input   [7:0] be,
	input         we
);
integer errors = 0, owed = 0, seed = SEED, ap_reads = 0, ar_cmds = 0, aw_cmds = 0, aw_two = 0;
reg [7:0] wleft = 0;
task automatic err(input string s); begin
	errors = errors + 1;
	if (errors <= 10) $display("FAIL LPDDR4B: %s at %0t", s, $time);
end endtask
function automatic integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

// the shell's side: the port clock never stops; the memory serves CAL ns after the start
reg fclk = 0, rst = 1, crst = 1;
always #(KP / 2) fclk = ~fclk;
initial begin repeat (12) @(posedge clk); crst <= 0; end
initial begin #(CAL) @(posedge fclk) rst <= 0; end
reg run = 0;
wire dv;                              // a register of the port: 0 from power-up on the board, X here before its reset
assign dout_ready = crst ? 1'b0 : dv;
always @(posedge fclk) run <= ~rst;

always @(posedge clk) if (!crst) begin
	if (rd & we) err("read and write together");
	if (^{rd, we, busy} === 1'bx) err("X on the port");
	owed = owed + ((rd & ~busy) ? bcnt : 0) - (dout_ready ? 1 : 0);
	if (owed < 0) err("a word nobody asked for");
	if (we & ~busy) wleft = (wleft != 0) ? wleft - 8'd1 : bcnt - 8'd1;
end

wire [39:0] awa, ara; wire [7:0] awl, arl, aru; wire awv, wv, wl, arv, rr;
reg awr = 0, wr = 0, arr = 0, bv = 0, rv = 0, rl = 0;
wire [255:0] wd; wire [31:0] ws; reg [255:0] rdt = 0; wire rerr, oob;
generate if (LL != 0) begin : g_ll
	ddr_ll #(.DDR_LO(32'h0), .DDR_HI(32'h4000_0000), .DDR_OFS(32'h0), .ID(5'd0), .MAXB(16), .AP1(AP)) b_ll
	(
		.c_clk(clk), .c_rst(crst), .c_req(1'b0), .c_address(addr), .c_burstcount(bcnt), .c_waitrequest(busy), .c_readdata(dout),
		.c_readdatavalid(dv), .c_read(rd), .c_writedata(din), .c_byteenable(be), .c_write(we),
		.clk(fclk), .rst(rst), .run(run), .idle(), .drained(), .oob_ev(oob), .rerr(rerr), .port_open(),
		.m_awid(), .m_awaddr(awa), .m_awlen(awl), .m_awuser(), .m_awvalid(awv), .m_awready(awr), .m_wdata(wd), .m_wstrb(ws), .m_wlast(wl),
		.m_wvalid(wv), .m_wready(wr), .m_bid(5'd0), .m_bresp(2'b00), .m_bvalid(bv), .m_bready(),
		.m_arid(), .m_araddr(ara), .m_arlen(arl), .m_aruser(aru), .m_arvalid(arv), .m_arready(arr),
		.m_rid(5'd0), .m_rdata(rdt), .m_rresp(2'b00), .m_rlast(rl), .m_rvalid(rv), .m_rready(rr)
	);
end
else begin : g_ax
	assign aru = 8'd0;
	ddr_axi4 #(.DDR_LO(32'd0), .DDR_HI(32'h4000_0000), .DDR_OFS(32'd0), .RD_OUT(4), .WR_OUT(4), .MAXB(16)) b_axi
	(
		.clk(fclk), .rst(rst), .run(run), .idle(), .drained(), .oob(oob), .rerr(rerr), .port_open(),
		.ram1_clk(clk), .rst_ram1(crst), .ram1_reset_req(1'b0), .ram1_address(addr), .ram1_burstcount(bcnt), .ram1_waitrequest(busy),
		.ram1_readdata(dout), .ram1_readdatavalid(dv), .ram1_read(rd), .ram1_writedata(din), .ram1_byteenable(be), .ram1_write(we),
		.ram2_clk(1'b0), .rst_ram2(1'b1), .ram2_reset_req(1'b0), .ram2_address(29'd0), .ram2_burstcount(8'd0), .ram2_waitrequest(),
		.ram2_readdata(), .ram2_readdatavalid(), .ram2_read(1'b0), .ram2_writedata(64'd0), .ram2_byteenable(8'd0), .ram2_write(1'b0),
		.vbuf_reset_req(1'b0), .vbuf_address(28'd0), .vbuf_burstcount(8'd0), .vbuf_waitrequest(), .vbuf_readdata(),
		.vbuf_readdatavalid(), .vbuf_read(1'b0), .vbuf_writedata(128'd0), .vbuf_byteenable(16'd0), .vbuf_write(1'b0),
		.m_awid(), .m_awaddr(awa), .m_awlen(awl), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(), .m_awprot(),
		.m_awqos(), .m_awuser(), .m_awregion(), .m_awvalid(awv), .m_awready(awr), .m_wdata(wd), .m_wstrb(ws), .m_wlast(wl), .m_wuser(),
		.m_wvalid(wv), .m_wready(wr), .m_bid(5'd0), .m_bresp(2'b00), .m_bvalid(bv), .m_bready(),
		.m_arid(), .m_araddr(ara), .m_arlen(arl), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(), .m_arprot(),
		.m_arqos(), .m_aruser(), .m_arregion(), .m_arvalid(arv), .m_arready(arr),
		.m_rid(5'd0), .m_rdata(rdt), .m_rresp(2'b00), .m_rlast(rl), .m_rvalid(rv), .m_rready(rr)
	);
end endgenerate

// ---- the bytes: 16K lines of 32 at addr[18:5], the rest of the address in a tag; a line never written reads a pattern
reg [255:0] mem [0:16383]; reg [20:0] tag [0:16383]; reg vld [0:16383];
integer i, k;
initial for (i = 0; i < 16384; i = i + 1) vld[i] = 0;
function automatic [255:0] getl(input [39:0] a);
	getl = (vld[a[18:5]] && tag[a[18:5]] == a[39:19]) ? mem[a[18:5]] : {8{a[31:0] ^ 32'h5A5A_0000}};
endfunction
task automatic putl(input [39:0] a, input [31:0] s, input [255:0] d); reg [255:0] x; integer j; begin
	if (CHECK != 0 && vld[a[18:5]] && tag[a[18:5]] != a[39:19]) err($sformatf("bench: line %h aliases", a));
	x = getl(a);
	for (j = 0; j < 32; j = j + 1) if (s[j]) x[j * 8 +: 8] = d[j * 8 +: 8];
	mem[a[18:5]] = x; tag[a[18:5]] = a[39:19]; vld[a[18:5]] = 1;
end endtask

// ---- the DRAM's time, as ddr_lat_tb.sv: 8 banks of 4 KiB rows, open page, per-bank refresh; ns
localparam real tRCD = 18.0, tRP = 18.0, tWR = 18.0, tRAS = 42.0, tREFI = 3904.0, tRFC = 90.0;
real bank_t [0:7]; real act_t [0:7]; reg [16:0] row [0:7]; reg open_ [0:7];
real bus_t = 0, ref_t = tREFI, t, d; integer rb = 0, b;
initial for (i = 0; i < 8; i = i + 1) begin bank_t[i] = 0; act_t[i] = 0; row[i] = 0; open_[i] = 0; end
task dram(input [39:0] a, input integer n, input isw, input ap, input real t0, output real first);
	begin
		while (ref_t < t0) begin
			rb = (rb + 1) % 8; if (bank_t[rb] < ref_t) bank_t[rb] = ref_t; bank_t[rb] = bank_t[rb] + tRFC; open_[rb] = 0; ref_t = ref_t + tREFI / 8.0;
		end
		b = a[14:12]; t = (t0 > bank_t[b]) ? t0 : bank_t[b];
		if (!open_[b] || row[b] != a[31:15]) begin
			if (open_[b]) begin if (t < act_t[b] + tRAS) t = act_t[b] + tRAS; t = t + tRP; end
			act_t[b] = t; t = t + tRCD; row[b] = a[31:15]; open_[b] = 1;
		end
		if (t < bus_t) t = bus_t;
		k = (n + a[5] + 1) / 2;
		bus_t = t + k * 8 * TCK;
		bank_t[b] = isw ? bus_t + RL * TCK + tWR : bus_t;
		if (ap) begin open_[b] = 0; bank_t[b] = ((bank_t[b] > act_t[b] + tRAS) ? bank_t[b] : act_t[b] + tRAS) + tRP; end
		first = t + RL * TCK + 2.5 + 8 * TCK;
	end
endtask

// ---- the port. A read's bytes are taken at its AR or at its R, a write's stored at its W or at its B (STALL: random),
// writes in their order (one AXI ID): one that waits for its B makes those behind it wait too
real rq_t [0:63]; reg [39:0] rq_a [0:63]; reg [8:0] rq_n [0:63]; reg rq_l [0:63]; reg [255:0] rq_d [0:1023];
integer rq_w = 0, rq_r = 0, rb_i = 0, wq_w = 0, wq_r = 0, w_i = 0, wb_w = 0, wb_r = 0, bq_w = 0, bq_r = 0;
reg [39:0] wq_a [0:63]; reg [8:0] wq_n [0:63]; reg wq_l [0:63]; reg [288:0] wb [0:63]; reg [288:0] wt;
real bq_t [0:63]; reg [39:0] bq_a [0:63]; reg [1:0] bq_l [0:63]; reg [287:0] bq_d [0:127];
always @(posedge fclk) if (!rst) begin
	if (oob) err("a command outside the port's window");
	if (rerr) err("the master reports a bus error");
	if (arv && arr) begin
		dram(ara, arl + 1, 1'b0, aru[0], $realtime + CYC * KP / 2 + (FIX + PIPE * TCK) / 2, d);
		if (STALL != 0) d = d + rnd(100);
		rq_t[rq_w % 64] = d + (FIX + PIPE * TCK) / 2 + CYC * KP / 2; rq_a[rq_w % 64] = ara; rq_n[rq_w % 64] = arl + 1;
		rq_l[rq_w % 64] = STALL != 0 && rnd(2) == 0;
		for (i = 0; i <= arl; i = i + 1) rq_d[(rq_w % 64) * 16 + i] = getl(ara + i * 32);
		if (arl > 15) err("a read of more than 16 beats");
		if (ara[11:5] + arl > 127) err("a read crosses 4 KiB");
		rq_w = rq_w + 1; ar_cmds = ar_cmds + 1; if (aru[0]) ap_reads = ap_reads + 1;
		if (LL != 0 && aru[0] !== (AP != 0 && arl == 0)) err("AxUSER[0] is not AP on a one-beat read");
	end
	if (awv && awr) begin
		wq_a[wq_w % 64] = awa; wq_n[wq_w % 64] = awl + 1; wq_l[wq_w % 64] = STALL != 0 && rnd(2) == 0; wq_w = wq_w + 1;
		aw_cmds = aw_cmds + 1; if (awl == 1) aw_two = aw_two + 1;
		if (awl > 1) err("a write of more than 2 beats");
	end
	if (wv && wr) begin wb[wb_w % 64] = {wl, ws, wd}; wb_w = wb_w + 1; end
	while (wb_r < wb_w && wq_r < wq_w) begin
		wt = wb[wb_r % 64]; wb_r = wb_r + 1;
		if (w_i == 0) for (i = bq_r; i < bq_w; i = i + 1) if (bq_l[i % 64] != 0) wq_l[wq_r % 64] = 1;
		if (wq_l[wq_r % 64]) bq_d[(bq_w % 64) * 2 + w_i] = wt[287:0];
		else putl(wq_a[wq_r % 64] + w_i * 32, wt[287:256], wt[255:0]);
		w_i = w_i + 1;
		if (wt[288] !== (w_i == wq_n[wq_r % 64])) err("WLAST");
		if (wt[288]) begin
			dram(wq_a[wq_r % 64], wq_n[wq_r % 64], 1'b1, 1'b0, $realtime + CYC * KP / 2, d);
			bq_t[bq_w % 64] = $realtime + BCYC * KP + BFIX + (STALL != 0 ? rnd(200) : 0);
			bq_a[bq_w % 64] = wq_a[wq_r % 64]; bq_l[bq_w % 64] = wq_l[wq_r % 64] ? w_i : 0;
			bq_w = bq_w + 1; w_i = 0; wq_r = wq_r + 1;
		end
	end
	bv <= 0;
	if (bq_r < bq_w) if (bq_t[bq_r % 64] <= $realtime) begin
		for (i = 0; i < bq_l[bq_r % 64]; i = i + 1) putl(bq_a[bq_r % 64] + i * 32, bq_d[(bq_r % 64) * 2 + i][287:256], bq_d[(bq_r % 64) * 2 + i][255:0]);
		bv <= 1; bq_r = bq_r + 1;
	end
	if (!rv || rr) begin
		rv <= 0;
		if (rq_r < rq_w) if (rq_t[rq_r % 64] + (rb_i / 2) * 8 * TCK <= $realtime + KP) begin
			rv <= 1; rl <= rb_i + 1 == rq_n[rq_r % 64];
			rdt <= rq_l[rq_r % 64] ? getl(rq_a[rq_r % 64] + rb_i * 32) : rq_d[(rq_r % 64) * 16 + rb_i];
			if (rb_i + 1 == rq_n[rq_r % 64]) begin rb_i = 0; rq_r = rq_r + 1; end else rb_i = rb_i + 1;
		end
	end
	arr <= rq_w - rq_r < 16 && (STALL == 0 || rnd(4) != 0);
	awr <= (wq_w - wq_r < 8) && (bus_t < $realtime + 400.0) && (STALL == 0 || rnd(4) != 0);
	wr  <= wb_w - wb_r < 32 && (STALL == 0 || rnd(4) != 0);
end
endmodule
