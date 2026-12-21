// SPDX-License-Identifier: GPL-3.0-or-later
// MR3b: a Kickstart upload while DDRAM2 calibrates, from userio's 0xF0 to WRITEs at the SDRAM's pins, with SELF_HOLD
// (1) or the default shell (0) (tb/de25/minimig_mr3.sh, de25/ROUTEA-NOTES.md "MR3").
`timescale 1ps/1ps
module minimig_mr3_tb;
parameter integer SELF_HOLD = 1;
parameter integer GAP = 5;
parameter integer T114 = 8810;
parameter integer CAL_US = 1500;        // DDRAM2_BUSY high from power-up for this long
parameter integer SEED = 1;
integer seed = SEED;

reg clk_114 = 0, clk_sys = 0;
initial forever #(T114/2) clk_114 = ~clk_114;
initial forever #(T114*2) clk_sys = ~clk_sys;
reg clk_sd = 0;
always @(clk_114) clk_sd <= #(6000) clk_114;

// ---- the shell and Minimig.sv's resets: emu RESET, reset_d, and (SELF_HOLD) the hold from DDRAM2_BUSY's first fall
reg  ddram2_busy = 1, por = 1;
initial begin #(64'd2_000_000); por = 0; #(64'd1_000_000 * CAL_US); ddram2_busy = 0; end
wire emu_reset = por | (SELF_HOLD ? 1'b0 : ddram2_busy);
wire reset = emu_reset;                                  // ~locked is 0: the clocks run
reg  reset_d = 1'b0, rs = 1'b0;
reg  [7:0] reset_s = 8'hFF;
always @(posedge clk_sys, posedge reset) begin
	if(reset) reset_s <= '1;
	else begin
		reset_s <= reset_s << 1;
		rs <= reset_s[7];
		reset_d <= rs;
	end
end
reg       cram_seen = 1'b0;
always @(posedge clk_114) if (~ddram2_busy) cram_seen <= 1'b1;
reg [1:0] cram_s = 2'b00;
always @(posedge clk_sys) cram_s <= {cram_s[0], cram_seen};
wire      cram_hold = SELF_HOLD ? ~cram_s[1] : 1'b0;
wire      cpu_rst_mm = 1'b0;                             // Main's RST_CPU|HLT during the upload
wire      cpu_rst = cpu_rst_mm & ~cram_hold;
wire      paula_reset = reset_d | cram_hold;

wire clk7_en, clk7n_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk aclk(.clk_28(clk_sys), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .c1(c1), .c3(c3), .cck(cck), .eclk(eclk),
	.reset_n(~reset));

// ---- the link and userio
reg  [15:0] din = 0;
reg         strobe = 0, uio = 0;
wire        io_wait, host_cs, host_we, host_ack, cpuhlt;
wire [23:0] host_adr;
wire  [1:0] host_bs;
wire [15:0] host_wdat, host_rdat;
userio uio_i(.clk(clk_sys), .reset(reset_d), .clk7_en(clk7_en), .reg_address_in(8'd0), .data_in(16'd0), .data_out(),
	.pot_cnt_en(1'b0), ._fire0(), ._fire1(), ._fire0_dat(1'b1), ._fire1_dat(1'b1), ._joy1(16'hFFFF), ._joy2(16'hFFFF),
	.joy_ana1(16'd0), .joy_ana2(16'd0), .mouse_btn(3'd0), .kms_level(1'b0), .kbd_mouse_type(2'd0), .kbd_mouse_data(8'd0),
	.aud_mix(), .IO_ENA(uio), .IO_STROBE(strobe), .IO_WAIT(io_wait), .IO_DIN(din), .memory_config(),
	.chipset_config(), .floppy_config(), .floppy_ext_drive(), .user_port_mode(), .snac_port(), .snac_af(), .scanline(),
	.ar(), .blver(), .ide_config(), .cpu_config(), .cache_config(), .bootrom(), .usrrst(), .cpurst(), .cpuhlt(cpuhlt),
	.host_cs(host_cs), .host_adr(host_adr), .host_we(host_we), .host_bs(host_bs), .host_wdat(host_wdat),
	.host_rdat(host_rdat), .host_ack(host_ack));

// ---- the bus: bridge (68k halted), gary, bank mapper, SRAM bridge, chipdma_arb
wire        hwr, lwr, rd, rd_cyc, long_en, _dtack, dbs, xbs, bls;
wire [23:1] a_out, ram_address_out;
wire [15:0] d_out, data, ram_data_in, ram_data_out, gary_cpu_in, ramdata_in;
minimig_m68k_bridge br(.clk(clk_sys), .clk7_en(clk7_en), .clk7n_en(clk7n_en), .c1(c1), .c3(c3), .cck(cck),
	.eclk(eclk), .vpa(1'b0), .dbr(1'b0), .dbs(dbs), .xbs(xbs), .nrdy(1'b0), .bls(bls), .blit_nasty(1'b0),
	.memory_config(4'd0), ._as(1'b1), ._lds(1'b1), ._uds(1'b1), .r_w(1'b1), .cpu_long(1'b0), .long_en(long_en),
	._dtack(_dtack), .rd(rd), .rd_cyc(rd_cyc), .hwr(hwr), .lwr(lwr), .address(23'd0), .address_out(a_out),
	.cpudatain(16'd0), .data(data), .data_out(d_out), .data_in(gary_cpu_in), ._cpu_reset(cpu_rst), .cpu_halt(1'b1),
	.host_cs(host_cs), .host_adr(host_adr[23:1]), .host_we(host_we), .host_bs(host_bs), .host_wdat(host_wdat),
	.host_rdat(host_rdat), .host_ack(host_ack));
wire        ram_rd, ram_hwr, ram_lwr, sel_reg, sel_kick, sel_kick1mb, sel_kick256kmirror;
wire  [3:0] sel_chip;
wire  [2:0] sel_slow;
gary gary_i(.cpu_address_in(a_out), .dma_address_in(20'd0), .ram_address_out(ram_address_out), .cpu_data_out(d_out),
	.cpu_data_in(gary_cpu_in), .custom_data_out(16'd0), .custom_data_in(), .ram_data_out(ram_data_out),
	.ram_data_in(ram_data_in), .a1k(1'b0), .bootrom(1'b0), .clk(clk_sys), .reset(reset_d), .cpu_rd(rd), .cpu_hwr(hwr),
	.cpu_lwr(lwr), .cpu_hlt(1'b1), .ovl(1'b1), .dbr(1'b0), .dbwe(1'b0), .dbs(dbs), .xbs(xbs), .memory_config(4'd0),
	.ecs(1'b0), .hdc_ena(1'b0), .a2065_ena(1'b0), .a2065_base(8'd0), .toccata_ena(1'b0), .toccata_base(8'd0),
	.cdtv_base(8'd0), .cdtv_mode(1'b0), .ar_on(1'b0), .ram_rd(ram_rd), .ram_hwr(ram_hwr), .ram_lwr(ram_lwr),
	.sel_reg(sel_reg), .sel_chip(sel_chip), .sel_slow(sel_slow), .sel_kick(sel_kick), .sel_kick1mb(sel_kick1mb),
	.sel_kick256kmirror(sel_kick256kmirror), .sel_cia(), .sel_cia_a(), .sel_cia_b(), .sel_rtg(), .sel_rtc(),
	.sel_ide(), .sel_gayle(), .sel_toccata(), .sel_a2065(), .sel_cdtv(), .sel_cdtv_nvram(), .sel_cdtv_card(),
	.rom_readonly());
wire  [7:0] bank;
minimig_bankmapper bm(.chip0(sel_chip[0]), .chip1(sel_chip[1]), .chip2(sel_chip[2]), .chip3(sel_chip[3]),
	.slow0(sel_slow[0]), .slow1(sel_slow[1]), .slow2(sel_slow[2]), .kick(sel_kick), .kick1mb(sel_kick1mb),
	.kick256kmirror(sel_kick256kmirror), .cart(1'b0), .memory_config(2'd0), .bank(bank));
wire        _ram_bhe, _ram_ble, _ram_we, _ram_oe;
wire [22:1] ram_address;
wire [15:0] ram_data;
minimig_sram_bridge sb(.clk(clk_sys), .c1(c1), .c3(c3), .bank(bank), .address_in(ram_address_out),
	.data_in(ram_data_in), .data_out(ram_data_out), .rd(ram_rd), .hwr(ram_hwr), .lwr(ram_lwr), ._bhe(_ram_bhe),
	._ble(_ram_ble), ._we(_ram_we), ._oe(_ram_oe), .address(ram_address), .data(ram_data), .ramdata_in(ramdata_in));
wire [24:1] arb_addr;
wire        arb_l, arb_u, arb_rw, arb_dma, arb_long;
wire [15:0] arb_wr, arb_wr2;
chipdma_arb arb(.clk(clk_sys), .reset(reset_d), .c_7m(c1), .chip_in_addr({1'b0, ram_address}), .chip_in_l(_ram_ble),
	.chip_in_u(_ram_bhe), .chip_in_rw(_ram_we), .chip_in_dma(_ram_oe), .chip_in_wr(ram_data), .chip_in_long(1'b0),
	.chip_in_wr2(16'd0), .akiko_dma_req(1'b0), .akiko_dma_we(1'b0), .akiko_dma_baddr(24'd0), .akiko_dma_wbyte(8'd0),
	.akiko_dma_rbyte(), .akiko_dma_ack(), .akiko_arm(), .cdtv_dma_req(1'b0), .cdtv_dma_we(1'b0), .cdtv_dma_baddr(32'd0),
	.cdtv_dma_wbyte(8'd0), .cdtv_dma_rbyte(), .cdtv_dma_ack(), .chip_out_addr(arb_addr), .chip_out_l(arb_l),
	.chip_out_u(arb_u), .chip_out_rw(arb_rw), .chip_out_dma(arb_dma), .chip_out_wr(arb_wr), .chip_out_long(arb_long),
	.chip_out_wr2(arb_wr2), .chip_in_rd(ramdata_in), .z2ram_ena(1'b0), .z3ram_base0(5'd0), .z3ram_ena0(1'b0),
	.z3ram_base1(4'd0), .z3ram_ena1(1'b0), .ddr_out_addr(), .ddr_out_l(), .ddr_out_u(), .ddr_out_we(), .ddr_out_cs(),
	.ddr_out_wr(), .ddr_in_ack(1'b0), .ddr_in_rd(16'd0));

// ---- the S1 controller on its SDRAM model
wire [12:0] sa; wire [1:0] sba, sdqm; wire scs, swe, sras, scas, ramready, parked;
wire [15:0] sdq, sdq_m, cpuRD, chipRD2;
wire [47:0] chip48;
sdram_ctrl s1(.sysclk(clk_114), .c_7m(c1), .reset_n(~reset_d), .cache_rst(cpu_rst), .cache_inhibit(1'b0),
	.cpu_cache_ctrl(4'b0001), .dcache_sw_en(1'b1), .sd_addr(sa), .sd_ba(sba), .sd_cs(scs), .sd_we(swe),
	.sd_ras(sras), .sd_cas(scas), .sd_dqm(sdqm), .sd_data(sdq), .sd_clk(), .sd_cke(),
	.chipAddr(arb_addr), .chipL(arb_l), .chipU(arb_u), .chipRW(arb_rw), .chipDMA(arb_dma), .chipWR(arb_wr),
	.chipRD(ramdata_in), .chip48(chip48), .chip32(arb_long), .chipWR2(arb_wr2), .chipRD2(chipRD2),
	.cpuAddr(24'd0), .cpuCS(1'b0), .cpustate(2'd1), .cpuL(1'b1), .cpuU(1'b1), .cpuWR(16'd0),
	.cpuRD(cpuRD), .ramready(ramready), .quiesce(1'b0), .parked(parked));
wire #(2000) d_cs = scs, d_ras = sras, d_cas = scas, d_we = swe;
wire [12:0] #(2000) d_a = sa;
wire [1:0] #(2000) d_ba = sba, d_dqm = sdqm;
assign #(2000) sdq_m = s1.dq_oe ? s1.dq_out : 16'hzzzz;
minimig_sdram_model #(.NAME("S1")) m(.clk(clk_sd), .cs_n(d_cs), .ras_n(d_ras), .cas_n(d_cas), .we_n(d_we),
	.ba(d_ba), .a(d_a), .dqm(d_dqm), .dq(sdq_m));
assign #(2000) sdq = m.dq_en ? m.dq_drv : 16'hzzzz;

integer errors = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 10) $display("FAIL %s at %0t", s, $time);
end endtask

// ---- the words that land: WRITE commands at the SDRAM's pins, in order, all bytes
reg  [15:0] exp_d [0:65535];
integer     ne = 0, nl = 0, nl_cal = 0;
always @(posedge clk_sd) if (!d_cs && d_ras && !d_cas && !d_we) begin
	if (d_dqm !== 2'b00) fail("a landed word with a byte masked");
	if (nl < ne && sdq_m !== exp_d[nl]) fail($sformatf("landed word %0d: %h, sent %h", nl, sdq_m, exp_d[nl]));
	nl = nl + 1;
	if (ddram2_busy) nl_cal = nl_cal + 1;
end
// the hold: the 68k and Paula held until DDRAM2_BUSY first falls, and only then
integer hold_bad = 0;
always @(posedge clk_sys) if (!por && SELF_HOLD) begin
	if (ddram2_busy && (!cram_hold || !paula_reset)) hold_bad = hold_bad + 1;
	if (!ddram2_busy && cram_s[1] && cram_hold) hold_bad = hold_bad + 1;
end

// ---- the player (as minimig_fio_tb.sv)
integer lowrun = 1000;
always @(posedge clk_sys) if (strobe || io_wait) lowrun = 0; else lowrun = lowrun + 1;
task automatic word(input [15:0] w); begin
	while (lowrun < GAP) @(negedge clk_sys);
	din = w; strobe = 1;
	@(negedge clk_sys); strobe = 0;
end endtask
task automatic f0(input [23:0] a, input integer n); integer k; reg [15:0] w; begin
	@(negedge clk_sys); uio = 1; repeat (2) @(negedge clk_sys);
	word(16'h00F0); word({8'h00, a[7:0]}); word({8'h00, a[15:8]}); word({8'h00, a[23:16]}); word(16'h0000);
	for (k = 0; k < n; k = k + 1) begin
		if (k % 2 == 0) w[15:8] = $random(seed); else begin w[7:0] = $random(seed); exp_d[ne] = w; ne = ne + 1; end
		word({8'h00, k % 2 ? w[7:0] : w[15:8]});
	end
	while (lowrun < GAP) @(negedge clk_sys);
	uio = 0; repeat (3) @(negedge clk_sys);
end endtask

integer i, t_done;
initial begin
	#(64'd20_000_000);                     // the link is up 20 us after power-up; calibration is still running
	for (i = 0; i < 6; i = i + 1) f0(24'hF80000 + i * 256, 256);
	t_done = $time / 1000000;
	wait (!ddram2_busy);
	#(64'd50_000_000);
	$display("minimig_mr3: SELF_HOLD %0d: %0d words sent (done at %0d us, calibration %0d us), %0d landed (%0d during calibration); hold violations %0d; sdram errors %0d",
		SELF_HOLD, ne, t_done, CAL_US, nl, nl_cal, hold_bad, m.errors);
	if (SELF_HOLD) begin
		if (errors == 0 && nl == ne && nl_cal == ne && t_done < CAL_US && hold_bad == 0 && m.errors == 0 && ne > 700)
			$display("PASS minimig_mr3: the upload lands in SDRAM during calibration; the 68k and Paula held until DDRAM2 serves");
		else $display("FAILED minimig_mr3");
	end else begin
		if (nl == 0 && t_done < CAL_US) $display("PASS minimig_mr3: without SELF_HOLD the upload is lost (%0d of %0d landed)", nl, ne);
		else $display("FAILED minimig_mr3: %0d landed without SELF_HOLD", nl);
	end
	$finish;
end
initial begin #(64'd20_000_000_000); $display("FAILED minimig_mr3: timeout"); $finish; end
endmodule
