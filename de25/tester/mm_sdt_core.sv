// SPDX-License-Identifier: GPL-3.0-or-later
// The SDRAM tester's engine (de25/TESTER.md): de25/rtl/sdram_ctrl_a5.v as ram1, driven slot by slot on clk_114 with
// chipset-shaped requests and a CPU through the cache; every read checked against a hash of the address.

`default_nettype none

module mm_sdt_core #(
	parameter integer WUSE_LOG2  = 15,   // words used of each 32K-word window (15 = all; less only in simulation)
	parameter integer MIX_LOG2   = 16,   // mixed-traffic slots per window
	parameter integer READY_LOG2 = 10    // idle slots after the controller's reset before any request
)
(
	input  wire        clk,          // clk_114
	input  wire        c_7m,         // amiga_clk's c1, as Minimig.sv gives ram1
	input  wire        ctl_rst_n,    // ram1's reset_n (Minimig.sv's ~reset_d)
	input  wire        rst,          // restart the test (clk domain)
	input  wire        drain,        // a region switch is wanted (any domain)
	output reg         drained = 1'b0,
	input  wire        quiesce,      // de25/rtl/pll.sv's quiesce (to ram1)
	output wire        parked,
	input  wire        ntsc,         // the region running (any domain), for the per-region flags

	output reg  [15:0] passcount = 16'd0,
	output reg  [31:0] failcount = 32'd0,
	output reg   [3:0] failphase = 4'd0,  // sticky: 0 chipRD, 1 chip48/chipRD2, 2 CPU read, 3 first verify after a switch
	output wire  [2:0] failflags,         // sticky: 0 an error in PAL, 1 an error in NTSC, 2 a CPU access hung
	output reg   [7:0] switches = 8'd0,
	output wire  [2:0] phase_out,

	output wire [12:0] SDRAM_A,
	output wire  [1:0] SDRAM_BA,
	inout  wire [15:0] SDRAM_DQ,
	output wire        SDRAM_DQML,
	output wire        SDRAM_DQMH,
	output wire        SDRAM_nCS,
	output wire        SDRAM_nCAS,
	output wire        SDRAM_nRAS,
	output wire        SDRAM_nWE,
	output wire        SDRAM_CKE
);

localparam [14:0] WMASK = (15'd1 << WUSE_LOG2) - 15'd1;
localparam [15:0] FILL_N = 16'd1 << WUSE_LOG2;         // 32-bit writes over both windows
localparam [15:0] VER_N  = 16'd1 << (WUSE_LOG2 - 1);   // 4-word reads over both windows

reg [1:0] drain_s = 2'b00, ntsc_s = 2'b00;
always @(posedge clk) begin
	drain_s <= {drain_s[0], drain};
	ntsc_s  <= {ntsc_s[0], ntsc};
end

// ram1's slot state, mirrored as ram1 counts it (state 0 on the clock after c_7m rises)
reg       old7 = 1'b0;
reg [3:0] st = 4'd0;
always @(posedge clk) begin
	old7 <= c_7m;
	st   <= (~old7 & c_7m) ? 4'd0 : st + 4'd1;
end

reg [31:0] rnd = 32'h1234_5679;
always @(posedge clk) rnd <= {rnd[30:0], 1'b0} ^ (rnd[31] ? 32'h0400_0007 : 32'd0) ^ {31'd0, ~|rnd};

function automatic [15:0] hsh(input [23:0] a, input [31:0] seed);
	reg [31:0] x;
	begin
		x = {8'h5A, a} ^ seed;
		x = x ^ (x << 13);
		x = x ^ (x >> 17);
		x = x ^ (x << 5);
		hsh = x[31:16] ^ x[15:0];
	end
endfunction
// window n, word w: bank 0 or 1 and five row bits from w; BA[1] stays 0, as the core's synthesis makes it constant
function automatic [23:0] amap(input [7:0] n, input [14:0] w);
	amap = {1'b0, w[9], n, w[14:10], w[8:0]};
endfunction
// a word's value: the hash, each byte inverted while its generation bit is set
function automatic [15:0] wval(input [23:0] a, input [31:0] seed, input [1:0] g);
	wval = hsh(a, seed) ^ {{8{g[1]}}, {8{g[0]}}};
endfunction
function automatic [1:0] gsel(input [7:0] q, input [1:0] k);
	gsel = q[{k, 1'b0} +: 2];
endfunction

/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// ram1: Minimig's DE25 controller, wired as Minimig.sv wires it

reg  [24:1] chipAddr = 24'd0, cpuAddr = 24'd0;
reg         chipL = 1'b1, chipU = 1'b1, chipRW = 1'b1, chipDMA = 1'b1, chip32 = 1'b0;
reg  [15:0] chipWR = 16'd0, chipWR2 = 16'd0, cpuWR = 16'd0;
reg         cpuCS = 1'b0, cpuL = 1'b1, cpuU = 1'b1;
reg   [1:0] cpustate = 2'd1;
reg         cache_rst = 1'b0;
wire [15:0] chipRD, chipRD2, cpuRD;
wire [47:0] chip48;
wire        ramready;

sdram_ctrl ram1
(
	.sysclk       (clk),
	.reset_n      (ctl_rst_n),
	.c_7m         (c_7m),
	.cache_rst    (cache_rst),
	.cache_inhibit(1'b0),
	.cpu_cache_ctrl(4'b0001),
	.dcache_sw_en (1'b1),
	.sd_data      (SDRAM_DQ),
	.sd_addr      (SDRAM_A),
	.sd_dqm       ({SDRAM_DQMH, SDRAM_DQML}),
	.sd_cs        (SDRAM_nCS),
	.sd_ba        (SDRAM_BA),
	.sd_we        (SDRAM_nWE),
	.sd_ras       (SDRAM_nRAS),
	.sd_cas       (SDRAM_nCAS),
	.sd_cke       (SDRAM_CKE),
	.sd_clk       (),
	.quiesce      (quiesce),
	.parked       (parked),
	.cpuWR        (cpuWR),
	.cpuAddr      (cpuAddr),
	.cpuU         (cpuU),
	.cpuL         (cpuL),
	.cpustate     (cpustate),
	.cpuCS        (cpuCS),
	.cpuRD        (cpuRD),
	.ramready     (ramready),
	.chipWR       (chipWR),
	.chipAddr     (chipAddr),
	.chipU        (chipU),
	.chipL        (chipL),
	.chipRW       (chipRW),
	.chipDMA      (chipDMA),
	.chipRD       (chipRD),
	.chip48       (chip48),
	.chip32       (chip32),
	.chipWR2      (chipWR2),
	.chipRD2      (chipRD2)
);

/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// generation maps: one entry per four-word group, two bits per word {high byte, low byte}; chip and CPU windows

localparam [2:0] P_CLR = 3'd0, P_FILL = 3'd1, P_MIX = 3'd2, P_MEND = 3'd3, P_SW = 3'd4, P_VER = 3'd5;
reg  [2:0] phase = P_CLR;
assign phase_out = phase;
wire       cpu_owns = (phase == P_MIX) || (phase == P_MEND);   // the CPU engine has umap's ports

reg  [12:0] k_ra = 13'd0, k_wa = 13'd0, u_ra = 13'd0, u_wa = 13'd0;
reg   [7:0] k_wd = 8'd0, u_wd = 8'd0;
reg         k_we = 1'b0, k_wu = 1'b0, u_we = 1'b0;
reg   [7:0] cm_q = 8'd0, um_q = 8'd0;
reg   [7:0] cmap [0:8191];
reg   [7:0] umap [0:8191];
wire [12:0] um_ra = cpu_owns ? u_ra : k_ra;
wire [12:0] um_wa = cpu_owns ? u_wa : k_wa;
wire  [7:0] um_wd = cpu_owns ? u_wd : k_wd;
wire        um_we = cpu_owns ? u_we : (k_we & k_wu);
always @(posedge clk) begin
	if (k_we & ~k_wu) cmap[k_wa] <= k_wd;
	cm_q <= cmap[k_ra];
end
always @(posedge clk) begin
	if (um_we) umap[um_wa] <= um_wd;
	um_q <= umap[um_ra];
end

/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// per window: clear the cache, fill both windows, mixed traffic, CPU drained, (a region switch), verify both

reg [16:0] pcnt = 17'd0;
reg [15:0] fcnt = 16'd0, vcnt = 16'd0;
reg  [7:0] win = 8'd0;
reg [31:0] seed = 32'h0bad_5eed;
reg        after_sw = 1'b0;
reg [READY_LOG2-1:0] rdy_cnt = '0;
reg  [1:0] q_s = 2'b00;
wire       ready = (&rdy_cnt) & ~q_s[1] & ~parked;
wire       cpu_idle;
reg        cpu_go = 1'b0;

always @(posedge clk) begin
	q_s <= {q_s[0], quiesce};
	if (~ctl_rst_n) rdy_cnt <= '0;
	else if (st == 4'd15 && ~&rdy_cnt) rdy_cnt <= rdy_cnt + 1'd1;
end

// the next slot's request: chosen at state 8, its map entry read at 9 (seen at 11), driven at 11, taken at 0
reg        n_op = 1'b0, n_wr = 1'b0, n_w32 = 1'b0, n_rd32 = 1'b0, n_umap = 1'b0, n_fill = 1'b0;
reg  [1:0] n_bs = 2'b00;            // {chipU, chipL} of a 16-bit write: 00 both bytes, 01 high, 10 low
reg [14:0] n_w = 15'd0;
reg  [7:0] n_win = 8'd0;
// expectations: n for the next slot, c for the slot running, p for the slot just done (checked at state 2)
reg        x_n = 1'b0, x_c = 1'b0, x_p = 1'b0, r32_n = 1'b0, r32_c = 1'b0, r32_p = 1'b0;
reg [63:0] e_n = 64'd0, e_c = 64'd0, e_p = 64'd0;
reg        sw_c = 1'b0, sw_p = 1'b0;

wire [23:0] n_a  = amap(n_win, n_w);
wire [23:0] n_a1 = amap(n_win, {n_w[14:2], n_w[1:0] + 2'd1});
wire [23:0] n_a2 = amap(n_win, {n_w[14:2], n_w[1:0] + 2'd2});
wire [23:0] n_a3 = amap(n_win, {n_w[14:2], n_w[1:0] + 2'd3});
wire  [7:0] n_q  = n_umap ? um_q : cm_q;
reg   [7:0] n_newq;
always @(*) begin
	n_newq = n_q;
	if (n_w32) n_newq[{n_w[1], 2'b00} +: 4] = ~n_q[{n_w[1], 2'b00} +: 4];
	else       n_newq[{n_w[1:0], 1'b0} +: 2] = n_q[{n_w[1:0], 1'b0} +: 2] ^ ~n_bs;
	if (n_fill) n_newq = 8'd0;
end

always @(posedge clk) begin
	k_we <= 1'b0;
	case (st)
	4'd8: begin
		n_op <= 1'b0; n_wr <= 1'b0; n_w32 <= 1'b0; n_rd32 <= 1'b0; n_fill <= 1'b0; n_umap <= 1'b0; n_bs <= 2'b00;
		n_win <= win;
		if (ready) case (phase)
			P_FILL: if (fcnt != FILL_N && pcnt[1:0] != 2'd3) begin   // one slot in four idle, for refresh
				n_op <= 1'b1; n_wr <= 1'b1; n_w32 <= 1'b1; n_fill <= 1'b1;
				n_umap <= fcnt[WUSE_LOG2 - 1];
				n_win <= fcnt[WUSE_LOG2 - 1] ? (win ^ 8'h80) : win;
				n_w <= {fcnt[13:0], 1'b0} & WMASK;
			end
			P_MIX: if (rnd[3:0] < 4'd11) begin
				n_op <= 1'b1;
				n_w <= rnd[30:16] & WMASK;
				case (rnd[6:4])
					3'd0, 3'd1, 3'd2: n_rd32 <= rnd[7];
					3'd3, 3'd4:       ;
					3'd5, 3'd6: begin n_wr <= 1'b1; n_bs <= (rnd[9:8] == 2'd3) ? 2'b00 : rnd[9:8]; end
					default: begin n_wr <= 1'b1; n_w32 <= 1'b1; n_w <= rnd[30:16] & WMASK & 15'h7FFE; end
				endcase
			end
			P_VER: if (vcnt != VER_N && pcnt[1:0] != 2'd3) begin
				n_op <= 1'b1; n_rd32 <= 1'b1;
				n_umap <= vcnt[WUSE_LOG2 - 2];
				n_win <= vcnt[WUSE_LOG2 - 2] ? (win ^ 8'h80) : win;
				n_w <= {vcnt[12:0], 2'b00} & WMASK;
			end
			default: ;
		endcase
	end
	4'd9: k_ra <= n_w[14:2];
	4'd11: begin
		chipDMA <= 1'b1; chipRW <= 1'b1; chip32 <= 1'b0; chipL <= 1'b1; chipU <= 1'b1;
		x_n <= 1'b0; r32_n <= 1'b0;
		if (n_op) begin
			chipAddr <= n_a;
			if (n_fill) begin
				if (phase == P_FILL) fcnt <= fcnt + 16'd1;
			end
			if (phase == P_VER) vcnt <= vcnt + 16'd1;
			if (n_wr) begin
				chipRW <= 1'b0;
				chip32 <= n_w32;
				{chipU, chipL} <= n_w32 ? 2'b00 : n_bs;
				chipWR  <= wval(n_a,  seed, gsel(n_newq, n_w[1:0])) ^ {{8{n_bs[1]}}, {8{n_bs[0]}}};  // masked bytes wrong
				chipWR2 <= wval(n_a1, seed, gsel(n_newq, n_w[1:0] + 2'd1));
				k_wa <= n_w[14:2]; k_wd <= n_newq; k_we <= 1'b1; k_wu <= n_umap;
			end else begin
				chipDMA <= 1'b0; chip32 <= n_rd32; chipL <= 1'b0; chipU <= 1'b0;
				x_n <= 1'b1; r32_n <= n_rd32;
				e_n <= {wval(n_a,  seed, gsel(n_q, n_w[1:0])),
				        wval(n_a1, seed, gsel(n_q, n_w[1:0] + 2'd1)),
				        wval(n_a2, seed, gsel(n_q, n_w[1:0] + 2'd2)),
				        wval(n_a3, seed, gsel(n_q, n_w[1:0] + 2'd3))};
			end
		end
	end
	4'd0: begin
		x_p <= x_c; r32_p <= r32_c; e_p <= e_c; sw_p <= sw_c;
		x_c <= x_n; r32_c <= r32_n; e_c <= e_n; sw_c <= after_sw;
	end
	default: ;
	endcase

	if (phase == P_CLR) begin fcnt <= 16'd0; vcnt <= 16'd0; end
	if (rst) begin
		chipDMA <= 1'b1; chipRW <= 1'b1; chip32 <= 1'b0; chipL <= 1'b1; chipU <= 1'b1;
		x_n <= 1'b0; x_c <= 1'b0; x_p <= 1'b0; n_op <= 1'b0;
	end
end

// the check, at state 2 of the slot after a read: chipRD from state 9, chip48 from 11-15, chipRD2 from 11
wire m0 = chipRD != e_p[63:48];
wire m1 = chip48[47:32] != e_p[47:32];
wire m2 = chip48[31:16] != e_p[31:16];
wire m3 = chip48[15:0]  != e_p[15:0];
wire m4 = r32_p && (chipRD2 != e_p[47:32]);
reg  cpu_bad = 1'b0, f_pal = 1'b0, f_ntsc = 1'b0, f_hang = 1'b0, hang = 1'b0;
assign failflags = {f_hang, f_ntsc, f_pal};
always @(posedge clk) begin
	if (st == 4'd2 && x_p && (m0 | m1 | m2 | m3 | m4)) begin
		failcount <= failcount + m0 + m1 + m2 + m3 + m4;
		if (m0) failphase[0] <= 1'b1;
		if (m1 | m2 | m3 | m4) failphase[1] <= 1'b1;
		if (sw_p) failphase[3] <= 1'b1;
		if (ntsc_s[1]) f_ntsc <= 1'b1; else f_pal <= 1'b1;
	end
	else if (cpu_bad) begin
		failcount <= failcount + 1'd1;
		failphase[2] <= 1'b1;
		if (ntsc_s[1]) f_ntsc <= 1'b1; else f_pal <= 1'b1;
	end
	if (hang) f_hang <= 1'b1;
	if (rst) begin failcount <= 32'd0; failphase <= 4'd0; f_pal <= 1'b0; f_ntsc <= 1'b0; f_hang <= 1'b0; end
end

// the phases, stepped at state 15
always @(posedge clk) begin
	drained <= (phase == P_SW);
	cache_rst <= (phase != P_CLR);
	if (st == 4'd15 && ready) begin
		pcnt <= pcnt + 1'd1;
		case (phase)
			P_CLR:  if (pcnt == 17'd63) begin pcnt <= 17'd0; phase <= P_FILL; end
			P_FILL: if (fcnt == FILL_N) begin pcnt <= 17'd0; phase <= P_MIX; cpu_go <= 1'b1; end
			P_MIX:  if (pcnt[MIX_LOG2-1:0] == {MIX_LOG2{1'b1}}) begin cpu_go <= 1'b0; phase <= P_MEND; pcnt <= 17'd0; end
			P_MEND: if (cpu_idle && pcnt >= 17'd64) begin
				pcnt <= 17'd0;
				if (drain_s[1]) phase <= P_SW; else begin phase <= P_VER; after_sw <= 1'b0; end
			end
			P_VER:  if (vcnt == VER_N) begin
				pcnt <= 17'd0; phase <= P_CLR; after_sw <= 1'b0;
				win <= win + 8'd1;
				if (win == 8'hFF) begin passcount <= passcount + 16'd1; seed <= seed + 32'h9E37_79B9; end
			end
			default: ;
		endcase
	end
	// the switch: the region controller has it until drain falls; ready then waits out ram1's reset and init
	if (phase == P_SW && ~drain_s[1]) begin phase <= P_VER; after_sw <= 1'b1; switches <= switches + 8'd1; pcnt <= 17'd0; end
	if (rst) begin
		phase <= P_CLR; pcnt <= 17'd0; win <= 8'd0; cpu_go <= 1'b0; after_sw <= 1'b0;
		passcount <= 16'd0; switches <= 8'd0;
	end
end

/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// the CPU: one access at a time through the cache in the CPU window, held until ramready, then a gap of 8-71 clocks

localparam [2:0] C_IDLE = 3'd0, C_MAP1 = 3'd1, C_MAP2 = 3'd2, C_ISSUE = 3'd3, C_REQ = 3'd4, C_GAP = 3'd5;
reg  [2:0] cs = C_IDLE;
reg [14:0] c_w = 15'd0;
reg  [1:0] c_kind = 2'd0;          // 0 instruction read, 1 data read, 2 write
reg  [1:0] c_bs = 2'b00;
reg [15:0] c_exp = 16'd0;
reg  [7:0] c_newq = 8'd0;
reg [15:0] c_tmo = 16'd0;
reg  [6:0] c_gap = 7'd0;
assign cpu_idle = (cs == C_IDLE);
wire [23:0] c_a = amap(win ^ 8'h80, c_w);
wire  [1:0] c_g = gsel(um_q, c_w[1:0]);

always @(posedge clk) begin
	u_we <= 1'b0;
	cpu_bad <= 1'b0;
	hang <= 1'b0;
	case (cs)
		C_IDLE: if (cpu_go && ready) begin
			c_w <= rnd[24:10] & WMASK;
			c_kind <= (rnd[1:0] == 2'd3) ? 2'd2 : {1'b0, rnd[1] & ~rnd[0]};
			c_bs <= (rnd[3:2] == 2'd3) ? 2'b00 : rnd[3:2];
			cs <= C_MAP1;
		end
		C_MAP1: begin u_ra <= c_w[14:2]; cs <= C_MAP2; end
		C_MAP2: cs <= C_ISSUE;
		C_ISSUE: begin
			cpuAddr  <= c_a;
			cpustate <= (c_kind == 2'd2) ? 2'd3 : (c_kind == 2'd1) ? 2'd2 : 2'd0;
			{cpuU, cpuL} <= (c_kind == 2'd2) ? c_bs : 2'b00;
			c_exp  <= wval(c_a, seed, c_g);
			cpuWR  <= wval(c_a, seed, c_g ^ ~c_bs) ^ {{8{c_bs[1]}}, {8{c_bs[0]}}};
			c_newq <= um_q;
			if (c_kind == 2'd2) c_newq[{c_w[1:0], 1'b0} +: 2] <= c_g ^ ~c_bs;
			cpuCS <= 1'b1;
			c_tmo <= 16'd0;
			cs <= C_REQ;
		end
		C_REQ: begin
			c_tmo <= c_tmo + 16'd1;
			if (ramready) begin
				cpuCS <= 1'b0;
				if (c_kind == 2'd2) begin u_wa <= c_w[14:2]; u_wd <= c_newq; u_we <= 1'b1; end
				else if (cpuRD != c_exp) cpu_bad <= 1'b1;
				c_gap <= {1'b0, rnd[5:0]} + 7'd8;
				cs <= C_GAP;
			end
			else if (&c_tmo) begin cpuCS <= 1'b0; hang <= 1'b1; c_gap <= 7'd8; cs <= C_GAP; end
		end
		C_GAP: if (c_gap != 7'd0) c_gap <= c_gap - 7'd1; else cs <= C_IDLE;
		default: cs <= C_IDLE;
	endcase
	if (rst) begin cs <= C_IDLE; cpuCS <= 1'b0; end
end

endmodule

// The region (de25/TESTER.md): mode 0 or 3 switches every SW_CLKS clocks, 1 holds PAL, 2 NTSC; each switch waits for
// the engine to drain, then for de25/rtl/pll.sv to finish (its state 0, the select moved, locked).
module mm_sdt_region #(
	parameter integer SW_CLKS = 200000000,  // 4 s of CLK_50M
	parameter integer TMO_CLKS = 100000000  // 2 s: a drain or a switch that takes longer is a hang
)
(
	input  wire       clk,       // CLK_50M
	input  wire [1:0] mode,      // any domain
	input  wire       restart,
	input  wire       drained,   // the engine's, any domain
	input  wire [7:0] pll_st,    // de25/rtl/pll.sv's status {state, sel, ena, locks}
	input  wire       locked,
	output reg        ntsc = 1'b0,
	output reg        drain = 1'b0,
	output reg        sw_hang = 1'b0
);
reg  [1:0] mode_m = 2'd0, mode_s = 2'd0, drained_s = 2'b00;
reg        tgt = 1'b0;
reg  [1:0] rs = 2'd0;
reg [27:0] t = 28'd0;
always @(posedge clk) begin
	mode_m <= mode;
	mode_s <= mode_m;
	drained_s <= {drained_s[0], drained};
	t <= t + 28'd1;
	case (rs)
		2'd0: if ((mode_s == 2'd1 && ntsc) || (mode_s == 2'd2 && ~ntsc) || (mode_s[1] == mode_s[0] && t >= SW_CLKS)) begin
			tgt <= mode_s[1] ^ mode_s[0] ? mode_s[1] : ~ntsc;
			drain <= 1'b1; t <= 28'd0; rs <= 2'd1;
		end
		2'd1: if (drained_s[1]) begin ntsc <= tgt; t <= 28'd0; rs <= 2'd2; end
		      else if (t >= TMO_CLKS) begin sw_hang <= 1'b1; drain <= 1'b0; t <= 28'd0; rs <= 2'd0; end
		2'd2: if (pll_st[7:5] == 3'd0 && pll_st[4] == ntsc && locked && t >= 28'd1000) begin
				drain <= 1'b0; t <= 28'd0; rs <= 2'd0;
			end
			else if (t >= TMO_CLKS) begin sw_hang <= 1'b1; drain <= 1'b0; t <= 28'd0; rs <= 2'd0; end
		default: rs <= 2'd0;
	endcase
	if (restart) sw_hang <= 1'b0;
end
endmodule

`default_nettype wire
