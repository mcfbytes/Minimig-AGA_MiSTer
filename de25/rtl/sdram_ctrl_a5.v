// SPDX-License-Identifier: GPL-3.0-or-later
// rtl/sdram_ctrl.v's S1 form for the DE25 (de25/SPEC.md 3.2, de25/SDRAM-S1.md): the DE10 slot, arbitration, cache,
// write buffer and forwarding, with a full-rate SDRAM bus: CL3, ACTIVE in state 1, READ/WRITE in state 4 (tRCD 3).
//
// Copyright (c) 2009/2011 Tobias Gubener; (C)2019 Alexey Melnikov (rtl/sdram_ctrl.v, GPL-3.0-or-later)
module sdram_ctrl #(
	parameter [3:0] CAP = 4'd7    // the state whose end captures the first read word (de25/SDRAM-S1.md: 7 or 8)
)
(
	// system
	input             sysclk,
	input             c_7m,
	input             reset_n,
	input             cache_rst,
	input             cache_inhibit,
	input       [3:0] cpu_cache_ctrl,
	input             dcache_sw_en,
	// sdram
	output reg [12:0] sd_addr,
	output reg  [1:0] sd_ba,
	output            sd_cs,
	output reg        sd_we,
	output reg        sd_ras,
	output reg        sd_cas,
	output reg  [1:0] sd_dqm,
	inout      [15:0] sd_data,
	output            sd_clk,
	output            sd_cke,
	// chip
	input      [24:1] chipAddr,
	input             chipL,
	input             chipU,
	input             chipRW,
	input             chipDMA,
	input      [15:0] chipWR,
	output reg [15:0] chipRD,
	output     [47:0] chip48,
	input             chip32,
	input      [15:0] chipWR2,
	output reg [15:0] chipRD2,
	// cpu
	input      [24:1] cpuAddr,
	input             cpuCS,
	input       [1:0] cpustate,
	input             cpuL,
	input             cpuU,
	input      [15:0] cpuWR,
	output     [15:0] cpuRD,
	output            ramready,
	// region switch (de25/SPEC.md 2.3): no new slot while quiesce, parked once the bus is idle and banks closed
	input             quiesce,
	output reg        parked
);

assign sd_cs = 0;
assign sd_cke = 1;
assign sd_clk = 0;            // SDRAM_CLK comes from the PLL's third output (de25_sdram_clk in Minimig.sv)

localparam [2:0]
	IDLE = 0,
	CHIP = 1,
	CPU_READCACHE = 2,
	CPU_WRITECACHE = 3;

reg  [3:0] sdram_state;
reg        old_7m;
reg  [3:0] initstate;
reg        init_done;
reg  [2:0] slot_type = IDLE;
reg        chipWE;
reg        p_act = 0;
reg        cache_fill;
reg [15:0] sdata_w;
reg        reset;

always @(posedge sysclk) begin
	reg [7:0] reset_cnt;
	if(!reset_n) begin
		reset_cnt     <= 0;
		reset         <= 0;
	end else begin
		if(reset_cnt == 170) begin
			if(sdram_state == 15) reset <= 1;
		end
		else begin
			reset_cnt <= reset_cnt + 8'd1;
		end
	end
end

wire ramsel = cpuCS & (~&cpustate | ~cpuU | ~cpuL);

// cpu cache
wire cache_rd_ack;
wire cache_wr_ack;
wire cache_req;
reg        a_wr2 = 0;
reg        a_rd2 = 0;
reg [15:0] datawr2;
reg        chipWE2 = 0;
reg        snoop2 = 0;
cpu_cache_new cpu_cache
(
	.clk              (sysclk),                // clock
	.rst              (!reset || !cache_rst),  // cache reset
	.cpu_cache_ctrl   (cpu_cache_ctrl),        // CPU cache control
	.ext_clear        (1'b0),
	.dcache_sw_en     (dcache_sw_en),
	.cache_inhibit    (cache_inhibit),         // cache inhibit
	.cpu_cs           (ramsel),                // cpu activity
	.cpu_adr          (cpuAddr),               // cpu address
	.cpu_bs           ({!cpuU, !cpuL}),        // cpu byte selects
	.cpu_we           (cpustate == 3),         // cpu write
	.cpu_ir           (cpustate == 0),         // cpu instruction read
	.cpu_dr           (cpustate == 2),         // cpu data read
	.cpu_dat_w        (cpuWR),                 // cpu write data
	.cpu_dat_r        (cpuRD),                 // cpu read data
	.cpu_ack          (cache_rd_ack),          // cpu acknowledge
	.wb_en            (cache_wr_ack),          // write enable
	.cpu_idle         (),
	.sdr_dat_r        (sdata_w),               // sdram read data
	.sdr_read_req     (cache_req),             // sdram read request from cache
	.sdr_read_ack     (cache_fill),            // sdram read acknowledge to cache
	.snoop_act        (chipWE | chipWE2),      // snoop act (write only - just update existing data in cache)
	.snoop_adr        (snoop2 ? {chipAddr[24:2], 1'b1} : chipAddr), // snoop address
	.snoop_dat_w      (snoop2 ? chipWR2 : chipWR), // snoop write data
	.snoop_bs         (snoop2 ? 2'b11 : {!chipU, !chipL}), // snoop byte selects
	.buf_ok           (1'b0),
	.buf_dat          (64'd0),
	.buf_take         (),
	.cpu_long         (1'b0),
	.cpu_dat_w_lo     (16'd0),
	.cpu_dat_hi       (),
	.cpu_ack_l        ()
);

always @ (posedge sysclk) begin
	cache_fill <= 0;

	if(init_done && slot_type == CPU_READCACHE) begin
		case(sdram_state)
		   CAP, 9, 11, 13: cache_fill <= 1;
		endcase
	end
end

// write buffer, enables CPU to continue while a write is in progress
reg        write_ena;
reg        write_req;
reg        write_ack;
reg  [1:0] write_dqm;
reg [24:1] writeAddr;
reg [15:0] writeDat;
reg        fwd_en = 1'b0;
reg  [1:0] fwd_pos;
reg [15:0] fwd_dat;
reg  [1:0] fwd_dqm;

always @ (posedge sysclk) begin
	reg  [1:0] write_state;

	if(~reset_n) begin
		write_req   <= 0;
		write_ena   <= 0;
		write_state <= 0;
	end else begin
		case(write_state)
			default:
				if(~write_ena && ramsel && cpustate == 3) begin
					writeAddr <= cpuAddr;
					writeDat  <= cpuWR;
					write_dqm <= {cpuU, cpuL};
					if(cache_wr_ack) begin
						write_req   <= 1;
						write_ena   <= 1;
						write_state <= 1;
					end
				end

			1: if(write_ack) begin
					write_req   <= 0;
					write_state <= 2;
				end

			2: if(!write_ack) begin
					write_state <= 0;
				end
		endcase

		if(~ramsel) write_ena <= 0;
	end
end

assign ramready = cache_rd_ack || write_ena;

//// chip line read ////
reg [15:0] chip48_1, chip48_2, chip48_3;

always @ (posedge sysclk) begin
	reg [15:0] sdata_chip;
	reg [15:0] m;
	// S1: the word the DE10 consumer sees at this state (de25/SDRAM-S1.md)

	sdata_chip = sdata_w;
	m = sdata_chip;
	if(fwd_en) begin
		if(!fwd_dqm[1]) m[15:8] = fwd_dat[15:8];
		if(!fwd_dqm[0]) m[7:0]  = fwd_dat[7:0];
	end
	if(slot_type == CHIP) begin
		case(sdram_state)
			 9: chipRD   <= (fwd_en && fwd_pos==2'd0) ? m : sdata_chip;
			11: begin
					chip48_1 <= (fwd_en && fwd_pos==2'd1) ? m : sdata_chip;
					if(a_rd2) chipRD2 <= (fwd_en && fwd_pos==2'd1) ? m : sdata_chip;
				end
			13: chip48_2 <= (fwd_en && fwd_pos==2'd2) ? m : sdata_chip;
			15: chip48_3 <= (fwd_en && fwd_pos==2'd3) ? m : sdata_chip;
		endcase
	end
end

assign chip48 = {chip48_1, chip48_2, chip48_3};



////////////////////////////////////////
// SDRAM control
////////////////////////////////////////

always @ (posedge sysclk) begin
	if(!reset) begin
		initstate <= 0;
		init_done <= 0;
	end else begin
		if (sdram_state == 15) begin
			if(~&initstate) initstate <= initstate + 1'd1;
			else init_done <= 1;
		end
	end
end

always @ (posedge sysclk) begin
	sdram_state <= sdram_state + 1'd1;
	old_7m <= c_7m;
	if(~old_7m & c_7m) sdram_state <= 0;
end

wire [3:0] next_state     = (~old_7m & c_7m) ? 4'd0 : sdram_state + 1'd1;
wire       next_init      = reset & (init_done | (sdram_state == 15 && &initstate));
wire [3:0] next_initstate = !reset ? 4'd0 : (sdram_state == 15 && ~&initstate) ? initstate + 1'd1 : initstate;

// quiesce: two flops from the region FSM; hold = no new slot (de25/SPEC.md 2.3)
reg  [1:0] quiesce_s;
reg        qslot = 0;         // the idle slot that closes every bank, then parked
always @(posedge sysclk) quiesce_s <= {quiesce_s[0], quiesce};
wire       hold     = quiesce_s[1] | parked;    // a release's first slot is idle: parked drops at its state 0

wire        chip_req = (~chipDMA | ~chipRW) & ~hold;
wire        act_chip = p_act & chip_req;
wire        act_cpu  = p_act & (write_req | cache_req) & ~hold;
wire        cpu_slot = p_act & ~chip_req;
wire [14:0] row      = (cpu_slot & write_req) ? writeAddr[24:10] : (cpu_slot & cache_req) ? cpuAddr[24:10] : chipAddr[24:10];

// read words: an input register at the pins, each word held after its slot (sdata_w below)
(* useioff = 1 *) reg [15:0] dq_q;
reg [15:0] dq_out;
reg        dq_oe = 0;
reg [15:0] w1, w2, w3, w0;
assign sd_data = dq_oe ? dq_out : 16'hZZZZ;

// the word the DE10 consumer reads at this state: word k is live in dq_q in state CAP+1+k, held in wk after it
always @(*) begin
	case(sdram_state)
		10, 11:  sdata_w = (sdram_state == CAP + 4'd2) ? dq_q : w1;
		12, 13:  sdata_w = (sdram_state == CAP + 4'd3) ? dq_q : w2;
		14, 15:  sdata_w = (sdram_state == CAP + 4'd4) ? dq_q : w3;
		default: sdata_w = (sdram_state == CAP + 4'd1) ? dq_q : w0;
	endcase
end

always @ (posedge sysclk) begin
	reg        cas_sd_cas;
	reg        cas_sd_we;
	reg  [1:0] cas_dqm;
	reg [15:0] datawr;
	reg  [9:0] casaddr;
	reg  [3:0] rcnt, rcnt_n;
	reg        refresh;

	dq_q <= sd_data;
	if(sdram_state == CAP + 4'd1) w0 <= dq_q;
	if(sdram_state == CAP + 4'd2) w1 <= dq_q;
	if(sdram_state == CAP + 4'd3) w2 <= dq_q;
	if(sdram_state == CAP + 4'd4) w3 <= dq_q;

	if(~sdram_state[0]) chipWE <= 0;
	if(sdram_state == 4) begin
		chipWE2 <= a_wr2;
		snoop2  <= a_wr2;
	end
	if(sdram_state == 6) chipWE2 <= 0;
	if(sdram_state == 8) snoop2  <= 0;

	// write data with no clock enable, so it packs into the I/O cell beside dq_oe (fit 2, de25/NOTES.md)
	dq_out <= (sdram_state == 5) ? datawr2 : datawr;

	// pins: one command per clock, NOP by default
	sd_ras <= 1;
	sd_cas <= 1;
	sd_we  <= 1;
	dq_oe  <= 0;

	rcnt_n = rcnt;
	refresh = 0;
	if(!init_done) begin
		slot_type             <= IDLE;
		casaddr               <= 0;
		rcnt_n                 = 0;
		a_wr2                 <= 0;
		a_rd2                 <= 0;
		qslot                 <= 0;
		parked                <= 0;
	end else begin
		case(sdram_state)
			// arbitration and ACTIVE (on the pins in state 1)
			0 : begin
				cas_sd_cas      <= 1;
				cas_sd_we       <= 1;
				cas_dqm         <= 0;
				slot_type       <= IDLE;
				fwd_en          <= 0;
				a_wr2           <= 0;
				a_rd2           <= 0;
				if(~&rcnt) rcnt_n = rcnt + 1'd1;
				if(quiesce_s[1] & ~parked) qslot <= 1;
				if(~quiesce_s[1] & parked) parked <= 0;
				// we give the chipset first priority
				// (this includes anything on the "motherboard" - chip RAM, slow RAM and Kickstart, turbo modes notwithstanding)
				if(chip_req) begin
					slot_type    <= CHIP;
					casaddr[8:0] <= chipAddr[9:1];
					cas_dqm      <= {chipU,chipL};
					cas_sd_cas   <= 0;
					cas_sd_we    <= chipRW;
					datawr       <= chipWR;
					chipWE       <= !chipRW;
					a_wr2        <= chip32 & !chipRW;
					a_rd2        <= chip32 &  chipRW;
					datawr2      <= chipWR2;
					if(chipRW & write_req & (writeAddr[24:3] == chipAddr[24:3])) begin
						fwd_en  <= 1'b1;
						fwd_pos <= writeAddr[2:1] - chipAddr[2:1];
						fwd_dat <= writeDat;
						fwd_dqm <= write_dqm;
					end
				end
				else if(write_req & ~hold) begin
					slot_type    <= CPU_WRITECACHE;
					casaddr[8:0] <= writeAddr[9:1];
					cas_dqm      <= write_dqm;
					cas_sd_we    <= 0;
					cas_sd_cas   <= 0;
					write_ack    <= 1; // let the write buffer know we're about to write
					datawr       <= writeDat;
				end
				// request from read cache
				else if(cache_req & ~hold) begin
					slot_type    <= CPU_READCACHE;
					casaddr[8:0] <= cpuAddr[9:1];
					cas_sd_cas   <= 0;
				end
				else if(&rcnt & ~quiesce_s[1]) begin
					// REFRESH
					rcnt_n        = 0;
					refresh       = 1;
				end

				{sd_ba, sd_addr} <= row;
				if(act_chip | act_cpu) begin
					sd_ras <= 0;                       // ACTIVE
				end
				else if(quiesce_s[1] & ~parked) begin
					sd_ras <= 0;                       // PRECHARGE ALL
					sd_we  <= 0;
					sd_addr[10] <= 1;
				end
				else if(refresh) begin
					sd_ras <= 0;                       // AUTO REFRESH
					sd_cas <= 0;
				end
			end
			2 : write_ack       <= 0; // indicate to write that it's safe to accept the next write
			// first column command (on the pins in state 4)
			3 : if(slot_type != IDLE) begin
				sd_addr         <= {~a_wr2, casaddr}; // AUTO PRECHARGE
				sd_cas          <= cas_sd_cas;
				if(!cas_sd_we) begin
					dq_oe        <= 1;
					sd_addr[12:11]<= cas_dqm;
					sd_we        <= 0;
				end
			end
			// second beat of a 32-bit chip write (state 6), auto precharge
			5 : if(a_wr2) begin
				sd_addr         <= {2'b00, 1'b1, casaddr[9:1], 1'b1};
				dq_oe           <= 1;
				sd_cas          <= 0;
				sd_we           <= 0;
			end
			15: if(qslot) begin
				qslot  <= 0;
				parked <= 1;
			end
		endcase
	end
	rcnt <= rcnt_n;

	// DQM: the write mask in state 4, open over a read's burst (read latency 2), closed otherwise
	sd_dqm <= 2'b11;
	if(init_done) begin
		if(next_state == 4 && slot_type != IDLE) sd_dqm <= cas_sd_we ? 2'b00 : cas_dqm;
		if(next_state == 6 && a_wr2) sd_dqm <= 2'b00;
		if(next_state >= 5 && next_state <= 10 && slot_type != IDLE && cas_sd_we) sd_dqm <= 2'b00;
	end

	p_act <= (next_state == 0);

	// init: PRECHARGE ALL, two AUTO REFRESH, MODE REGISTER (CL3, BL4, single-location writes), in state 1
	if(!next_init && next_state == 1) begin
		sd_ba <= 0;
		case(next_initstate)
			4 : begin // PRECHARGE
				sd_addr[10]  <= 1; // all banks
				sd_ras       <= 0;
				sd_we        <= 0;
			end
			8,10 : begin // AUTOREFRESH
				sd_ras       <= 0;
				sd_cas       <= 0;
			end
			13 : begin // LOAD MODE REGISTER
				sd_ras       <= 0;
				sd_cas       <= 0;
				sd_we        <= 0;
				sd_addr      <= 13'b0001000110010; // CL=3, BURST=4, single-location writes
			end
		endcase
	end
end

endmodule
