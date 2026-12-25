// SPDX-License-Identifier: GPL-3.0-or-later
// A DDRAM-shaped Avalon port for tb/de25/minimig_split.sh: random waitrequest and latency, in-order bursts, a long hold
// (the scaler's); every address in [LO, HI), 64K words stored at addr[15:0] with an alias check.
`timescale 1ps/1ps
module mm_ddr_model #(
	parameter string   NAME = "ddr",
	parameter [28:0]   LO = 29'h0, HI = 29'h1FFF_FFFF,
	parameter integer  SEED = 1,
	parameter integer  BUSY_PCT = 25,
	parameter integer  LAT_MIN = 3, LAT_MAX = 24
)
(
	input             clk,
	output            busy,
	input       [7:0] bcnt,
	input      [28:0] addr,
	output reg [63:0] dout = 0,
	output reg        dout_ready = 0,
	input             rd,
	input      [63:0] din,
	input       [7:0] be,
	input             we,
	input             hold,         // a long hold from the bench (the scaler's turn)
	input             lose          // a warm reboot: the port forgets the words it owes and an open write burst
);
integer errors = 0, rd_cmds = 0, rd_words = 0, wr_beats = 0, owed = 0, seed = SEED;
reg [63:0] mem [0:65535];
reg [28:0] tag [0:65535];
integer i;
initial for (i = 0; i < 65536; i = i + 1) begin mem[i] = {4{i[15:0]}} ^ {SEED[15:0], 48'h0}; tag[i] = 29'h1FFF_FFFF; end

task automatic err(input string s); begin
	errors = errors + 1;
	if (errors <= 10) $display("FAIL %s: %s at %0t ps", NAME, s, $time);
end endtask

reg busy_r = 1'b1;
assign busy = busy_r | hold;
// read queue: address, words, the cycle it may start
reg [28:0] q_a [0:63];
reg  [7:0] q_n [0:63];
integer    q_t [0:63];
integer    qh = 0, qt = 0, cyc = 0, left = 0;
reg [28:0] ra;
reg  [7:0] wleft = 0;
reg [28:0] wa;
always @(posedge clk) begin
	cyc = cyc + 1;
	dout_ready <= 1'b0;
	if (rd & we) err("read and write together");
	if (rd & ~busy) begin
		if (addr < LO || addr + bcnt > HI) err($sformatf("read outside [%h, %h): %h x%0d", LO, HI, addr, bcnt));
		if (bcnt == 0) err("read burst 0");
		q_a[qt % 64] = addr; q_n[qt % 64] = bcnt; q_t[qt % 64] = cyc + LAT_MIN + ($unsigned($random(seed)) % (LAT_MAX - LAT_MIN + 1));
		qt = qt + 1; rd_cmds = rd_cmds + 1; owed = owed + bcnt;
	end
	if (we & ~busy) begin
		if (wleft == 0) begin
			if (addr < LO || addr + bcnt > HI) err($sformatf("write outside [%h, %h): %h x%0d", LO, HI, addr, bcnt));
			wa = addr; wleft = bcnt;
		end
		if (be[0]) mem[wa[15:0]][7:0]   = din[7:0];   if (be[1]) mem[wa[15:0]][15:8]  = din[15:8];
		if (be[2]) mem[wa[15:0]][23:16] = din[23:16]; if (be[3]) mem[wa[15:0]][31:24] = din[31:24];
		if (be[4]) mem[wa[15:0]][39:32] = din[39:32]; if (be[5]) mem[wa[15:0]][47:40] = din[47:40];
		if (be[6]) mem[wa[15:0]][55:48] = din[55:48]; if (be[7]) mem[wa[15:0]][63:56] = din[63:56];
		if (tag[wa[15:0]] != 29'h1FFF_FFFF && tag[wa[15:0]] != wa) err($sformatf("storage alias %h/%h", wa, tag[wa[15:0]]));
		tag[wa[15:0]] = wa;
		wa = wa + 1; wleft = wleft - 1; wr_beats = wr_beats + 1;
	end
	// one read word per cycle, in order, after the burst's latency
	if (left == 0 && qh != qt && cyc >= q_t[qh % 64]) begin ra = q_a[qh % 64]; left = q_n[qh % 64]; qh = qh + 1; end
	if (left != 0 && ($unsigned($random(seed)) % 4 != 0)) begin
		dout <= mem[ra[15:0]]; dout_ready <= 1'b1; ra = ra + 1; left = left - 1; rd_words = rd_words + 1; owed = owed - 1;
	end
	busy_r <= ($unsigned($random(seed)) % 100) < BUSY_PCT;
	if (lose) begin qh = qt; left = 0; owed = 0; wleft = 0; dout_ready <= 1'b0; busy_r <= 1'b1; end
end
endmodule
