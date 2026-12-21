// SPDX-License-Identifier: GPL-3.0-or-later
// The Amiga code set's adapter: PAD key and mouse stores (HPS_BUS[94:46]) to hps_ext's one-byte events, as the
// link's 0x05 and 0x04 frames make them (de25/BUILD2.md "Keyboard and mouse": formats, order, spacing).

`default_nettype none

module minimig_lw_kbm #(parameter integer GAP = 32)
(
	input  wire        clk,          // clk_sys
	input  wire        reset,
	input  wire [48:0] pad,          // {we, op[7:0], idx[7:0], data[31:0]}
	output reg         ev = 1'b0,    // to hps_ext: {buttons, type[1:0], data[7:0]}
	output reg  [10:0] ev_d = 11'd0,
	input  wire        ev_ack,
	output reg   [7:0] drops = 8'd0  // stores lost to a full queue, saturating
);

wire        we  = pad[48];
wire  [7:0] op  = pad[47:40];
wire  [7:0] idx = pad[39:32];
wire [31:0] dat = pad[31:0];
// the queue's entry {kind, data}: 0 a key byte, 1 a mouse packet, 2 the wheel byte
wire        take = we && ((op == 8'h05 && idx == 8'd0) || (op == 8'h04 && idx[7:1] == 7'd0));
wire  [1:0] kind = (op == 8'h05) ? 2'd0 : idx[0] ? 2'd2 : 2'd1;

reg  [25:0] q [0:15];
reg   [4:0] wp = 5'd0, rp = 5'd0;
wire        full  = (wp - rp) == 5'd16;
wire        empty = wp == rp;
reg  [25:0] e;
always @(posedge clk) begin
	if (take && !full) q[wp[3:0]] <= {kind, dat[23:0]};
	e <= q[rp[3:0]];
end

reg   [2:0] st = 3'd0;               // 0 idle, 1 read, 2 decode, 3 x, 4 y, 5 buttons, 6 wheel
reg   [7:0] wheel = 8'd0;
reg  [23:0] pk = 24'd0;               // the packet being sent
reg   [5:0] gap = 6'd0;
always @(posedge clk) begin
	if (take) begin
		if (full) drops <= drops + {7'd0, ~&drops};
		else wp <= wp + 5'd1;
	end
	if (gap != 0) gap <= gap - 6'd1;
	if (ev && ev_ack) begin
		ev  <= 1'b0;
		gap <= GAP[5:0];
	end
	if (reset) begin
		st <= 3'd0; ev <= 1'b0; wheel <= 8'd0; rp <= wp;
	end
	else if (!ev && gap == 0) case (st)
		3'd0: if (!empty) st <= 3'd1;
		3'd1: st <= 3'd2;                                  // the queue's read
		3'd2: begin
			rp <= rp + 5'd1;
			case (e[25:24])
				2'd0:    begin ev <= 1'b1; ev_d <= {3'b010, e[7:0]}; st <= 3'd0; end
				2'd2:    begin wheel <= e[7:0]; st <= 3'd0; end
				default: begin ev <= 1'b1; ev_d <= {3'b000, e[15:8]}; pk <= e[23:0]; st <= 3'd4; end
			endcase
		end
		3'd4: begin ev <= 1'b1; ev_d <= {3'b001, pk[23:16]}; st <= 3'd5; end
		3'd5: begin ev <= 1'b1; ev_d <= {3'b100, pk[7:0]}; st <= 3'd6; end
		default: begin ev <= 1'b1; ev_d <= {3'b001, wheel}; wheel <= 8'd0; st <= 3'd0; end
	endcase
end

endmodule

`default_nettype wire
