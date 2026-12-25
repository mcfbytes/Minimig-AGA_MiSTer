// SPDX-License-Identifier: GPL-3.0-or-later
// What the CPU waits for fast RAM: rtl/ddram_ctrl.v (caches and stream buffers on) with DDRAM2 as ddr_axi4 or ddr_ll in
// front of the timed LPDDR4B model, or a fixed delay for the DE10's DDR3 (minimig_lat.sh, de25/NOTES.md).
`timescale 1ns/1ps
module minimig_lat_tb;
parameter integer LL = 1, AP = 1, DE10 = 0, D10 = 17, N = 1500, GAP = 4;
parameter real    CP = 8.73, KP = 3.75, TCK = 0.75;
parameter integer RL = 28;
integer seed = 7;
reg clk = 0;
always #(CP / 2) clk = ~clk;
reg reset_n = 0;
reg  [28:1] a = 0; reg cs = 0; reg [1:0] st = 1; reg [15:0] wd = 0; wire [15:0] q, qh, dq; wire rdy, rdy_l, dack;
wire busy, dv, rd, we; wire [7:0] bc, be; wire [28:0] ad; wire [63:0] dout, din;
ddram_ctrl dut(.sysclk(clk), .reset_n(reset_n), .cache_rst(reset_n), .cache_inhibit(1'b0), .cpu_cache_ctrl(4'b0001), .dcache_sw_en(1'b1),
	.DDRAM_CLK(), .DDRAM_BUSY(1'b0), .DDRAM_BURSTCNT(), .DDRAM_ADDR(), .DDRAM_DOUT(64'd0), .DDRAM_DOUT_READY(1'b0), .DDRAM_RD(),
	.DDRAM_DIN(), .DDRAM_BE(), .DDRAM_WE(), .quiesce(1'b0), .ddr_idle(), .port_rst(1'b0),
	.DDRAM2_CLK(), .DDRAM2_BUSY(busy), .DDRAM2_BURSTCNT(bc), .DDRAM2_ADDR(ad), .DDRAM2_DOUT(dout), .DDRAM2_DOUT_READY(dv),
	.DDRAM2_RD(rd), .DDRAM2_DIN(din), .DDRAM2_BE(be), .DDRAM2_WE(we),
	.mem2_address(29'd0), .mem2_burstcount(8'd1), .mem2_read(1'b0), .mem2_readdata(), .mem2_readdatavalid(), .mem2_writedata(64'd0),
	.mem2_byteenable(8'd0), .mem2_write(1'b0), .mem2_waitrequest(), .blt_barrier_req(1'b0), .blt_barrier_ack(),
	.cpuAddr(a), .cpuCS(cs), .cpustate(st), .cpuL(1'b0), .cpuU(1'b0), .cpuWR(wd), .cpuRD(q), .ramshared(1'b0), .cpuLong(1'b0),
	.ramready(rdy), .cpuLong1(1'b0), .cpuWR_lo(16'd0), .cpuRD_hi(qh), .ramready_l(rdy_l), .dmaAddr(28'd0), .dmaCS(1'b0), .dmaWE(1'b0),
	.dmaL(1'b0), .dmaU(1'b0), .dmaWR(16'd0), .dmaRD(dq), .dmaACK(dack));
generate if (DE10 != 0) begin : g_de10
	// D10 clocks from the command to its first word, in order, one word a clock; a write is taken at once
	reg [28:0] pa [0:255]; integer pt [0:255]; integer pw = 0, pr = 0, cyc = 0, i; reg vq = 0;
	assign busy = 1'b0; assign dv = vq; assign dout = 64'd0;
	always @(posedge clk) begin
		cyc = cyc + 1; vq <= 0;
		if (rd) for (i = 0; i < bc; i = i + 1) begin pt[pw % 256] = cyc + D10 - 1; pw = pw + 1; end
		if (pr < pw) if (pt[pr % 256] <= cyc) begin vq <= 1; pr = pr + 1; end
	end
end else begin : g_lp4
	mm_lp4b #(.STALL(0), .CHECK(0), .LL(LL), .AP(AP), .KP(KP), .TCK(TCK), .RL(RL)) m(.clk(clk), .busy(busy), .bcnt(bc), .addr(ad),
		.dout(dout), .dout_ready(dv), .rd(rd), .din(din), .be(be), .we(we));
end endgenerate

real t0, tr, sum, mx;
// one access as the CPU makes it: the request held to ram_ready, then GAP clocks without one
task acc(input [28:1] x, input [1:0] s); begin
	@(posedge clk); a <= x; st <= s; wd <= $random(seed); cs <= 1; t0 = $realtime;
	@(posedge clk); while (!rdy) @(posedge clk);
	tr = $realtime - t0; sum = sum + tr; if (tr > mx) mx = tr;
	cs <= 0; repeat (GAP) @(posedge clk);
end endtask
function [28:1] rad(input integer dummy); rad = {3'b101, 5'd0, 20'(($random(seed)))}; endfunction   // 2 MiB of fast RAM
real r_rnd, m_rnd, r_ptr, r_seq, r_seqd, r_copy, r_wr, r_wrr, r_wrseq, r_code; integer i, j; reg [28:1] p, p2;
initial begin
	repeat (20) @(posedge clk); reset_n = 1; repeat (900) @(posedge clk);
	sum = 0; mx = 0; for (i = 0; i < N; i = i + 1) acc(rad(0), 2'd2);                             r_rnd = sum / N; m_rnd = mx;
	sum = 0; p = rad(0); for (i = 0; i < N; i = i + 1) begin p2 = rad(0); acc({p[28:12], p2[11:1]} + ((i / 8) << 11), 2'd2); end r_ptr = sum / N;
	sum = 0; t0 = $realtime; p = rad(0); for (i = 0; i < 4 * N; i = i + 1) acc(p + i, 2'd2);      r_seq = sum / (4 * N);
	sum = 0; p = rad(0); for (i = 0; i < 4 * N; i = i + 1) acc(p - i, 2'd2);                      r_seqd = sum / (4 * N);
	sum = 0; p = rad(0); p2 = rad(0); for (i = 0; i < 2 * N; i = i + 1) begin acc(p + i, 2'd2); acc(p2 + i, 2'd3); end r_copy = sum / (2 * N);
	sum = 0; for (i = 0; i < N; i = i + 1) acc(rad(0), 2'd3);                                     r_wr = sum / N;
	sum = 0; for (i = 0; i < N; i = i + 1) begin p = rad(0); acc(p, 2'd3); acc(p ^ 28'd2, 2'd2); end r_wrr = sum / N;
	sum = 0; p = rad(0); for (i = 0; i < 4 * N; i = i + 1) acc(p + i, 2'd3);                      r_wrseq = sum / (4 * N);
	// code: runs of 12 words, then a jump
	sum = 0; for (i = 0; i < N / 4; i = i + 1) begin p = rad(0); for (j = 0; j < 12; j = j + 1) acc(p + j, 2'd0); end r_code = sum / (N / 4 * 12);
	$display("ROW %5.0f %5.0f %5.0f | %5.1f %5.1f %5.1f | %5.1f %5.1f %5.0f | %5.1f", r_rnd, m_rnd, r_ptr, r_seq, r_seqd, r_code, r_wr, r_wrseq, r_wrr, r_copy);
	$display("PASS"); $finish;
end
initial begin #60_000_000; $display("ROW timeout"); $finish; end
endmodule
