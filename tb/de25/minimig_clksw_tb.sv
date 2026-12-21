// SPDX-License-Identifier: GPL-3.0-or-later
// The region switch (de25/rtl/pll.sv) with its selectors, Minimig.sv's reset and reset_d, amiga_clk and the S1
// SDRAM controller on its model, under live chipset and CPU traffic (tb/de25/minimig_clksw.sh).
`timescale 1ps/1ps
module minimig_clksw_tb;
parameter integer SWITCHES = 6;
parameter integer VID_START = 1234;     // the NTSC PLL's phase against the PAL one
parameter integer P_PS = 6000;          // SDRAM clock phase (both PLLs)
parameter integer T_CO = 2000, T_IN = 2000;
parameter integer SEED = 1;
parameter integer LONG_DRAIN = 1;       // every third switch waits 28.6 us for DDR (the scaler's worst hold)

defparam u.pll_core.P = P_PS;
defparam u.pll_vid.P = P_PS;
defparam u.pll_vid.START = VID_START;

integer seed = SEED;
reg clk50 = 0;
initial forever #10000 clk50 = ~clk50;

reg  ntsc_req = 0, ext_rst = 0, ddr_idle = 0;
wire clk_114, clk_sys, clk_sd, quiesce, locked, parked;
wire [7:0] status;
pll u(.refclk(1'b0), .permit_cal(1'b1), .refclk_ntsc(1'b0), .rst_ntsc(1'b0), .clk_fab(clk50), .rst(1'b0),
	.ntsc(ntsc_req), .parked(parked), .ddr_idle(ddr_idle), .quiesce(quiesce), .outclk_0(clk_114), .outclk_1(clk_sys),
	.outclk_2(clk_sd), .locked(locked), .status(status));

// Minimig.sv's reset and reset_d; the async set is level-sensitive in hardware, so it starts set here
wire reset = ~locked | ext_rst;
reg reset_d = 1'b0, rs = 1'b0;
reg [7:0] reset_s = 8'hFF;
always @(posedge clk_sys, posedge reset) begin
	if(reset) reset_s <= '1;
	else begin
		reset_s <= reset_s << 1;
		rs <= reset_s[7];
		reset_d <= rs;
	end
end

wire clk7_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk aclk(.clk_28(clk_sys), .clk7_en(clk7_en), .clk7n_en(), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.reset_n(~reset));

reg  [24:1] chipAddr = 0, cpuAddr = 0;
reg         chipL = 1, chipU = 1, chipRW = 1, chipDMA = 1, cpuCS = 0, cpuL = 0, cpuU = 0, cache_inh = 0;
reg  [15:0] chipWR = 0, cpuWR = 0;
reg   [1:0] cpustate = 1;
wire [15:0] chipRD, chipRD2, cpuRD;
wire [47:0] chip48;
wire        ramready;
wire [12:0] sa; wire [1:0] sba, sdqm; wire scs, swe, sras, scas;
wire [15:0] sdq, sdq_m;
sdram_ctrl s1(.sysclk(clk_114), .c_7m(c1), .reset_n(~reset_d), .cache_rst(~reset_d), .cache_inhibit(cache_inh),
	.cpu_cache_ctrl(4'b0001), .dcache_sw_en(1'b1), .sd_addr(sa), .sd_ba(sba), .sd_cs(scs), .sd_we(swe),
	.sd_ras(sras), .sd_cas(scas), .sd_dqm(sdqm), .sd_data(sdq), .sd_clk(), .sd_cke(),
	.chipAddr(chipAddr), .chipL(chipL), .chipU(chipU), .chipRW(chipRW), .chipDMA(chipDMA), .chipWR(chipWR),
	.chipRD(chipRD), .chip48(chip48), .chip32(1'b0), .chipWR2(16'h0), .chipRD2(chipRD2),
	.cpuAddr(cpuAddr), .cpuCS(cpuCS), .cpustate(cpustate), .cpuL(cpuL), .cpuU(cpuU), .cpuWR(cpuWR),
	.cpuRD(cpuRD), .ramready(ramready), .quiesce(quiesce), .parked(parked));
wire #(T_CO) d_cs = scs, d_ras = sras, d_cas = scas, d_we = swe;
wire [12:0] #(T_CO) d_a = sa;
wire [1:0] #(T_CO) d_ba = sba, d_dqm = sdqm;
assign #(T_CO) sdq_m = s1.dq_oe ? s1.dq_out : 16'hzzzz;
minimig_sdram_model #(.NAME("S1")) m(.clk(clk_sd), .cs_n(d_cs), .ras_n(d_ras), .cas_n(d_cas), .we_n(d_we),
	.ba(d_ba), .a(d_a), .dqm(d_dqm), .dq(sdq_m));
assign #(T_IN) sdq = m.dq_en ? m.dq_drv : 16'hzzzz;

// ---- the window: 8 rows x 1024 words; the chipset writes rows 0-3, the CPU rows 4-7, both read all
reg  [15:0] shadow [0:8191];
reg         valid [0:8191];
reg         pend [0:8191];
time        t_commit [0:8191];
integer     i;
initial for (i = 0; i < 8192; i = i + 1) begin valid[i] = 0; pend[i] = 0; t_commit[i] = 0; end
function [24:1] waddr(input [12:0] w); waddr = {w[12:10], 3'b000, w[12:10], 5'b00000, w[9:0]}; endfunction
function [12:0] widx(input [24:1] a); widx = {a[24:22], a[10:1]}; endfunction
task automatic put(input [12:0] w, input [15:0] d, input l_n, input u_n); begin
	if (!valid[w]) shadow[w] = 16'hxxxx;
	if (!l_n) shadow[w][7:0] = d[7:0];
	if (!u_n) shadow[w][15:8] = d[15:8];
	valid[w] = (^shadow[w] !== 1'bx);
	t_commit[w] = $time;
end endtask

// commits, seen where the controller takes them (slot state 0)
integer chip_commits = 0, cpu_commits = 0;
always @(posedge clk_114) if (s1.init_done && s1.sdram_state == 0) begin
	if (s1.chip_req && !chipRW) begin put(widx(chipAddr), chipWR, chipL, chipU); chip_commits = chip_commits + 1; end
	else if (!s1.chip_req && s1.write_req && !s1.hold) begin
		put(widx(s1.writeAddr), s1.writeDat, s1.write_dqm[0], s1.write_dqm[1]);
		pend[widx(s1.writeAddr)] = 0; cpu_commits = cpu_commits + 1;
	end
end
always @(posedge reset_d) for (i = 0; i < 8192; i = i + 1) pend[i] = 0;

// ---- traffic: only while the core is out of reset (Minimig's chipset and 68k restart after reset_d)
wire live = !reset && reset_d === 1'b0 && s1.init_done;
reg  stop = 0;
integer rnd, chip_rd = 0, chip_wr = 0;
always @(posedge clk_sys) if (clk7_en) begin
	chipDMA <= 1; chipRW <= 1; chipL <= 1; chipU <= 1;
	rnd = $random(seed);
	if (live && !stop && rnd[3:0] < 4'd10) begin
		chipWR <= $random(seed);
		if (rnd[4]) begin
			chipAddr <= waddr({1'b0, rnd[6:5], rnd[16:7]}); chipRW <= 0;
			chipL <= rnd[17]; chipU <= rnd[18] & ~rnd[17]; chip_wr = chip_wr + 1;
		end else begin
			chipAddr <= waddr(rnd[19:7]); chipDMA <= 0; chipL <= 0; chipU <= 0; chip_rd = chip_rd + 1;
		end
	end
end

integer cpu_rd = 0, cpu_wr = 0, checks = 0, bad = 0, sweep = 0;
reg [12:0] cw;
reg        sweeping = 0;
integer    sw_i = 0;
always @(posedge clk_sys) begin
	if (cpuCS) begin
		if (reset) cpuCS <= 0;                    // the 68k is reset with the core
		else if (ramready) begin
			cpuCS <= 0;
			if (cpustate == 3) pend[widx(cpuAddr)] = 1;
			else if (valid[widx(cpuAddr)] && !pend[widx(cpuAddr)] && $time - t_commit[widx(cpuAddr)] > 400000) begin
				checks = checks + 1;
				if (cpuRD !== shadow[widx(cpuAddr)]) begin
					bad = bad + 1;
					if (bad <= 10) $display("FAIL read %h: %h, wrote %h at %0t", cpuAddr, cpuRD, shadow[widx(cpuAddr)], $time);
				end
			end
		end
	end
	else if (live && sweeping) begin
		while (sw_i < 8192 && !valid[sw_i]) sw_i = sw_i + 1;
		if (sw_i < 8192) begin
			cpuCS <= 1; cpustate <= 2; cpuAddr <= waddr(sw_i); {cpuU, cpuL} <= 2'b00; sw_i = sw_i + 1; sweep = sweep + 1;
		end
	end
	else if (live && !stop) begin
		rnd = $random(seed);
		if (rnd[1:0] != 0) begin
			cpuCS <= 1;
			if (rnd[2]) begin
				cw = {1'b1, rnd[4:3], rnd[14:5]};
				cpustate <= 3; cpuAddr <= waddr(cw); cpuWR <= $random(seed);
				{cpuU, cpuL} <= rnd[15] ? {rnd[16], ~rnd[16]} : 2'b00; cpu_wr = cpu_wr + 1;
			end else begin
				cpustate <= rnd[3] ? 2'd2 : 2'd0; cpuAddr <= waddr(rnd[17:5]); {cpuU, cpuL} <= 2'b00; cpu_rd = cpu_rd + 1;
			end
		end
	end
end

// ---- the DDR side's drain (ddram_ctrl's ddr_idle): random, every third switch the long one
integer drains = 0, dwait = 0;
reg [1:0] q114 = 0;
always @(posedge clk_114) begin
	q114 <= {q114[0], quiesce};
	if (!q114[1]) begin ddr_idle <= 0; dwait = -1; end
	else if (dwait < 0) begin
		drains = drains + 1;
		dwait = (LONG_DRAIN && drains % 3 == 0) ? 3250 : $unsigned($random(seed)) % 64;
	end
	else if (dwait == 0) ddr_idle <= 1;
	else dwait = dwait - 1;
end

// ---- checks
// (a) the select moves only inside the core reset, with both memories parked
integer sel_moves = 0, sel_bad = 0;
always @(u.sel) if ($time > 0) begin
	sel_moves = sel_moves + 1;
	if (!(reset && quiesce && parked && ddr_idle)) begin
		sel_bad = sel_bad + 1;
		$display("FAIL select moved: reset %b quiesce %b parked %b ddr_idle %b at %0t", reset, quiesce, parked, ddr_idle, $time);
	end
end
// (b) no runt phase on any output outside the core reset, none on the SDRAM clock while a bank may be open;
//     and the new clock ran (32 clk_sys cycles) before the core reset falls
time t0h = 0, t0l = 0, t1h = 0, t1l = 0, t2h = 0, t2l = 0;
integer runts = 0, runts_rst = 0, ran = 0, early = 0;
task automatic ph(input time w, input integer half, input integer critical); begin
	if (w < half * 9 / 10) begin
		if (critical) begin runts = runts + 1; if (runts <= 10) $display("FAIL runt %0d ps (half %0d) at %0t", w, half, $time); end
		else runts_rst = runts_rst + 1;
	end
end endtask
wire crit = !reset && reset_d === 1'b0;
always @(posedge clk_114) begin if (t0l) ph($time - t0l, 4365, crit); t0h = $time; end
always @(negedge clk_114) begin if (t0h) ph($time - t0h, 4365, crit); t0l = $time; end
always @(posedge clk_sys) begin if (t1l) ph($time - t1l, 4 * 4365, crit); t1h = $time; ran = ran + 1; end
always @(negedge clk_sys) begin if (t1h) ph($time - t1h, 4 * 4365, crit); t1l = $time; end
always @(posedge clk_sd) begin if (t2l) ph($time - t2l, 4365, crit | !parked); t2h = $time; end
always @(negedge clk_sd) begin if (t2h) ph($time - t2h, 4365, crit | !parked); t2l = $time; end
always @(u.sel) ran = 0;
always @(negedge reset) if (sel_moves > 0 && ran < 32) begin
	early = early + 1; $display("FAIL core reset fell %0d clk_sys cycles after the select", ran);
end
// (c) no SDRAM command while parked
integer cmd_parked = 0;
always @(posedge clk_114) if (parked && !scs && {sras, scas, swe} != 3'b111) cmd_parked = cmd_parked + 1;
// (d) clk_sys rises with clk_114, and the controller's slot counter meets c1 (no resync once settled)
time t114 = 0;
integer skew = 0, resync = 0, settle = 0;
always @(posedge clk_114) t114 = $time;
always @(posedge clk_sys) #1 if (crit && t114 != $time - 1) skew = skew + 1;
always @(posedge clk_sys) settle = (reset || reset_d !== 1'b0) ? 0 : settle + 1;
always @(posedge clk_114) if (settle > 64 && ~s1.old_7m & c1 && s1.sdram_state != 15) resync = resync + 1;

// ---- the run: half the switches by the chipset's latch with traffic live (a RESET instruction), half inside
//      Main's user reset (RST_USR) with the region changed during it
integer n = 0, wrong = 0, sm = 0;
initial begin
	wait (live);
	repeat (20000) @(posedge clk_sys);
	for (n = 0; n < SWITCHES; n = n + 1) begin
		repeat ($unsigned($random(seed)) % 3000) @(posedge clk_sys);
		sm = sel_moves;
		if (n % 2 == 0) begin
			@(posedge clk_sys) ntsc_req <= ~ntsc_req;
		end else begin
			@(posedge clk_sys) ext_rst <= 1;
			repeat (200 + $unsigned($random(seed)) % 200) @(posedge clk_sys);
			ntsc_req <= ~ntsc_req;
			repeat ($unsigned($random(seed)) % 4000) @(posedge clk50);
			ext_rst <= 0;
		end
		wait (sel_moves > sm);
		wait (u.st == 0 && !quiesce && !ext_rst);
		wait (live);
		if (u.sel !== ntsc_req) wrong = wrong + 1;
		repeat (20000) @(posedge clk_sys);
	end
	stop = 1;
	repeat (100) @(posedge clk_sys);
	cache_inh = 1; sweeping = 1;
	wait (sw_i >= 8192 && !cpuCS);
	repeat (20) @(posedge clk_sys);
	$display("minimig_clksw: VID_START %0d P %0d: %0d switches, select moved %0d, chip %0d rd %0d wr (%0d commits), cpu %0d rd %0d wr (%0d commits)",
		VID_START, P_PS, SWITCHES, sel_moves, chip_rd, chip_wr, chip_commits, cpu_rd, cpu_wr, cpu_commits);
	$display("minimig_clksw: %0d read checks + %0d swept, %0d bad; runts live %0d in reset %0d; early release %0d; cmds parked %0d; skew %0d resync %0d; sdram errors %0d",
		checks, sweep, bad, runts, runts_rst, early, cmd_parked, skew, resync, m.errors);
	if (sel_bad == 0 && sel_moves == SWITCHES && bad == 0 && runts == 0 && early == 0 && cmd_parked == 0 && skew == 0 &&
	    resync == 0 && m.errors == 0 && wrong == 0 && checks > 1000 && sweep > 2000)
		$display("PASS minimig_clksw");
	else $display("FAILED minimig_clksw: select %0d/%0d wrong region %0d", sel_bad, sel_moves, wrong);
	$finish;
end
initial begin #(64'd400_000_000_000); $display("FAILED minimig_clksw: timeout (state %0d)", u.st); $finish; end
endmodule
