// SPDX-License-Identifier: GPL-3.0-or-later
// An IS42VM16320G-shaped SDRAM (4 banks, 8192 rows, 10-bit columns, x16) for tb/de25/minimig_sdram.sh: mode
// register CL/BL, auto precharge, and checks of tRCD tRP tRAS tRC tWR/tDAL tRFC tRRD tMRD, command setup/hold.
`timescale 1ps/1ps
module minimig_sdram_model #(
	parameter string NAME = "sdram",
	parameter integer T_AC = 5500, T_OH = 2500, T_IS = 1500, T_IH = 800,
	parameter integer T_RCD = 18000, T_RP = 18000, T_RAS = 42000, T_RC = 60000, T_WR = 15000, T_RFC = 80000,
	parameter integer T_RRD = 12000, CHECK_SETUP = 1
)
(
	input        clk,
	input        cs_n, ras_n, cas_n, we_n,
	input  [1:0] ba,
	input [12:0] a,
	input  [1:0] dqm,
	inout [15:0] dq
);
integer errors = 0, refreshes = 0, commands = 0;
reg [15:0] mem [0:(1<<24)-1];   // {ba, row, col[8:0]} words; the controller never sets column A9
reg        open_ [0:3];
reg [12:0] row_ [0:3];
time       t_act [0:3], t_pre [0:3], t_wr [0:3], t_last_act = 0, t_rfc = 0, t_mrd = 0;
reg        ap_pend [0:3];
time       ap_at [0:3];
integer    cl = 2, bl = 4;
reg        wb_single = 0;
reg        mode_set = 0;
time       t_pin = 0, t_clk = 0, tck = 0;

function [15:0] init_word(input [23:0] ad); init_word = ad[15:0] ^ {ad[23:16], ad[7:0]} ^ 16'h5aa5; endfunction
task automatic err(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s: %s at %0t ps", NAME, s, $time);
end endtask

integer i;
initial for (i = 0; i < 4; i = i + 1) begin open_[i] = 0; t_act[i] = 0; t_pre[i] = 0; t_wr[i] = 0; ap_pend[i] = 0; end

// command pins: setup and hold around the clock edge
always @(cs_n, ras_n, cas_n, we_n, ba, a) begin
	t_pin = $time;
	if (CHECK_SETUP && $time > 0 && $time - t_clk < T_IH && t_clk > 0) err($sformatf("command hold %0t ps", $time - t_clk));
end

// read pipeline: word due at edge n is driven from edge n-1 + tAC until edge n + tOH
reg [15:0] rq_data [0:15];
reg        rq_valid [0:15];
reg        rq_mask [0:15];
reg [15:0] dq_drv;
reg        dq_en = 0;
assign dq = dq_en ? dq_drv : 16'hzzzz;
initial for (i = 0; i < 16; i = i + 1) rq_valid[i] = 0;

task automatic close_ap(input integer b); begin
	if (ap_pend[b] && $time >= ap_at[b]) begin
		ap_pend[b] = 0; open_[b] = 0; t_pre[b] = ap_at[b];
	end
end endtask

reg [3:0] cmd;
integer b, k;
reg [23:0] ad;
always @(posedge clk) begin
	tck = $time - t_clk;
	t_clk = $time;
	if (CHECK_SETUP && $time - t_pin < T_IS && $time > 20000) err($sformatf("command setup %0t ps", $time - t_pin));
	for (b = 0; b < 4; b = b + 1) close_ap(b);
	// shift the read pipeline; the head is driven for the next edge
	for (k = 0; k < 15; k = k + 1) begin rq_valid[k] = rq_valid[k+1]; rq_data[k] = rq_data[k+1]; rq_mask[k] = rq_mask[k+1]; end
	rq_valid[15] = 0;
	cmd = {cs_n, ras_n, cas_n, we_n};
	if (!cs_n && cmd != 4'b0111) commands = commands + 1;
	case (cmd)
		4'b0011: begin // ACTIVE
			if (open_[ba]) err($sformatf("ACTIVE to open bank %0d", ba));
			if ($time - t_pre[ba] < T_RP) err($sformatf("tRP %0t ps bank %0d", $time - t_pre[ba], ba));
			if ($time - t_act[ba] < T_RC && t_act[ba] > 0) err($sformatf("tRC %0t ps", $time - t_act[ba]));
			if ($time - t_last_act < T_RRD && t_last_act > 0) err($sformatf("tRRD %0t ps", $time - t_last_act));
			if ($time < t_rfc) err("ACTIVE inside tRFC");
			if ($time < t_mrd) err("ACTIVE inside tMRD");
			if (!mode_set) err("ACTIVE before MODE REGISTER");
			open_[ba] = 1; row_[ba] = a; t_act[ba] = $time; t_last_act = $time;
		end
		4'b0101, 4'b0100: begin // READ, WRITE
			if (!open_[ba] || ap_pend[ba]) err($sformatf("%s to a closed or precharging bank %0d", we_n ? "READ" : "WRITE", ba));
			if ($time - t_act[ba] < T_RCD) err($sformatf("tRCD %0t ps", $time - t_act[ba]));
			if (a[9]) err("column A9 set (outside the DE10 map)");
			ad = {ba, row_[ba], a[8:0]};
			if (!we_n) begin
				if (dq === 16'hzzzz || ^dq === 1'bx) err("WRITE data not driven");
				if (!dqm[0]) mem[ad][7:0] = dq[7:0];
				if (!dqm[1]) mem[ad][15:8] = dq[15:8];
				t_wr[ba] = $time;
				if (a[10]) begin ap_pend[ba] = 1; ap_at[ba] = $time + ((T_WR + tck - 1) / tck) * tck; end // tWR in whole clocks
				if (a[10] && ap_at[ba] - t_act[ba] < T_RAS) err($sformatf("tRAS %0t ps on a write auto precharge", ap_at[ba] - t_act[ba]));
			end else begin
				for (k = 0; k < bl; k = k + 1) begin
					rq_valid[cl - 1 + k] = 1;
					rq_data[cl - 1 + k] = mem[{ba, row_[ba], a[8:2], a[1:0] + k[1:0]}];
				end
				if (a[10]) begin
					ap_pend[ba] = 1; ap_at[ba] = $time + bl * tck;
					if (ap_at[ba] - t_act[ba] < T_RAS) err("tRAS on a read auto precharge");
				end
			end
		end
		4'b0010: begin // PRECHARGE
			for (b = 0; b < 4; b = b + 1) if (a[10] || ba == b) begin
				if (open_[b] && $time - t_wr[b] < T_WR) err("tWR before PRECHARGE");
				if (open_[b] && $time - t_act[b] < T_RAS) err("tRAS before PRECHARGE");
				if (open_[b]) begin open_[b] = 0; t_pre[b] = $time; end
			end
		end
		4'b0001: begin // AUTO REFRESH
			for (b = 0; b < 4; b = b + 1) if (open_[b] || ap_pend[b]) err("REFRESH with a bank open");
			for (b = 0; b < 4; b = b + 1) if ($time - t_pre[b] < T_RP) err("tRP before REFRESH");
			if ($time < t_rfc) err("REFRESH inside tRFC");
			t_rfc = $time + T_RFC; refreshes = refreshes + 1;
		end
		4'b0000: begin // MODE REGISTER
			for (b = 0; b < 4; b = b + 1) if (open_[b]) err("MODE REGISTER with a bank open");
			cl = a[6:4]; bl = 1 << a[2:0]; wb_single = a[9]; mode_set = 1; t_mrd = $time + 2 * tck;
			if (bl != 4 || !wb_single) err("mode register: BL4 with single-location writes expected");
		end
	endcase
	if (rq_valid[0] && !we_n && !cs_n && !cas_n && ras_n) err("WRITE during a read burst");
	// drive: old word held tOH, then the next word after tAC (DQM two clocks earlier masks it)
	if (rq_valid[0]) begin
		#(T_OH) dq_en = 1; dq_drv = 16'hxxxx;
		#(T_AC - T_OH) dq_drv = rq_data[0];
	end else begin
		#(T_OH) dq_en = 0;
	end
end
endmodule
