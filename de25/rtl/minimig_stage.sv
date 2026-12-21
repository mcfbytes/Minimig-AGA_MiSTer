// SPDX-License-Identifier: GPL-3.0-or-later
// The STAGE copier: on DOORBELL it checks the table in the HPS DDR extent and plays each entry into userio as one
// 0xF0 frame, with the 68k halted (de25/BUILD2.md "STAGE": table, checks, DONE codes, order, abandon).

`default_nettype none

module minimig_stage #(
	parameter [28:0] BASE_W = 29'h04F8_0000,   // the extent's first 64-bit word, core 0x27C0_0000
	parameter [31:0] SIZE   = 32'h0030_0000    // bytes
)
(
	input  wire        clk,          // clk_sys, userio's clock
	input  wire        reset,
	input  wire        bell,         // a DOORBELL store
	input  wire [31:0] bell_d,
	input  wire        hlt,          // userio's cpuhlt: the copy state
	output wire [31:0] done,         // DONE {seq[23:0], status[7:0]}

	input  wire        uio,          // the link's UIO select
	output reg         own = 1'b0,   // the copier feeds userio
	output reg         ena = 1'b0,
	output reg         strobe = 1'b0,
	output reg   [7:0] din = 8'd0,
	input  wire        wait_in,

	input  wire        dclk,         // clk_114: one-word reads of the extent
	output reg  [28:0] d_addr = 29'd0,
	output reg         d_read = 1'b0,
	input  wire [63:0] d_rdata,
	input  wire        d_valid,
	input  wire        d_wait
);

localparam [7:0] BUSY = 8'd0, DONE = 8'd1, BADTABLE = 8'd2, BADRANGE = 8'd3, REFUSED = 8'd4;
localparam [31:0] MAGIC = 32'h3147_5453;     // "STG1", little-endian
localparam [31:0] MAXN  = (SIZE - 32'd16) >> 4;
localparam [31:0] DSPAN = 32'h0100_0000;     // userio's 24-bit host address space

// the read handshake: a request toggle and its word index out, the word and an acknowledge toggle back
reg  [18:0] rq_i = 19'd0;
reg         rq_t = 1'b0;
reg   [1:0] rs = 2'b00;
reg         rk = 1'b0, rpend = 1'b0;
reg  [63:0] dq = 64'd0;
reg   [1:0] drst = 2'b11;
always @(posedge dclk) drst <= {drst[0], reset};
always @(posedge dclk) begin
	rs <= {rs[0], rq_t};
	if (d_read && !d_wait) d_read <= 1'b0;
	if (drst[1]) begin                 // the arbiters' reset drops a read in flight
		d_read <= 1'b0;
		rpend  <= 1'b0;
		rk     <= rs[1];
	end
	else begin
		if (!rpend && rs[1] != rk) begin
			d_addr <= BASE_W + {10'd0, rq_i};
			d_read <= 1'b1;
			rpend  <= 1'b1;
		end
		if (rpend && d_valid) begin
			dq    <= d_rdata;
			rk    <= rs[1];
			rpend <= 1'b0;
		end
	end
end
reg   [1:0] as = 2'b00;
always @(posedge clk) as <= {as[0], rk};
wire        rdy = as[1] == rq_t;

reg  [31:0] seq = 32'd0;
reg   [7:0] status = BUSY;
assign done = {seq[23:0], status};

reg   [3:0] st = 4'd0, ret = 4'd0;
localparam [3:0] IDLE = 4'd0, FETCH = 4'd1, HDR0 = 4'd2, HDR1 = 4'd3, VALA = 4'd4, VALB = 4'd5, OWN = 4'd6,
                 CPA = 4'd7, CPB = 4'd8, GAP = 4'd9, NEXT = 4'd10, SEND = 4'd11, FEND = 4'd12, FIN = 4'd13;
reg  [18:0] fi = 19'd0, bi = 19'd0;
reg         bv = 1'b0, fpend = 1'b0;
reg  [63:0] buf_w = 64'd0;
reg  [31:0] n = 32'd0, k = 32'd0;
reg  [31:0] dest = 32'd0, src = 32'd0, len = 32'd0;
reg  [23:0] rem = 24'd0;
reg  [21:0] p = 22'd0;
reg   [2:0] hb = 3'd0;
reg   [1:0] sub = 2'd0;
reg   [2:0] gc = 3'd0;
reg   [7:0] fin_s = BUSY;

wire [31:0] w_lo = buf_w[31:0];
wire [31:0] w_hi = buf_w[63:32];
// an entry inside the extent and the host space, even address and length
wire        range_ok = src < SIZE && len <= SIZE - src && dest < DSPAN && len <= DSPAN - dest && !dest[0] && !len[0];

task automatic fetch(input [18:0] idx, input [3:0] r);
	begin
		fi  <= idx;
		ret <= r;
		st  <= FETCH;
	end
endtask

always @(posedge clk) begin
	strobe <= 1'b0;
	if (reset) begin
		st <= IDLE; own <= 1'b0; ena <= 1'b0; bv <= 1'b0; fpend <= 1'b0;
		seq <= 32'd0; status <= BUSY;
	end
	else begin
		// the copy state ends: the frame is cut, as at RUN's fall
		if (st != IDLE && st != FIN && !hlt) begin
			ena <= 1'b0; fin_s <= REFUSED; st <= FIN;
		end
		else case (st)
		IDLE: if (bell) begin
			seq    <= bell_d;
			bv     <= 1'b0;          // the extent's bytes are new
			if (!hlt) status <= REFUSED;
			else begin
				status <= BUSY;
				fetch(19'd0, HDR0);
			end
		end
		FETCH: if (bv && bi == fi) st <= ret;
			else if (!fpend) begin
				if (rdy) begin             // the last handshake has settled, a cut one included
					rq_i  <= fi;
					rq_t  <= ~rq_t;
					fpend <= 1'b1;
				end
			end
			else if (rdy) begin
				buf_w <= dq;
				bi    <= fi;
				bv    <= 1'b1;
				fpend <= 1'b0;
				st    <= ret;
			end
		HDR0: if (w_lo != MAGIC || w_hi != seq) begin fin_s <= BADTABLE; st <= FIN; end
			else fetch(19'd1, HDR1);
		HDR1: begin
			n <= w_lo;
			k <= 32'd0;
			if (w_lo > MAXN) begin fin_s <= BADRANGE; st <= FIN; end
			else if (w_lo == 32'd0) begin fin_s <= DONE; st <= FIN; end
			else fetch(19'd2, VALA);
		end
		VALA: begin
			dest <= w_lo;
			src  <= w_hi;
			fetch(bi + 19'd1, VALB);
		end
		VALB: begin
			len <= w_lo;
			st  <= CPB;                // checks dest, src, len in CPB's first cycle
			sub <= 2'd1;
		end
		CPB: if (sub == 2'd1) begin    // validation pass
			if (!range_ok) begin fin_s <= BADRANGE; st <= FIN; end
			else if (k + 32'd1 == n) begin k <= 32'd0; st <= OWN; end
			else begin k <= k + 32'd1; fetch(bi + 19'd1, VALA); end
		end
		else begin                     // copy pass
			if (w_lo == 32'd0) begin
				if (k + 32'd1 == n) begin fin_s <= DONE; st <= FIN; end
				else begin k <= k + 32'd1; fetch(bi + 19'd1, CPA); end
			end
			else begin
				rem <= w_lo[23:0];
				p   <= src[21:0];
				hb  <= 3'd0;
				gc  <= 3'd0;
				ena <= 1'b0;
				st  <= GAP;
			end
		end
		OWN: if (!uio) begin own <= 1'b1; ena <= 1'b0; fetch(19'd2, CPA); end
		CPA: begin
			dest <= w_lo;
			src  <= w_hi;
			fetch(bi + 19'd1, CPB);
			sub  <= 2'd0;
		end
		GAP: if (gc == 3'd3) begin ena <= 1'b1; st <= NEXT; end
			else gc <= gc + 3'd1;
		NEXT: if (hb != 3'd5) begin
			case (hb)
				3'd0:    din <= 8'hF0;
				3'd1:    din <= dest[7:0];
				3'd2:    din <= dest[15:8];
				3'd3:    din <= dest[23:16];
				default: din <= 8'h00;
			endcase
			hb  <= hb + 3'd1;
			sub <= 2'd0;
			st  <= SEND;
		end
		else if (rem != 24'd0) begin
			if (bv && bi == p[21:3]) begin
				din <= buf_w[{p[2:0], 3'b000} +: 8];
				p   <= p + 22'd1;
				rem <= rem - 24'd1;
				sub <= 2'd0;
				st  <= SEND;
			end
			else fetch(p[21:3], NEXT);
		end
		else st <= FEND;
		SEND: case (sub)
			2'd0: if (!wait_in) begin strobe <= 1'b1; sub <= 2'd1; end
			2'd1: sub <= 2'd2;
			2'd2: sub <= 2'd3;
			default: if (!wait_in) st <= NEXT;
		endcase
		FEND: begin
			ena <= 1'b0;
			if (k + 32'd1 == n) begin fin_s <= DONE; st <= FIN; end
			else begin k <= k + 32'd1; fetch(19'd2 + {k[17:0] + 18'd1, 1'b0}, CPA); end
		end
		default: if (!fpend || rdy) begin   // FIN: no read left in flight, the link's UIO idle
			fpend <= 1'b0;
			ena   <= 1'b0;
			if (!uio || !own) begin
				own    <= 1'b0;
				status <= fin_s;
				st     <= IDLE;
			end
		end
		endcase
	end
end

endmodule

`default_nettype wire
