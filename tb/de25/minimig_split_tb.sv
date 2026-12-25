// SPDX-License-Identifier: GPL-3.0-or-later
// rtl/ddram_ctrl.v with MISTER_DE25_DDRAM2: the window on DDRAM at WBASE, fast RAM on DDRAM2, the A2065 port, quiesces
// with and without the reset that follows, the FB_BASE translation (tb/de25/minimig_split.sh, de25/ROUTEA-NOTES.md).
// Chip DMA to fast RAM, 32-bit CPU writes, a clock stopped while drained; with _DDRAM2_LL, DDRAM2 is the real ddr_ll.
`timescale 1ns/1ps
`include "de25/rtl/minimig_ddr_map.vh"
module minimig_split_tb;
parameter integer OPS = 60000;
parameter integer SEED = 1;
parameter integer BUSYW = 0;   // the least number of words that must come while BUSY is high
localparam [28:0] WLO = `MM_DDR_WIN_LO, WHI = `MM_DDR_WIN_LO + `MM_DDR_WIN_WORDS, WB = `MM_DDR_WIN_WBASE;

integer seed = SEED;
reg clk = 0;
// a region switch stops this clock low while ddr_idle holds, and starts it at the other region's period
reg  clk_stop = 0;
real hp = 4.405;
always #(hp) if (!clk_stop || clk) clk = ~clk;
reg reset_n = 0, quiesce = 0, a_hold = 0, shell_rst = 0, lose = 0;

// the CPU side
reg  [28:1] cpuAddr = 0;
reg         cpuCS = 0, cpuL = 0, cpuU = 0;
reg   [1:0] cpustate = 1;
reg  [15:0] cpuWR = 0, cpuWR_lo = 0;
reg         cpuL1 = 0;
// chip DMA (Akiko, CDTV)
reg  [28:1] dmaAddr = 0;
reg         dmaCS = 0, dmaWE = 0, dmaL = 0, dmaU = 0;
reg  [15:0] dmaWR = 0;
wire [15:0] cpuRD, cpuRD_hi, dmaRD;
wire        ramready, ramready_l, dmaACK, ddr_idle, bar_ack;
// the A2065 port
reg  [28:0] m2_a = 0;
reg   [7:0] m2_bc = 1, m2_be = 8'hFF;
reg         m2_rd = 0, m2_we = 0;
reg  [63:0] m2_wd = 0;
wire [63:0] m2_q;
wire        m2_rv, m2_wait;
// the two ports
wire        a_busy, a_rdy, a_rd, a_we, b_busy, b_rdy, b_rd, b_we, a_clk, b_clk;
wire  [7:0] a_bc, a_be, b_bc, b_be;
wire [28:0] a_addr, b_addr;
wire [63:0] a_q, a_d, b_q, b_d;

ddram_ctrl dut(.sysclk(clk), .reset_n(reset_n), .cache_rst(reset_n), .cache_inhibit(1'b0), .cpu_cache_ctrl(4'b0001),
	.dcache_sw_en(1'b1),
	.DDRAM_CLK(a_clk), .DDRAM_BUSY(a_busy), .DDRAM_BURSTCNT(a_bc), .DDRAM_ADDR(a_addr), .DDRAM_DOUT(a_q),
	.DDRAM_DOUT_READY(a_rdy), .DDRAM_RD(a_rd), .DDRAM_DIN(a_d), .DDRAM_BE(a_be), .DDRAM_WE(a_we),
	.quiesce(quiesce), .ddr_idle(ddr_idle), .port_rst(shell_rst),
	.DDRAM2_CLK(b_clk), .DDRAM2_BUSY(b_busy), .DDRAM2_BURSTCNT(b_bc), .DDRAM2_ADDR(b_addr), .DDRAM2_DOUT(b_q),
	.DDRAM2_DOUT_READY(b_rdy), .DDRAM2_RD(b_rd), .DDRAM2_DIN(b_d), .DDRAM2_BE(b_be), .DDRAM2_WE(b_we),
	.mem2_address(m2_a), .mem2_burstcount(m2_bc), .mem2_read(m2_rd), .mem2_readdata(m2_q),
	.mem2_readdatavalid(m2_rv), .mem2_writedata(m2_wd), .mem2_byteenable(m2_be), .mem2_write(m2_we),
	.mem2_waitrequest(m2_wait), .blt_barrier_req(1'b0), .blt_barrier_ack(bar_ack),
	.cpuAddr(cpuAddr), .cpuCS(cpuCS), .cpustate(cpustate), .cpuL(cpuL), .cpuU(cpuU), .cpuWR(cpuWR), .cpuRD(cpuRD),
	.ramshared(1'b0), .cpuLong(1'b0), .ramready(ramready), .cpuLong1(cpuL1), .cpuWR_lo(cpuWR_lo), .cpuRD_hi(cpuRD_hi),
	.ramready_l(ramready_l), .dmaAddr(dmaAddr), .dmaCS(dmaCS), .dmaWE(dmaWE), .dmaL(dmaL), .dmaU(dmaU), .dmaWR(dmaWR),
	.dmaRD(dmaRD), .dmaACK(dmaACK));

mm_ddr_model #(.NAME("DDRAM"), .LO(WB), .HI(WB + `MM_DDR_WIN_WORDS), .SEED(SEED + 10)) ma(.clk(clk), .busy(a_busy),
	.bcnt(a_bc), .addr(a_addr), .dout(a_q), .dout_ready(a_rdy), .rd(a_rd), .din(a_d), .be(a_be), .we(a_we), .hold(a_hold), .lose(lose));
`ifdef MISTER_DE25_DDRAM2_LL
`ifdef MISTER_DE25_DDRAM2_AP
mm_lp4b #(.SEED(SEED + 20), .AP(1)) mb(
`else
mm_lp4b #(.SEED(SEED + 20), .AP(0)) mb(
`endif
	.clk(clk), .busy(b_busy), .bcnt(b_bc), .addr(b_addr), .dout(b_q), .dout_ready(b_rdy), .rd(b_rd), .din(b_d), .be(b_be), .we(b_we));
`else
mm_ddr_model #(.NAME("DDRAM2"), .SEED(SEED + 20), .BUSY_PCT(15)) mb(.clk(clk), .busy(b_busy), .bcnt(b_bc),
	.addr(b_addr), .dout(b_q), .dout_ready(b_rdy), .rd(b_rd), .din(b_d), .be(b_be), .we(b_we), .hold(1'b0), .lose(lose));
`endif

integer errors = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s at %0t", s, $time);
end endtask

// DDRAM2 never sees a window address; both clocks are sysclk
integer b_cmds = 0, a_cmds = 0, b_page = 0, b_brdy = 0;
always @(posedge clk) begin
	if ((b_rd | b_we) & ~b_busy) begin
		b_cmds = b_cmds + 1;
		if (b_bc > 2 || (b_we && b_bc != 1)) fail($sformatf("DDRAM2 burst of %0d", b_bc));
		if (b_rd && b_addr[8:0] + b_bc > 512) b_page = b_page + 1;
		if (b_addr >= WLO && b_addr < WHI) fail($sformatf("window address %h on DDRAM2", b_addr));
		if ((b_addr < WLO && b_addr + b_bc > WLO) || (b_addr < WHI && b_addr + b_bc > WHI))
			fail($sformatf("DDRAM2 burst %h x%0d crosses a window edge", b_addr, b_bc));
	end
	if (b_rdy & b_busy) b_brdy = b_brdy + 1;          // a word handed over while BUSY is high
	if ((a_rd | a_we) & ~a_busy) a_cmds = a_cmds + 1;
end
initial #1 if (a_clk !== clk || b_clk !== clk) fail("DDRAM_CLK / DDRAM2_CLK not sysclk");

// quiesce: once ddr_idle, nothing owed, nothing half-written, no command on either port until quiesce drops
integer idle_cmds = 0, quiesces = 0, idle_wait = 0, idle_max = 0;
reg     idle_seen = 0;
always @(posedge clk) begin
	if (!quiesce) idle_seen <= 0;
	else if (ddr_idle) idle_seen <= 1;
	if (quiesce && (ddr_idle || idle_seen) && (((a_rd | a_we) & ~a_busy) | ((b_rd | b_we) & ~b_busy))) idle_cmds = idle_cmds + 1;
	if (quiesce && ddr_idle && (ma.owed != 0 || mb.owed != 0 || ma.wleft != 0 || mb.wleft != 0))
		fail($sformatf("ddr_idle with words owed (%0d/%0d) or a write burst open", ma.owed, mb.owed));
end

// shadows: the CPU's regions (window rows 0-1, fast RAM low and high) and the A2065 port's (window row 2)
reg [15:0] sh [0:131071];
reg        sv [0:131071];
reg [63:0] sh2 [0:8191];
reg        sv2 [0:8191];
integer i;
initial begin
	for (i = 0; i < 131072; i = i + 1) sv[i] = 0;
	for (i = 0; i < 8192; i = i + 1) sv2[i] = 0;
end
// 256 words per region, every window edge from both sides: 0 window bottom, 1 fast (32 words across each
// of eight 4 KiB page edges), 2 fast high, 3 below the window, 4 window top, 5 above the window, 6 chip DMA's own (the CPU only reads it)
function [28:1] caddr(input [2:0] r, input [7:0] k, input [1:0] sub);
	reg [28:0] w;
	begin
		case (r)
			0: w = WLO + k;  1: w = 29'h0500_01F0 + {k[7:5], 4'd0, k[4:0]};  2: w = 29'h07F0_4000 + k;
			3: w = WLO - 29'd256 + k;  4: w = WHI - 29'd256 + k;  6: w = 29'h0500_2000 + k;  default: w = WHI + k;
		endcase
		caddr = {w[25:0], sub};
	end
endfunction
reg [15:0] shd [0:1023];
reg        svd [0:1023];
initial for (i = 0; i < 1024; i = i + 1) svd[i] = 0;
// when each was last written (a reset may lose a write still queued)
time st [0:8191], st2 [0:8191], std [0:1023];
initial begin for (i = 0; i < 8192; i = i + 1) begin st[i] = 0; st2[i] = 0; end for (i = 0; i < 1024; i = i + 1) std[i] = 0; end
integer long_ops = 0, dma_ops = 0, dma_checks = 0, dma_seen = 0;
time    cpu_t = 0, dw_t = 0;            // the CPU access's start; chip DMA's last write acknowledged
integer cpu_ops = 0, checks = 0, m2_ops = 0, m2_checks = 0, wait_cyc = 0, stall_max = 0;
reg  [12:0] ci = 0;
reg         dir = 0;
reg  [31:0] rn;
reg         stop = 0, gap = 0;
always @(posedge clk) if (reset_n) begin
	gap <= 0;
	if (cpuCS) begin
		wait_cyc = wait_cyc + 1;
		if (ramready) begin
			cpuCS <= 0; gap <= 1;
			if (wait_cyc > stall_max && !quiesce) stall_max = wait_cyc;
			if (cpustate == 3) begin
				if (cpuL1) begin
					long_ops = long_ops + 1;
					if (!ramready_l) fail("a 32-bit write acknowledged as 16 bits");
					sh[ci | 13'd1] = cpuWR_lo; sv[ci | 13'd1] = 1;
				end
				if (!cpuU) sh[ci][15:8] = cpuWR[15:8];
				if (!cpuL) sh[ci][7:0] = cpuWR[7:0];
				if (!cpuU && !cpuL) sv[ci] = 1;
				st[ci] = $time; st[ci | 13'd1] = $time;
			end else if (ci[12:10] == 6) begin
				if (svd[ci[9:0]] && !(dw_t >= cpu_t) && !(dmaCS && dmaWE)) begin
					dma_seen = dma_seen + 1;
					if (cpuRD !== shd[ci[9:0]]) fail($sformatf("CPU read of DMA's %h: %h, wrote %h", cpuAddr, cpuRD, shd[ci[9:0]]));
				end
			end else if (sv[ci]) begin
				checks = checks + 1;
				if (cpuRD !== sh[ci]) fail($sformatf("CPU read %h: %h, wrote %h", cpuAddr, cpuRD, sh[ci]));
			end
		end
	end else if (!gap && !stop && ($random(seed) & 1)) begin
		wait_cyc = 0;
		rn = $random(seed); cpu_t = $time;
		// three accesses in four go on from the last one, up or down: the stream buffers and ddr_ll's merged lines
		if (rn[15:11] == 0) dir = ~dir;
		ci = (rn[12:11] != 0) ? {ci[12:10], ci[9:0] + (dir ? -10'd1 : 10'd1)} : {3'(rn[31:16] % 7), rn[9:0]};
		// one jump in four: the last word of a 4 KiB page, then upwards, so a miss takes the next page's first word too
		if (rn[14:11] == 0) begin ci = {3'd1, rn[9:7], 5'd15, rn[1:0]}; dir = 0; end
		cpuAddr <= caddr(ci[12:10], ci[9:2], ci[1:0]);
		cpuCS <= 1; cpu_ops = cpu_ops + 1;
		case ($unsigned($random(seed)) % 4)
			0, 1: if (ci[12:10] == 6) begin cpustate <= 2; {cpuU, cpuL} <= 2'b00; cpuL1 <= 0; end
				else begin
					cpustate <= 3; cpuWR <= $random(seed); cpuWR_lo <= $random(seed);
					cpuL1 <= !ci[0] && rn[10]; {cpuU, cpuL} <= (sv[ci] && !(!ci[0] && rn[10])) ? ($random(seed) & 3) % 3 : 2'b00;
				end
			2:    begin cpustate <= 2; cpuL1 <= 0; {cpuU, cpuL} <= 2'b00; end
			3:    begin cpustate <= 0; cpuL1 <= 0; {cpuU, cpuL} <= 2'b00; end
		endcase
	end
end
// chip DMA, one byte or word at a time as chipdma_arb: writes and reads of region 6, reads of what the CPU wrote
reg  [12:0] di;
reg  [15:0] dexp;
reg         down = 0, dchk = 0;
integer     dgap = 0;
always @(posedge clk) if (reset_n) begin
	if (dmaCS) begin
		if (!down && cpuCS && cpustate == 3 && {ci[12:1], 1'b0} == {di[12:1], 1'b0}) dchk = 0;   // a CPU write at the same time
		if (dmaACK) begin
			dmaCS <= 0; dgap = 4 + $unsigned($random(seed)) % 60;
			if (dmaWE) begin
				if (!dmaU) shd[di[9:0]][15:8] = dmaWR[15:8];
				if (!dmaL) shd[di[9:0]][7:0] = dmaWR[7:0];
				svd[di[9:0]] = 1; dw_t = $time; std[di[9:0]] = $time;
			end else if (dchk) begin
				dma_checks = dma_checks + 1;
				if (dmaRD !== dexp) fail($sformatf("DMA read %h: %h, expected %h", dmaAddr, dmaRD, dexp));
			end
		end
	end else if (dmaACK) ;
	else if (dgap != 0) dgap = dgap - 1;
	else if (!stop) begin
		di = $random(seed); down = $random(seed); dma_ops = dma_ops + 1;
		di[12:10] = down ? 3'd6 : $unsigned($random(seed)) % 6;
		dmaAddr <= caddr(di[12:10], di[9:2], di[1:0]); dmaCS <= 1; dmaWR <= $random(seed);
		dmaWE <= down && (!svd[di[9:0]] || ($random(seed) & 1));
		{dmaU, dmaL} <= (down && svd[di[9:0]]) ? ($random(seed) & 3) % 3 : 2'b00;
		dexp = down ? shd[di[9:0]] : sh[di]; dchk = down ? svd[di[9:0]] : sv[di];
		if (!down && cpuCS && cpustate == 3 && ci[12:1] == di[12:1]) dchk = 0;
	end
end
// the A2065 port: single-word reads and writes in window row 2, one at a time
reg [12:0] mi;
reg        m2_busy = 0;
always @(posedge clk) if (reset_n) begin
	if (m2_rd | m2_we) begin
		if (!m2_wait) begin
			if (m2_we) begin sh2[mi] = m2_wd; sv2[mi] = 1; st2[mi] = $time; m2_busy <= 0; end
			m2_rd <= 0; m2_we <= 0;
		end
	end else if (m2_busy) begin
		if (m2_rv) begin
			m2_busy <= 0;
			if (sv2[mi]) begin m2_checks = m2_checks + 1; if (m2_q !== sh2[mi]) fail($sformatf("A2065 read %h", m2_a)); end
		end
	end else if (!stop && ($unsigned($random(seed)) % 64 == 0)) begin
		mi = $random(seed);
		m2_a <= WLO + 29'h8000 + mi; m2_busy <= 1; m2_ops = m2_ops + 1;
		if ($random(seed) & 1) begin m2_we <= 1; m2_wd <= {$random(seed), $random(seed)}; end
		else m2_rd <= 1;
	end
end

// FB_BASE: the byte-address form at and around the window's edges
reg  [31:0] fb_in;
wire [31:0] fb_out;
reg  [28:0] w_in;
wire [28:0] w_out;
minimig_ddr_win fbw(.core_byte(fb_in), .ddr_byte(fb_out));
minimig_ddr_win_w ww(.core_word(w_in), .ddr_word(w_out));
task automatic fbcheck(input [31:0] x); reg [31:0] e; begin
	fb_in = x; w_in = x[31:3]; #0.1;
	e = (x >= {WLO, 3'b000} && x < {WHI, 3'b000}) ? x - {WLO, 3'b000} + {WB, 3'b000} : x;
	if (fb_out !== e) fail($sformatf("FB_BASE %h -> %h, expected %h", x, fb_out, e));
	if (w_out !== e[31:3]) fail($sformatf("word %h -> %h, expected %h", w_in, w_out, e[31:3]));
end endtask

// a core reset at any moment: the clients drop what they asked, and an acknowledged write may be lost from
// the queue: what was written in the last 60 us is forgotten (DDRAM is held up to 34 us)
integer cuts = 0, cut_wait = 0, cut_owed = 0, cut_hold = 0;
always @(posedge clk) if (!reset_n) begin
	cpuCS <= 0; dmaCS <= 0; gap <= 0; m2_rd <= 0; m2_we <= 0; m2_busy <= 0; dgap = 8;
	if (!shell_rst || lose)       // the long RESET: once is enough, and the loop is slow
	for (i = 0; i < 8192; i = i + 1) begin if ($time - st[i] < 60_000) sv[i] = 0; if ($time - st2[i] < 60_000) sv2[i] = 0; end
	if (!shell_rst || lose)
	for (i = 0; i < 1024; i = i + 1) if ($time - std[i] < 60_000) svd[i] = 0;
	if (cpuCS) begin sv[ci] = 0; sv[ci | 13'd1] = 0; end
	if (dmaCS) svd[di[9:0]] = 0;
	if (m2_we) sv2[mi] = 0;
end
integer n, t_q, stops = 0, reboots = 0;
initial begin
	fbcheck(0); fbcheck({WLO, 3'b000} - 1); fbcheck({WLO, 3'b000}); fbcheck({WLO, 3'b000} + 32'h1234);
	fbcheck({WLO, 3'b000} + `MM_DDR_RTG_OFS); fbcheck({WHI, 3'b000} - 8); fbcheck({WHI, 3'b000}); fbcheck(32'hFFFF_FFF8);
	repeat (8) @(posedge clk);
	reset_n = 1;
	repeat (600) @(posedge clk);
	n = 0;
	while (cpu_ops < OPS) begin
		repeat (200 + $unsigned($random(seed)) % 3000) @(posedge clk);
		if ($unsigned($random(seed)) % 8 == 0) begin           // the scaler's long turn on DDRAM
			a_hold <= 1; repeat (500 + $unsigned($random(seed)) % 3000) @(posedge clk); a_hold <= 0;
		end
		n = n + 1;
		if (n % 8 == 5) begin                                  // a reset in the middle of whatever is going on
			if (n % 16 == 13) begin a_hold <= 1; repeat (300) @(posedge clk); end   // DDRAM busy: its command waits in the hold
			else while (!((b_rd | b_we) & b_busy)) @(posedge clk);
			if (dut.hold.h_v) cut_hold = cut_hold + 1;
			cuts = cuts + 1;
			if ((b_rd | b_we) & b_busy) cut_wait = cut_wait + 1;
			if (dut.owe_b != 0) cut_owed = cut_owed + 1;
			reset_n <= 0; repeat (32) @(posedge clk);
			stop = 1; reset_n <= 1; a_hold <= 0; repeat (400) @(posedge clk); stop = 0;
		end
`ifndef MISTER_DE25_DDRAM2_LL
		if (n % 16 == 1) begin   // a warm reboot: RESET for long, and the ports lose the words of a waiting read
			if (n % 32 == 1) while (mb.owed == 0) @(posedge clk);
			else while (!(ma.owed != 0 && dut.split.owed != 0 && !dut.split.rside)) @(posedge clk);
			reboots = reboots + 1; stop = 1;
			shell_rst <= 1; reset_n <= 0; lose <= 1; repeat (60) @(posedge clk);
			lose <= 0; repeat (5000) @(posedge clk);
			shell_rst <= 0; reset_n <= 1; repeat (400) @(posedge clk); stop = 0;
		end
`endif
		// a region switch: quiesce, drained, (the clock moves), the reset_d pulse when the switch resets the core
		if (n % 3 == 0) begin stop = 1; repeat (3000) @(posedge clk); end
		quiesce <= 1; quiesces = quiesces + 1; t_q = 0;
		if ($unsigned($random(seed)) % 4 == 0) begin a_hold <= 1; repeat (2000) @(posedge clk); a_hold <= 0; end
		while (ddr_idle !== 1'b1) begin @(posedge clk); t_q = t_q + 1; if (t_q > 20000) begin fail("ddr_idle never came"); $display("FAILED minimig_split: hung"); $finish; end end
		if (t_q > idle_max) idle_max = t_q;
		repeat (20 + $unsigned($random(seed)) % 80) @(posedge clk);
		clk_stop = 1; #(200 + $unsigned($random(seed)) % 4000); hp = (n % 2) ? 4.365 : 4.405; clk_stop = 0; stops = stops + 1;
		repeat (100 + $unsigned($random(seed)) % 400) @(posedge clk);
		if (n % 3 == 0) begin
			@(posedge clk) reset_n <= 0; repeat (8) @(posedge clk); reset_n <= 1;
			repeat (200) @(posedge clk);
			stop = 0;
		end
		quiesce <= 0;
	end
	stop = 1;
	repeat (5000) @(posedge clk);
	if (dut.split.owed != 0) fail("the split still waits for a word");
	$display("minimig_split: map LO %h WORDS %h WBASE %h: cpu %0d ops %0d checks, A2065 %0d ops %0d checks, quiesces %0d (ddr_idle in <= %0d clk)",
		WLO, `MM_DDR_WIN_WORDS, WB, cpu_ops, checks, m2_ops, m2_checks, quiesces, idle_max);
	$display("minimig_split: DDRAM %0d cmds, DDRAM2 %0d cmds, commands while idle %0d, model errors %0d/%0d, owed %0d/%0d",
		a_cmds, b_cmds, idle_cmds, ma.errors, mb.errors, ma.owed, mb.owed);
	$display("minimig_split: 32-bit writes %0d, chip DMA %0d ops %0d checks, %0d CPU reads of its bytes, clock stops %0d",
		long_ops, dma_ops, dma_checks, dma_seen, stops);
	$display("minimig_split: resets at any moment %0d: %0d with a DDRAM2 command waiting, %0d with words owed, %0d with one held for DDRAM", cuts, cut_wait, cut_owed, cut_hold);
	if (cuts < 4 || cut_wait < 2 || cut_owed < 1 || cut_hold < 1) fail("too few resets in the middle of a transfer");
`ifndef MISTER_DE25_DDRAM2_LL
	$display("minimig_split: warm reboots inside a read %0d", reboots);
	if (reboots < 4) fail("too few warm reboots");
`endif
`ifdef MISTER_DE25_DDRAM2_LL
	$display("minimig_split: reads across a 4 KiB page %0d, words given while BUSY %0d", b_page, b_brdy);
	if (b_page < 50 || b_brdy < BUSYW) fail("no read across a page, or too few words while BUSY");
	$display("minimig_split: ddr_ll: %0d AXI reads, %0d with the row closed, %0d AXI writes, %0d of two lines", mb.ar_cmds, mb.ap_reads, mb.aw_cmds, mb.aw_two);
`endif
	if (errors == 0 && long_ops > 200 && dma_checks > 100 && dma_seen > 100 && stops > 5 && idle_cmds == 0 && ma.errors == 0 && mb.errors == 0 && ma.owed == 0 && mb.owed == 0 && !cpuCS &&
	    checks > OPS / 8 && m2_checks > 50 && quiesces > 5 && a_cmds > 1000 && b_cmds > 1000)
		$display("PASS minimig_split");
	else $display("FAILED minimig_split: %0d errors", errors);
	$finish;
end
initial begin #(64'd500_000_000); $display("FAILED minimig_split: timeout (cpu %0d ops)", cpu_ops); $finish; end
endmodule
