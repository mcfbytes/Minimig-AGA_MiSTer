# Minimig-AGA on the DE25-Nano: port design and specification

Branch `de25-minimig`, off upstream `375e344` ("hide the $DC0000 RTC when the host selects CD32 (#313)").
Framework: Template `de25-framework-routea` at `439235e`. This file is the plan the implementation follows; where
it names a default, the work proceeds on that default until the owner says otherwise (section 13).

## 0. Conventions

- Evidence marks, as in the framework's porting guide: **READ** (read from source in this tree, `file:line` at
  `375e344`), **COMPUTED**, **COMPILE**, **SIM**, **BOARD**, **NOT SHOWN**. Nothing in this spec has been built.
- "DE10" is the stock build of this tree on Quartus 17.0.2; "DE25" is the `Minimig_DE25` revision on Quartus Prime
  Pro 26.3. "Main" is the HPS program; its work is listed in section 9 and never done here.
- Core address = the address on `DDRAM_ADDR` x 8. On the DE25, CPU physical address = core address + `0x8000_0000`.
- Every change to a file the DE10 build reads is under `` `ifdef MISTER_DE25 `` with the DE10 text under
  `` `ifndef ``, proven by `tb/de25/minimig_de10_same.sh` (section 11). Comments in touched files stay at two lines;
  rationale lives in `de25/*.md`.

## 1. Scope

### 1.1 What the first DE25 build carries

Minimig builds every Amiga model into one image and selects at run time (READ: no compile-time switches; Akiko is
`NATIVE_CD32 = 1` in `rtl/fastchip.v:111`). The first DE25 image carries the same set:

| Feature | DE25 build 1 | Notes |
|---|---|---|
| OCS/ECS/AGA chipset, A500/A600/A1200/A4000-style configs | yes | chip, slow RAM and Kickstart on SDRAM, cycle-exact path unchanged (section 4) |
| fx68k (68000) and TG68K (68020) | yes | |
| Floppy DF0-3 (ADF over the link) | yes | |
| IDE/HDF, classic (Gayle) and fast IDE | yes | |
| CD32 (Akiko, CDDA) | yes | |
| CDTV | yes | |
| RTG (P96 framebuffer, palette modes, hardware blitter) | yes | PSX and N64 already set `MISTER_FB=1`; Minimig is the first `MISTER_FB_PALETTE` user (R5); high RTG modes are gated on B7 (5) |
| A2065 Ethernet (DDR mailbox, Main is the NIC) | yes, fabric side | mailbox moved to core `0x27F0_0000` on the DE25 (4.4); needs MR2c |
| Toccata sound card | yes | |
| Drive sounds | yes | samples must be loaded into DDR by a host (MR2d) |
| Zorro II / Zorro III fast RAM | yes | moved to `DDRAM2` (section 4) |
| UART / MIDI, MT32-pi, SNAC, MiSTer floppy adapter (user port) | **no** | the DE25 has no user port and no HPS UART (DE25.md, "What a core does not get"); the `CONF_STR` UART field is dropped under `MISTER_DE25`, as SNES did. The logic stays and is inert (inputs tied idle by the shell) unless fit lever L2 removes it |
| Analog video, `VGA_SCALER` | inert | HDMI only; `VGA_SCALER = FB_EN` (`Minimig.sv:157`) is kept and does nothing |

### 1.2 If the fit is tight: the staged order

The first fit decides. If it fails, the levers of section 10.2 are pulled first. Only if those are not enough
are features moved behind `MISTER_DE25` generics (default on), dropped in this order, least used and largest
first, each a separate image the owner approves: (1) A2065, (2) Toccata, (3) CDTV, (4) the RTG blitter (the RTG
framebuffer stays), (5) CD32. The A500/A1200 core, floppy, IDE, Kickstart, input and RTG framebuffer are never
dropped.

## 2. Clocks

### 2.1 What the DE10 builds (READ)

- One Cyclone V fractional PLL, `rtl/pll.v` / `rtl/pll/pll_0002.v`, on `CLK_50M`: `outclk_0` = `clk_114`,
  `outclk_1` = `clk_sys` = `clk_114` / 4. `pll_0002.v` gives `phase_shift1 "0 ps"` (the GUI's -60 degrees is not
  in the instance).
- PAL/NTSC is a live retune of the fractional K (`Minimig.sv:194-228`): `pll_cfg` on `CLK_50M` writes address 7 =
  `ntsc ? 702807747 : 343817200`. Frequency = 50 x (9 + K / 2^32) / C.
- **`ntsc` latches whenever `reset` is high**: `rtl/minimig.v:521`
  `always @(posedge clk) if (clk7_en && reset) ntsc <= chipset_config[1];` with `reset = sys_reset | ~_cpu_reset_in`
  (`rtl/minimig.v:504`). `_cpu_reset_in` is `cpu_nrst_out` (`Minimig.sv:965`), the CPU's own RESET output
  (`cpu_wrapper.v` `reset_out`), so a 68k `RESET` instruction applies a pending region change **while the CPU keeps
  running**. And `reset_d` (`Minimig.sv:230`) does not include the Amiga reset: `sdram_ctrl`, `ddram_ctrl`, RTG,
  A2065 and drive sounds run through it, and Main's Kickstart writes (`userio.v:537-541`) can be in flight when
  `ntsc` latches. The DE25 switch therefore quiesces the memory side itself (2.3).
- `clk_114` clocks `sdram_ctrl` (whose `SDRAM_CLK` is a fabric register, `sd_clk <= sdram_state[0]`,
  `rtl/sdram_ctrl.v:313`, i.e. `clk_114` / 2), `ddram_ctrl` (`DDRAM_CLK = sysclk`, `rtl/ddram_ctrl.v:340`), the DDR
  arbiters, drive sounds, `CLK_VIDEO` (`Minimig.sv:1190`) and the `ce_pix` divider. `clk_sys` clocks the chipset,
  both CPUs, `hps_io`, `hps_ext`, `chipdma_arb`, the audio filters and `cdda` (`#(28375160, 28636360)`,
  `Minimig.sv:1568`). The CPU phase enables are made on `clk_114` from the `c1` edge and used on `clk_sys`; the
  SDC's `c1 -> ram1` multicycle of 2 (`Minimig.sdc`) relies on the 4:1 phase relation.

### 2.2 What the DE25 makes (COMPUTED, `de25/tools/pll-search.py`)

Integer-N IOPLLs, no run-time retune. No single VCO serves both regions (28.636364 / 28.375164 = +9,205 ppm apart).

- **PAL: `de25/core_up` `37 1 127 187 1 24 96 24@Pps`** (the project's one cascade). `pll_up`: 50 x 37 / 1 =
  1850 MHz VCO, / 127 = 14.566929 MHz; core IOPLL x 187 = 2724.015748 MHz VCO; / 24 = 113.500656 MHz; / 96 =
  28.375164 MHz. Third output = the SDRAM clock at `clk_114`'s rate with a phase (section 3), 45.9 ps steps.
  Alternatives: `282 5 161 162 1 25 100` (-0.164 ppm), `173 3 213 109 1 13 52` (+0.195 ppm).
- **NTSC: `de25/vid_mhz` `114.545455 28.636364 114.545455@Pps`**: M 252, N 5, C 22/88/22, VCO 2520 MHz, exactly
  315/11 MHz for `clk_sys`. A second IOPLL on `PLL_REFCLK`/`PLL_REFRST` at an HVIO site, outputs gated until
  `CLK_50M` runs (the PSX `de25/rtl/pll2.sv` pattern).

| Clock | DE10 PAL (MHz) | DE25 PAL (MHz) | ppm vs DE10 | DE10 NTSC (MHz) | DE25 NTSC (MHz) | ppm vs DE10 |
|---|---|---|---|---|---|---|
| `clk_sys` (chipset, CPU) | 28.37515994 | 28.37516404 | **+0.145** | 28.63635994 | 28.63636364 | **+0.129** |
| `clk_114` (SDRAM/DDR ctrl, `CLK_VIDEO`) | 113.500640 | 113.500656 | +0.145 | 114.545440 | 114.545455 | +0.129 |
| SDRAM pin clock | 56.750320 (register, `clk_114`/2) | 113.500656 @ P (default S1) | +0.145 | 57.272720 | 114.545455 @ P | +0.129 |
| 7 MHz / CCK / E-clock enables | exact divisions of `clk_sys` | same | +0.145 | | | +0.129 |
| `CLK_AUDIO` (shell's `pll_audio`) | 24.576 | 24.576271 | +11.0 (vs 24.576) | same | same | +11.0 |

For reference, the DE10 itself is -0.002 ppm (PAL, vs 28.37516) and -0.129 ppm (NTSC, vs 315/11) from nominal; the
DE25 is +0.142 and 0.000. Every core clock is within 0.15 ppm of the DE10, which is the oscillator's class.
`CLK_AUDIO` is the shell's and affects only the I2S output rate, not Paula's pitch.

### 2.3 Switching the region: two PLLs, up to three selectors

- `clk_114`, `clk_sys` and (S1 only) the SDRAM clock each pass through one `de25_clkmux`-style clock-control block
  (two inputs, glitch-free switchover, `ena`), all on the same select. Input 0 is PAL (cascade), input 1 NTSC. S0
  needs two selectors: its `SDRAM_CLK` is a fabric register on the selected `clk_114` (3.2).
- The DE10's `pll_cfg` block stays under `` `ifndef MISTER_DE25 ``. Under `MISTER_DE25` a region FSM on `CLK_50M`
  synchronises `ntsc` twice as the DE10 does, then switches in this order:
  1. **Quiesce request** to `sdram_ctrl` (a new input under the guard): it finishes the current slot, accepts no new
     chip, CPU, write-buffer or host request, issues PRECHARGE ALL in an idle slot and answers `parked` at a slot
     boundary with no bank open and no posted write pending. `ddram_ctrl` and the split drain to no read owed and no
     write beat pending, and answer `ddr_idle`. Requests that arrive meanwhile wait (`ram_ready`, `IO_WAIT`, `busy`).
  2. Drop `ena` on every selector; wait until each output is seen stopped low (each selector samples `ena` on its own
     input clock, so they stop on different edges; nothing is issued while they do).
  3. Change `clkselect`; wait the selector's switchover time; raise `ena`.
  4. Release the quiesce only after the first `c1` edge of the new clock, so `sdram_state` restarts aligned; the
     controller's first slot is an idle slot (a refresh if due).
  The switch therefore never relies on the Amiga being in reset (2.1). `clk_sys` stops for microseconds; Main's link
  ack timeout on the DE25 is 10 ms, PROVISIONAL (Main `src/l0_hal/include/hal/boards_table.h:331`,
  `ack_timeout_ns = Provisional{10'000'000ns}`; MR10 asks Main to confirm it).
- `de25_clkmux` is generated by `make-ip.sh` only with `de25/vid_alt_mhz`, which this core does not use. Default:
  the core keeps its own copy of the clock-control IP (`de25/ip_core/mm_clkmux.ip`, the same parameters as
  `de25_clkmux`, listed as an `IP_FILE` in the DE25 qsf, never in a qip). Alternative (decision D3): ask the
  framework for a "core alternate rate" input to `make-ip.sh`.
- The NTSC PLL's `ena` gating doubles as the HVIO rule's gate (outputs held until `CLK_50M` runs).
- `locked` of `pll_up`, the PAL core PLL and the NTSC PLL each pass through two flops on `CLK_50M`; the region FSM
  only selects a source whose `locked` is high; `reset` (`Minimig.sv:230`) uses the selected source's `locked`.
  All three plus the select, `parked` and `ddr_idle` go to the debug word (section 12).
- SDC (`Minimig_DE25.sdc`): the IP SDC creates both PLLs' clocks; the selector outputs get generated clocks for
  both sources, with `set_clock_groups -physically_exclusive` between the PAL and NTSC families. Clock-level
  constraints are ported for **each family explicitly** (R10): the DE10's `clk_sys -> clk_114` multicycle
  (`Minimig.sdc`, "emu PLL cross-clock: counter[1]->counter[0]", setup 2 / hold 1) and the fitter-only 0.4 ns
  uncertainty adders on `clk_114 -> clk_114` and `clk_sys -> clk_114`. The NTSC family is timed at 114.545 MHz. The
  `emu|...` cell-level multicycles carry over unchanged.
- **Sites, build 1 (route A with `DDRAM2`, PSX's layout, DE25_PLL.md 1.1).** The device has eleven IOPLLs; two are
  never ours (bank 3A: `IOPLL_X63_Y53_N84` is the HPS memory controller's, `IOPLL_X63_Y53_N0` changes the HPS IO
  hash). Of the other nine, build 1 places seven: `pll_pix` `IOPLL_X106_Y53_N346` (V16), memory controller
  `IOPLL_X63_Y0_N84`, `pll_up` `IOPLL_X63_Y0_N0`, PAL core `pll` `IOPLL_X63_Y0_N91`, `pll_audio`
  `IOPLL_X121_Y6_N846` on `clk_br` (no gate), NTSC PLL `IOPLL_X106_Y2_N346` on `PLL_REFCLK`, `pll_ddr`
  `IOPLL_X1_Y3_N346`. Free: `IOPLL_X121_Y31_N846` (bank 6H).
- **Gate G1, before T08-T10: clock-skeleton probe fit.** Bank 6F (`X121_Y6`, `X106_Y2`) reaches one clock gate
  (DE25_PLL.md 1.1, 2.5; Error 175001 under PSX), only one selector fed from `X106_Y2` has ever fitted (PSX
  `pll_vid`), and no three-output HVIO PLL feeding fabric clocks has. So the first Quartus build is a skeleton:
  both PLLs, the two or three selectors, the `DDRAM2` EMIF, `SDRAM_CLK` driven as in S1 (3.2, 3.3), the real site
  lines, a few registers per clock including a `clk_114 <-> clk_sys` pair. Read: Errors 175001/175006, the clock-gate
  and selector placement, the `SDRAM_CLK` pin delay at both corners for both families, `clk_114 <-> clk_sys` skew per
  family, and the HPS IO hash. Fallbacks, in order:
  - (a) NTSC PLL at the free `IOPLL_X121_Y31_N846` (bank 6H, the site PSX's `pll_vid_alt` and selector ran from on
    the board);
  - (b) S0, which needs two selectors, not three (counted in D1);
  - (c) without `DDRAM2` (D4, A/B build): the freed `IOPLL_X63_Y0_N84` lets every core clock sit on IO96B (NTSC core
    PLL at `N91`, PAL cascade `pll_up` `N0` -> `N84`), but `pll_audio` then returns to `clk50` and cannot stay at an
    HVIO site (DE25_PLL caveat 8), so it needs a framework option to keep it on `clk_br` at HVIO; without that
    option the A/B build uses the layout in 4.3's A/B paragraph (NTSC on HVIO, as build 1).
  The probe's result is written to `de25/ROUTEA-NOTES.md`, and the chosen site lines go into this section.
- Bench: `tb/de25/minimig_clksw.sh` (section 11) runs PAL->NTSC->PAL switches through the vendor clock-control
  simulation model with (i) Main's reset path, (ii) a 68k `RESET` instruction while the CPU runs code from chip
  RAM, (iii) a host Kickstart write and a CPU 32-bit chip write in flight at the latch, (iv) a `DDRAM`/`DDRAM2`
  burst in flight, each at the worst relative phase of the selectors' input
  clocks (swept). Pass: the SDRAM chip model sees no timing error and no command while a clock is stopped, chip-RAM
  contents are unchanged, no DDR beat is lost or duplicated, and `c1`/`sdram_state` alignment is restored before the
  first request is accepted.

### 2.4 What is not built

Nothing the DE10 runs is dropped. The DE10's possible loss of lock during a retune (and the core reset that
`reset = ~locked | ...` would then give) does not happen here: both PLLs stay locked. That is a behaviour
difference only in the direction of fewer resets; NOT SHOWN on the DE10 whether it resets.

## 3. SDRAM

### 3.1 The controller as it is (READ, `rtl/sdram_ctrl.v`)

- Slot: 16 `clk_114` states per 7 MHz cycle, `sdram_state` reset on the rising `c_7m` (= `c1`) edge (`:264-271`).
  Commands are computed for `next_state`, registered into `p_*`, then into the pins one cycle later (`:312-319`), and
  held for two `clk_114` cycles; `SDRAM_CLK` = `sdram_state[0]` registered, so each command is centred on an SDRAM
  clock edge (about 8.8 ns setup and hold by construction).
- ACTIVE is latched at the edge that opens state 2; READ/WRITE at the edge that opens state 4: **tRCD = one SDRAM
  clock = 17.62 ns (PAL) / 17.46 ns (NTSC)**, against the IS42VM16320G's 18 ns. Short by 0.38 to 0.54 ns
  (2.1 to 3.0 %). The NES failure was 11.6 ns (35 % short); this is the same class, far smaller.
- CL2, BL4 (`13'b0001000100010`, `:433`). Read words land in `sdata_reg` at the ends of states 7, 9, 11, 13
  (`if(sdram_state[0])`); consumers: `cache_fill` pulses at 7/9/11/13 (`:157-160`), `chipRD` at 9, `chip48_1..3` at
  11/13/15 (`:226-235`).
- **Auto-precharge on multi-beat writes (the N64 bug): absent.** A 32-bit chip write (`a_wr2`) issues its first
  WRITE with A10 = `~a_wr2` = 0 (`:453`) and only the second, at state 4, with A10 = 1 (`:465-472`). Count: second
  WRITE+AP latched at state 6, next ACTIVE at the next slot's state 2: 6 SDRAM clocks, 105.7 ns >= tDAL 30 ns.
- **tRAS against auto-precharge:** a single 16-bit write with AP latched at state 4 starts its precharge tWR later,
  at the state-6 edge: 35.2 ns after ACTIVE, below tRAS 42 ns. The sheet does not say whether auto-precharge waits
  for tRAS (SNES WAVE1-NOTES: "UNKNOWN"; SNES runs 23.28 ns on the board). Reads with AP precharge after the burst,
  88 ns after ACTIVE: fine.
- Refresh: only in a slot with no chip, write or cache request, and only after 15 slots (`rcnt` saturates at 15,
  `:353, 390-393, 444-447`): at most one per 2.26 us, none under full load. 8192 / 64 ms needs one per 55 slots.
  Starvation is possible in principle under a CPU loop that fills every slot; the bench counts it (3.4).
- Init: `reset_cnt` 170 `clk_114` cycles (1.5 us), then PRECHARGE ALL, two AUTO REFRESH, MODE REGISTER over 16
  slots. A previous core's mode register is overwritten.
- `sd_data` is an `inout reg` (`:49, :319`): refused by Pro.
- Address: `chipAddr[24:1]`, row = `{BA, row[12:0]}` from `addr[24:10]`, 9-bit column; chip 0 only (`SDRAM_nCS`).
  32 MB used of the board's 128 MB.

### 3.2 The DE25 form: two candidates

**S1 (default): full-rate pin bus, same slot.** A new file `de25/rtl/sdram_ctrl_a5.v`, module `sdram_ctrl` with
the identical port list, listed only in `de25/files_de25.qip` (the DE10 file is untouched). The 16-state slot, the
arbitration at state 0, the request crossing (the 2-cycle `c1` multicycle) and the write buffer, forwarding and
snoop logic are the DE10's. Only the pin side changes:

- SDRAM clock = `clk_114`'s rate (113.5 / 114.5 MHz) from each PLL's third output, at phase `P_PAL` (cascade
  downstream, IO96B) and `P_NTSC` (HVIO PLL), through the third selector to the pin. The two paths differ (different
  PLL kind, site and selector), so each phase is its own parameter and its own sweep (3.3). A clock-control output
  driving `SDRAM_CLK` is unproven: `de25_sdram_clk` is documented only as a wire from a PLL output (DE25.md, "The
  `SDRAM_CLK` forwarder"). G1 (2.3) fits this path and reads its delay at both corners; fallback: forward the
  selected `clk_114` through an I/O DDIO output register (`1`/`0` on the two edges), with the phase then set by the
  PLL outputs behind the selector. CL3 (tCK 8.8 ns >= 6 ns), BL4 with single-location writes as on the DE10 (A9 = 1), mode `13'b0001000110010`.
- ACTIVE latched in state 1, READ/WRITE three clocks later (tRCD 26.4 ns), second write beat two clocks after the
  first. tRAS 44 ns or more on every auto-precharge, tDAL, tRC 141 ns, tRFC 80 ns inside an idle slot: all
  datasheet-clean (COMPUTED from the -6 grade figures SNES recorded: tRCD 18, tRP 18, tRC 60, tRAS 42, tRRD 12,
  tWR 15, tDAL 30, tRFC 80 ns; CL3 tAC 5.5 ns).
- Read words are captured by I/O registers and handed to the consumers at the DE10's states (`chipRD` 9,
  `chip48_*` 11/13/15, write ack 2, `chipWE`/`chipWE2`/`snoop2` windows) through a short delay line.
- **The one event that cannot be matched:** with tRCD 3 and CL3, the first word reaches the fabric at the end of
  state 8, one `clk_114` after the DE10's end of state 7, so the CPU cache's first `cache_fill` (state 7) moves to
  state 8. The bench (3.4) must show that no `cpu_ack`/`ramready` crosses a `clk_sys` edge because of it (the 4:1
  relation leaves slack in some paths). If it does cross, S1 is a CPU-timing change and is not shipped; S0 is.
- `sd_data` becomes `assign SDRAM_DQ = dq_oe ? dq_out : 'Z` from registers; the ports are never left `'Z`.

**S0 (fallback, A/B board experiment): the DE10 controller verbatim.** Only the `inout reg` fix and the Pro
legality edits, guarded in `rtl/sdram_ctrl.v`; `SDRAM_CLK` stays the fabric register, so it follows the selected
`clk_114` with no third selector. Consumer timing is the DE10's by construction, and the SDRAM clock stays coherent
with the commands through a region switch (one register on the selected `clk_114`, no separate selector to stop on
a different edge; 2.3). Its cost is tRCD 17.62 ns = **one SDRAM clock**, 2.1 % under the sheet, a margin no phase
can buy. That is the class of the hard rule "1-clock tRCD fails on the DE25" (NES failed at 11.6 ns, 35 % short;
N64 and NES ship tRCD 2); S0 breaks the letter of that rule by 0.38 ns and can ship only as an owner exception
(D1). Precedent: PSX ships CL2 at 9.84 ns, 1.5 % under its rating, after
131 MemTest passes. Shipping S0 needs the owner's yes (decision D1).

### 3.3 Phase plan (S1)

From the pin-side timing (COMPUTED, to be confirmed on the board): commands need P >= about 3.5 ns (tIS 1.5 ns after
the pad's tCO) and capture at the end of state 8 needs P in about 4.3 to 8.8 ns. `P_PAL` and `P_NTSC` are swept
separately over 4000, 5000, 5500, 6000, 6500, 7000, 7500 and 8000 ps (about 160 to 330 degrees of 113.5 MHz): one
build per phase pair, PAL and NTSC selected in turn in each build (both phases moved together, each window read on
its own region), then a confirmation build at the two chosen points; 3 minutes per point, 20 minutes at each chosen
point; take the middle of each clean window. G1's pin-delay difference between the families is the starting offset
between the two. The capture
state is a parameter, so a second sweep at "end of state 7" is one rebuild if the window comes out early. The phase
is a board measurement; nothing is inherited from NES (208 degrees), PSX (180) or N64 (259).

### 3.4 Tester and benches

- `tb/de25/minimig_sdram.sh`: S1 (and S0) against an IS42VM16320G chip model that flags tRCD, tRP, tRAS, tRC,
  tWR/tDAL, tRFC, a WRITE into a precharging bank, REFRESH with an open bank, and counts refreshes per 64 ms;
  planted faults prove each check (the N64 `tb/de25/n64_sdram.sh` pattern). Traffic: AGA 8-plane hires `chip48`
  fetches, `a_wr2` 32-bit writes, CPU cache fills and posted writes with forwarding, and a worst-case CPU loop that
  fills every slot (refresh starvation). Lockstep against the DE10 `rtl/sdram_ctrl.v` on the consumer-facing ports:
  every data value at the same `clk_114` state over at least 300,000 requests, with the S1 first-fill exception
  listed and analysed against `cpu_ack`.
- Quiesce (2.3): `parked` is reached within one slot under every traffic mix, no command is issued after it, and the
  first slot after release is idle; planted fault: a request accepted while parked.
- If the refresh count under the worst case falls below 8192 per 64 ms: report it (the DE10 has the same policy);
  any forced refresh would steal a chipset slot, so it is decision D2, default "measure only".
- Board tester before the first core image (the N64 T15 pattern): MemTest branch `de25-memtest-mmctl`, wrapping
  `sdram_ctrl` (S1 and S0 builds) with Amiga-shaped traffic at 113.5 and 114.5 MHz, a region switch every few
  seconds (through the quiesce FSM of 2.3), error counters and refresh counts on screen. Run by the owner; one build
  per `P_PAL`/`P_NTSC` pair.

## 4. Memory plan

### 4.1 The options on this board

| Store | Size | Who can reach it | Latency, determinism | Contention |
|---|---|---|---|---|
| On-board SDRAM (IS42VM16320G x2, 1.8 V) | 128 MB, 32 MB used | core only | fixed by the core's own controller: cycle-exact | none |
| HPS DDR via `DDRAM` | aperture core `[0x1E00_0000, 0x4000_0000)`; Main's aperture `[0x2000_0000, 0x4000_0000)` | core, Main (CPU = core + `0x8000_0000`), scaler | variable; the scaler is served first: its own first word took 0.29-0.36 us average, 3.4-28.5 us worst under a running core (BR `de25-memory-interfaces.md`, measured on the scaler's side; the core's own wait is unmeasured) | scaler (256-byte bursts unless `MENU_CORE`, `sys_top_de25.sv:81-85`), Clean-HDMI copies, Main's file loads, core |
| Fabric LPDDR4B via `DDRAM2` | 1 GiB | core only (Main only via the slow `DDRAM2_CPU` window, not built) | random 32-byte read 24-221 cycles of 100 MHz, 27.7 average, plus the port's crossings (measured at the controller; core-side NOT SHOWN) | none; calibrates 1.19 s at every load; costs 1,930 ALMs and 29 M20K (DE25.md) |
| M20K | 358 blocks | core only | one clock | fit budget |

Rule used for every placement below: a memory that Main or the scaler must touch goes in HPS DDR, in one movable
window inside Main's aperture and nothing else there; a memory only the core touches goes where its DE10 timing is
best kept (SDRAM for the slot-locked chipset bus, `DDRAM2` for the CPU's fast RAM, M20K for buffers); HPS DDR's
shared bandwidth is spent only on what has to be there.

### 4.2 Placement

| Memory | Size | Accessors | Latency need | DE10 | DE25 | Why |
|---|---|---|---|---|---|---|
| Chip RAM | 0.5-2 MB | Agnus/Denise/Paula DMA, CPU, Akiko/CDTV DMA | cycle-exact, slot-locked | SDRAM | **SDRAM** | the 7 MHz slot is the machine's timing; only SDRAM gives it |
| Slow ("ranger") RAM | 0.5-1.5 MB | CPU, chipset | cycle-exact | SDRAM | **SDRAM** | same bus as chip RAM |
| Kickstart / ext ROM / boot ROM | 256 KB-1 MB | CPU reads; Main writes through `userio` `0xF0` -> `host_cs` -> the CPU bridge (`rtl/userio.v:463-545`, `rtl/minimig.v:824-830`) | cycle-exact | SDRAM | **SDRAM** | Main's ROM upload never touches HPS DDR: it rides the link into the core (Main's input agrees), so the "host-visible ROM stays in DDRAM" rule does not apply |
| Zorro II fast RAM | up to 8 MB | CPU via `ddram_ctrl`'s cache, Akiko/CDTV DMA | CPU speed; not chipset-coupled; must not add wait states vs the DE10 | HPS DDR3, the core's own f2sdram port (nobody shares it) | **`DDRAM2`**, on its own port B (4.3) | `DDRAM` is shared with the scaler, which has priority: up to tens of us per miss. `DDRAM2` is private, as the DE10 port was; gate 4.5 must show it |
| Zorro III fast RAM 0 / 1 | 128 / 256 MB | as Z2 | as Z2 | HPS DDR3 | **`DDRAM2`** | as Z2 |
| RTG VRAM and framebuffer | 8 MB | Amiga CPU (P96), RTG blitter, the scaler (`FB_BASE`); never Main | throughput (scan-out at the video rate) | HPS DDR3 | **`DDRAM`**, window +0 | the scaler reads only `DDRAM` (`DDRAM2_FB` garbled under PSX and is not proven); 1080p32 needs more than 256-byte bursts give (5, R5) |
| `$DD` share page | 8 KiB | Amiga share handler, Main | none | HPS DDR3 | **`DDRAM`**, window +`0xFF_4000` | Main reads and writes it (`de25/MAIN-DDR-REGIONS.md`) |
| Drive sounds | up to 4 MiB | core reads; a loader writes `drivesounds.bin` | low rate | HPS DDR3 | **`DDRAM`**, window +`0x80_0000` | a host must write it; Main lists no loader (MR2d) |
| A2065 mailbox | 64 KiB | A2065, Main (the NIC) | low | HPS DDR3 at `0x1FF0_0000`, below the DE10 window | **`DDRAM`**, window +`0xF0_0000` | Main reads and writes it; Main leaves the card off until the port picks a home (4.4) |
| CD sector buffers (Akiko 8192x16, CDTV 8192x8), IDE 2x 4096x16, floppy FIFO 2048x16, CPU caches (2x about 92 Kb), NVRAMs, RTG blitter lines (2048x64, 256x32), palettes | about 0.7 Mb | core only (Main fills sector buffers over the link) | one clock | M10K | **M20K** | as on the DE10; nothing to gain by moving them |
| Savestates | none | | | Minimig has none | | |

Left unused on purpose: SDRAM above 32 MB and chip 1 (a second client on the shared pins would take chipset slots;
Z3's 384 MB would not fit either), and `DDRAM2` above core `0x4000_0000` (Minimig addresses nothing there). Nothing
of Minimig goes in HPS DDR outside the 16 MiB window, so the scaler's and Main's share of that memory sees only RTG
scan-out traffic and low-rate mailbox/sample reads from this core.

### 4.3 The split: before `ddram_ctrl`'s merge

`ddram_ctrl` merges two masters in its `a2065_ddram_arbiter` (`rtl/ddram_ctrl.v:381-412`): m0 = the CPU cache and
chip DMA (`ram_*`), m1 = `mem2_*` = the RTG blitter against the A2065 and drive sounds (`rtg_arb`, `dsnd_arb`,
`Minimig.sv:647-700`). The arbiter holds `busy` until every read beat returns (`a2065_ddram_arbiter.v:75-103`), so a
split after it would put a drive-sounds, A2065 or blitter read waiting behind the scaler in front of the next CPU
fast-RAM access. Under `MISTER_DE25_DDRAM2` the split goes **inside `ddram_ctrl`, on m0 only**:

```
m0 (CPU cache, chip DMA) -> de25_ddram_split -> port B -> DDRAM2               (fast RAM only)
                                             -> port A -+
m1 (blitter, A2065, drive sounds) ------------------------+-> arbiter -> [posted-write FIFO] -> window offset -> DDRAM
```

- Port A window: core words `[MM_DDR_WIN_LO, MM_DDR_WIN_LO + 0x20_0000)` = core bytes `[0x2700_0000, 0x2800_0000)`
  (RTG, drive sounds, A2065 mailbox, share page). Port B: everything else m0 issues = Z2/Z3 fast RAM, core
  `0x2800_0000`-`0x3FFF_FFFF`, same addresses inside `DDRAM2`'s 1 GiB. `A_LO`/`A_HI` derive from the map (4.4).
- Every m1 address must lie inside the port-A window: a simulation assertion in `minimig_split.sh`, and by
  construction (`RTG_DDR_WORD_BASE`, `DS_BASE` and the A2065 base all come from the map).
- `DDRAM_DOUT` is then exactly the port-A return stream; `drive_sounds` (`Minimig.sv:1496`) and `mem2_readdata`
  (`ddram_ctrl.v:438`) are wired to an explicit port-A data net under the guard, and m0 takes the split's `m_dout`.
- Clocks: `DDRAM_CLK` and `DDRAM2_CLK` are both `sysclk` (the selected `clk_114`); the split has one clock
  (`de25_ddram_split.sv:8`), so they must be the same net. Both stop at a region switch, which is why the FSM drains
  both ports first (2.3).
- Ordering: the CPU's view of port A and m1 still meet in one arbiter, as on the DE10, so the RTG blitter barrier
  keeps its meaning; the split serialises m0's reads across ports and `ddr_axi4` keeps Avalon order per port.
- Posted-write FIFO (the N64 8d112c0 pattern, on **port A**: N64 queues port-A writes so a held write never holds
  `DDRAM2`): between the arbiter and `DDRAM`. Built only if gate 4.5 shows a held port-A write delaying m0 on port B
  (the split's `m_busy` follows a held port-A write). If built: `blt_barrier_ack` waits until the FIFO is empty, and
  every port-A read is checked against the FIFO's addresses (read-after-write: hold the read until the matching
  write has left).
- Without `MISTER_DE25_DDRAM2` (the A/B build of D4): `DDRAM_*` is wired as on the DE10, plus the window offset;
  fast RAM is then in HPS DDR at core `0x2800_0000`-`0x3FFF_FFFF` (MR2e). Sites for that build: `pll_audio` returns
  to `clk50` and must leave `IOPLL_X121_Y6_N846` (DE25_PLL caveat 8: the N64 A/B build failed lint (P) on this) and
  takes the Template's `IOPLL_X63_Y0_N0`; `pll_up` then moves to the freed `IOPLL_X63_Y0_N84`, PAL core `pll` stays
  `IOPLL_X63_Y0_N91`, NTSC PLL `IOPLL_X106_Y2_N346` (or G1's fallback site), `pll_pix` and `pll_ddr` as build 1.
  PROVISIONAL until G1 also fits this variant (whether `N84` can be a cascade upstream is unproven); `de25_emif_b.ip`
  and `de25_lp4b_pins.tcl` are dropped with their site line.
- Bench `tb/de25/minimig_split.sh`: every region's address lands on the right port with the window offset applied,
  bursts stay on their first beat's port, m0 read order holds across a port change, an m1 read stalled on port A
  (a modelled 28.5 us scaler hold) does not delay an m0 port-B access, and (if built) the FIFO's barrier and
  read-after-write rules.

### 4.4 The DDR map, and alignment with Main

Main's maintainer supplied Main's DE25 regions (`de25/MAIN-DDR-REGIONS.md`, 2026-12-20, consistent with Main
v0.7.8's `kDe25FbReservation` and `kDe25ScalerOut` rows): Main's FPGA aperture is CPU `0xA000_0000`-`0xBFFF_FFFF` =
core `0x2000_0000`-`0x3FFF_FFFF`; Main reads or writes only the share page (and the A2065 page if networking
ships), held as an offset into the aperture that Main can move with one row; Main reserves its HD OSD framebuffer
at core `0x2000_0000`-`0x21FF_FFFF` and the scaler output at CPU `0x9E00_0000` (24 MiB); Main never touches chip,
fast or RTG RAM. **The layout below goes back to Main's maintainer for a check before fit 1 (task T05).** Until then
every HPS DDR address is **PROVISIONAL**.

**One parameter block.** `de25/rtl/minimig_ddr_map.vh` (included only under `MISTER_DE25`; the DE10 text keeps its
literals) holds every DDR constant. Inside the core nothing moves: the router's `4'b1110`, `rtg_blit.v:101`, the
driver's `FB_BASE EQU $27000000` (`extra/rtg_driver/MiSTer.card.asm:93`, on users' disks) and the share-page mapping
keep core addresses `0x27xx_xxxx`. The whole 16 MiB window is relocated in HPS DDR by one parameter,
`MM_DDR_WIN_WBASE`, applied only where it leaves the core:

- on `DDRAM` (after the port-A arbiter): `DDRAM_ADDR = addr - MM_DDR_WIN_LO + MM_DDR_WIN_WBASE`;
- on the `FB_BASE` the core hands to `ascal`: the same offset in bytes when `FB_BASE` is in the window;
- `A_LO`/`A_HI` of the split derive from `MM_DDR_WIN_LO`.

| Name | Value now | Meaning |
|---|---|---|
| `MM_DDR_WIN_LO` | `29'h04E0_0000` (core `0x2700_0000`) | the window as the core addresses it; fixed |
| `MM_DDR_WIN_WORDS` | `29'h0020_0000` (16 MiB) | window size |
| `MM_DDR_WIN_WBASE` | `29'h04E0_0000` (HPS DDR core `0x2700_0000`, CPU `0xA700_0000`, aperture offset `0x0700_0000`) **PROVISIONAL** | where the window lands in HPS DDR; the only value to change |
| `MM_DDR_RTG_OFS` | `0x00_0000`, 8 MiB | RTG VRAM / FB (`RTG_DDR_WORD_BASE = 29'h04e00000`, `rtl/rtg_blit.v:101`) |
| `MM_DDR_DS_OFS` | `0x80_0000`, 4 MiB | drive sounds (`DS_BASE = 10'h09E`, `rtl/drive_sounds.v:3`) |
| `MM_DDR_A2065_OFS` | `0xF0_0000`, 64 KiB | A2065 mailbox, new home (DE10: `DDR3_BASE = 29'h03FE0000` = core `0x1FF0_0000`, `rtl/A2065/a2065_ddr3_mailbox.v:77`) |
| `MM_DDR_SHARE_OFS` | `0xFF_4000`, 8 KiB | `$DD` share page (`memory_router.v:59-65` `sel_dd` mapping) |
| `MM_DDR_FAST_PREFIX` | Z3 RAM 0 `0x2800_0000`-`0x2FFF_FFFF`, Z2 / Z3 RAM 1 `0x3000_0000`-`0x3FFF_FFFF` | port B (`DDRAM2`); in HPS DDR only in the A/B build |

With the default the HPS DDR addresses are the DE10's (except the A2065 page): RTG core `0x2700_0000`, drive sounds
`0x2780_0000`, A2065 `0x27F0_0000`, share page `0x27FF_4000` (aperture offset `0x07FF_4000`, as Main has it).

**Static check** `de25/tools/ddr_map_check.py` (run by `port-check --pre` and T05), reading the `.vh`: the window
is 16 MiB aligned, inside Main's aperture `[0x2000_0000, 0x4000_0000)`, inside the DTS `mister-core` tiles (core
`0x2200_0000`-`0x3FFF_FFFF`), clear of Main's `mister-fb` (`0x2000_0000`-`0x21FF_FFFF`) and of the framework's
Clean-HDMI copy at core `0x3100_0000` (whether the shell uses it or not); every region lies inside the window and
the regions are disjoint; the fast-RAM ranges in the A/B build are clear of `mister-fb`. It prints Main's rows
(share and A2065 aperture offsets) for MR2.

- **Main's framebuffer is safe.** Minimig's DDR traffic (CPU and chip DMA) is issued only when
  `ramaddr[28:26] != 0` (`zram_sel`, `Minimig.sv:330`; `router_zram_sel`, `rtl/chipdma_arb.v:147`), i.e. at core
  `0x2400_0000` and up; chip RAM, slow RAM and Kickstart are in SDRAM. Core `0x2000_0000`-`0x23FF_FFFF` is never
  addressed.
- **The A2065 page moves on the DE25 only.** The DE10's `0x1FF0_0000` is CPU `0x9FF0_0000` here: reachable by the
  core (the shell's aperture starts at core `0x1E00_0000`) but outside Main's aperture and inside the DTS
  `mister-scaler` node's tail. Window +`0xF0_0000` (core `0x27F0_0000`) is inside Main's aperture and clear of every
  Minimig region (drive sounds end at +`0xBF_FFFF`, the share page starts at +`0xFF_4000`). Main adds one row; the
  mailbox layout is unchanged (RAM +0..0x7FFF, slots +0x8008, ring +0x8800). Alternative (D6): keep `0x1FF0_0000`
  and have Main map CPU `0x9FF0_0000` outside its aperture.
- What the current DE25 image reserves (Buildroot `board/mister/de25nano/socfpga_agilex5_de25nano.dts`, all `no-map`,
  Linux `mem=479M` ends at `0x9DEF_FFFF`): `0x9E00_0000` 32 MiB `mister-scaler`, `0xA000_0000` 32 MiB `mister-fb`
  (Main's), `0xA200_0000` 224 MiB and `0xB000_0000` 256 MiB `mister-core`. With the default window, build 1 touches
  HPS DDR only in CPU `0xA700_0000`-`0xA7FF_FFFF`, inside the first `mister-core` tile.
- The A/B build (no `DDRAM2`) also uses core `0x2800_0000`-`0x3FFF_FFFF` in HPS DDR, which covers the Clean-HDMI
  copy address `0x3100_0000` and the `mister-core@b0000000` tile. Neither Main nor this shell uses that copy, but it
  is framework-owned: the A/B build is a test image only, and MR2e records its footprint.
- Under the Buildroot layout proposal (`docs/de25-memory-layout-proposal.md`) these addresses stay valid.

### 4.5 Latency gate before RTL depends on `DDRAM2`

The accuracy rule applies to fast RAM through the CPU: a DDR miss that lands after the bus cycle's deadline adds
wait states the DE10 did not have. A mean cannot show that, so the gate records, behind a commented-out qsf macro
(`MINIMIG_DE25_DDRLAT`), at the CPU's port of `ddram_ctrl`:

- a histogram (16 log2 bins) and the maximum of the miss latency, per port (A, B);
- in 68000 mode, a count of `ram_ready` arriving after the bus-cycle deadline (the `clk_sys` edge at which fx68k
  samples DTACK for a zero-wait cycle); on the DE10 build the same counter (same macro under `` `ifndef ``, never in
  the release) gives the reference;
- RTG: CPU VRAM access time (P96 benchmark) and blitter throughput (fill/copy MB/s), which now share the
  scaler-priority port, against the DE10.

Runs, each on (a) the DE10, (b) DE25 build 1 (`DDRAM2`), (c) the A/B build (fast RAM in `DDRAM`): 68000 + Z2 RAM and
68020 + Z3 RAM, SysInfo and a memory benchmark, **with load**: drive sounds on, an RTG screen shown at 1920x1080
(and at 1280x720 if 1080p underruns, 5), A2065 traffic (a ping flood once MR2c exists; until then the blitter
running a fill loop as the m1 load). Pass: chip-RAM figures equal (a) exactly; the late-`ram_ready` count is 0 if it
is 0 on (a) (else not higher); the fast-RAM maximum and the benchmark figure are not worse than (a); RTG VRAM and
blitter figures not worse than (a), or the gap recorded and accepted by the owner (D9). Default placement: (b). If
(b) fails, the mitigations are the port-A posted-write FIFO (4.3) and a read-ahead in `ddram_ctrl`'s cache, each
under `MISTER_DE25`.

## 5. Video and audio

- Route A: core clocks from BF23 only; `CLK_VIDEO = clk_114` (the selected one), `ce_pix` 7/14/28 MHz as on the
  DE10; the shell's `pll_pix` drives HDMI; `vsync_adjust` trims V16 only. Frame rates follow `clk_sys`, so they are
  the DE10's within 0.15 ppm: about 49.92 Hz PAL (313 lines x 227 CCK) and 59.83 Hz NTSC, not 50 / 59.94. Main's
  Integer-N pixel-clock solver must find a V16 rate for these with `vsync_adjust` 1 and 2 (MR11).
- `video_mixer` (gamma, hq2x, scanlines), the crop/blank logic driven by `hps_ext` `0x2C`/`0x2D`, `VIDEO_ARX/ARY`
  from the FB size: unchanged.
- RTG: `MISTER_FB=1`, `MISTER_FB_PALETTE=1` carried. The core's `FB_BASE` (core address `0x2700_0000` + offset,
  translated by the window offset of 4.4) goes to `ascal` when Main's scan-out block is not showing
  (`sys_top_de25.sv:1099`, `FB_EN <= scan_en | fb_en`, scan-out wins). PSX and N64 already set `MISTER_FB=1`; the
  palette path (`MISTER_FB_PALETTE`) is lint-covered only, and Minimig is its first board user (R5).
- **RTG bandwidth.** `ascal`'s burst is 256 bytes unless `MENU_CORE` is defined (`sys_top_de25.sv:81-85`). On the
  shared port 256-byte bursts reached about 290 MB/s; 1920x1080x32 at 60 Hz needs 498 MB/s, and the Menu needed
  2048-byte bursts (BR `de25-memory-interfaces.md`, "Rate of a framebuffer read"). So 1080p32 RTG will probably
  underrun. Plan: framework request FR1 (a burst-size macro not tied to `MENU_CORE`, e.g.
  `MISTER_DE25_ASCAL_BURST=2048`) and a fit/board item with it; board test B7 runs the RTG mode matrix (1920x1080 at
  8/16/32 bpp, 1280x720 at 16/32, 640x480 and 800x600 palette modes) at 256 and, once FR1 exists, 2048 bytes. Until
  a mode passes, it is listed as unsupported in the DE25 README (the driver's mode list cannot be capped from the
  core). `MISTER_DE25_DDRAM2_FB` (RTG VRAM in `DDRAM2`, scaler reading the fabric memory) stays the later route if
  `DDRAM` cannot carry 1080p32.
- MT32-pi LCD overlay: kept (inert without MT32-pi).
- Audio: Paula, filters, Toccata, CDDA, drive sounds mixed on `CLK_AUDIO` as on the DE10 (`Minimig.sv:1549-1615`).
  The selectors' momentary stop at a region change (2.3) is seen by the audio CDC as a silent gap.

## 6. Host transit

### 6.1 What Main serves on this board (READ)

Main v0.7.8 (`src/l4_app/include/app/proven_lw_reach.h:18-20`) serves only the LW **PAD** directory entry on the
DE25; LW EVT, OSD, LANE and SECTOR are built but not used (DE25.md, "Pads over LW", agrees). It uses OCRAM OSD,
OCRAM SECTOR/MOUNT, OCRAM FIO, OCRAM EVT and the OCRAM UIO frame lane.

Almost every Minimig path bypasses `hps_io`: floppy (`IO_FPGA` into `paula_floppy.v`), IDE/CD/CDDA/keyboard/mouse/
crop (`hps_ext.v` on `EXT_BUS`), Kickstart and config (`userio.v`, `IO_UIO` `0xF0`-`0xFC`). There are no `hps_io`
sd slots and no ioctl downloads, so SECTOR, MOUNT and the FIO download block have nothing to attach to. OCRAM ring-1
frames (FIO + UIO) replay whole link transactions onto `sys_top`'s link nets, which `EXT_BUS` copies, so `hps_ext`,
`userio` and `paula_floppy` decode them unchanged; only write-only words can ride them.

### 6.2 Tier table

| Path | Today | DE25 tier (build 1) | Later | Main work |
|---|---|---|---|---|
| Joysticks 0-3, analog 0/1 | `hps_io` | **LW PAD** | | none |
| Mouse, keyboard, OSD keys | `hps_ext` `0x04-0x06` | SPI | (OCRAM UIO, not worth it) | none; never LW KBM (Minimig does not use `ps2_*`) |
| OSD picture | `osd` `0x20` | **OCRAM OSD** | | none |
| Status word, MT32 info | `hps_io` `0x1E`, `0x36` | **OCRAM EVT** | | none (as N64) |
| RTC | `hps_io` `0x22` | SPI | | none |
| Config `0xF1-0xFC` | `userio` UIO | SPI | OCRAM UIO | MR5 |
| Kickstart / ext ROM upload | `userio` `0xF0`, 1 byte per link word | SPI | **OCRAM UIO** | MR5 |
| Floppy | `paula_floppy` `IO_FPGA`, reply in the same transaction | SPI | stays (capture REPLY, `MISTER_OCRAM_LANE`, is built but cannot coexist with `MISTER_OCRAM_EVT` and Main does not serve it) | MR12: never send select-1 frames to Minimig |
| IDE/HDF data host->core | `hps_ext` `0x61` | SPI | **OCRAM UIO** | MR6 |
| IDE/CD status poll, data core->host | `hps_ext` `0x63`, `0x62` | SPI | stays | none |
| CD32 / CDTV / CDDA data host->core | `hps_ext` `0x61` | SPI | OCRAM UIO | MR6 |
| Video crop | `hps_ext` `0x2C`, `0x2D` | SPI | stays | none |
| A2065, share, drive sounds, RTG | DDR | `DDRAM` (4.4) | | MR2 |

### 6.3 Macros

Build 1 sets: `MISTER_DE25`, `MISTER_LW`, `MISTER_LW_PAD`, `MISTER_DE25_VIDEO`, `MISTER_DE25_SI5332`,
`MISTER_DE25_UP`, `MISTER_DE25_DDRAM2`, `MISTER_OCRAM`, `MISTER_OCRAM_OSD`, `MISTER_OCRAM_EVT`, `MISTER_OCRAM_FIO`
with `MISTER_OCRAM_FIO_GAP=5`, `MISTER_OCRAM_UIO`, `MISTER_FB=1`, `MISTER_FB_PALETTE=1`.

Not set: `MISTER_LW_EVT` (the Template sets it; it cannot coexist with `MISTER_OCRAM_EVT`, and Main does not serve
it here), `MISTER_LW_OSD`, `MISTER_LW_KBM`, `MISTER_LW_LANE`, any SECTOR/MOUNT tier, `MISTER_OCRAM_LANE`, every
`MISTER_DISABLE_SPI_*`, `MISTER_DE25_DDRAM2_FB`, `MISTER_DE25_DDRAM2_CPU`.

FIO + UIO (about 120-160 ALMs) have no user until Main does MR5/MR6; they are built now so Main can develop against
a real core, and are fit lever L3 if ALMs run out.

**Select 1 hazard.** `MISTER_OCRAM_UIO` needs `MISTER_OCRAM_FIO`, and C_K[9]'s select mask then always advertises
select 1, the FPGA select (OCRAM_MAILBOX.md, "Records": "Only a `sel` in C_K[9]'s mask is served: 1 ..., and with
`MISTER_OCRAM_UIO` also 0, 2 and 3"). On Minimig the FPGA select is not `hps_io`'s download block: `EXT_BUS[35]`
(`io_fpga`, `hps_ext.v:92-97`) routes it to `paula_floppy`, so a generic file-download frame sent to Minimig would be
decoded as floppy commands. MR12 asks Main never to send select-1 frames to Minimig; FR2 asks the framework for a
select mask without select 1 (UIO and OSD only), which would make it impossible by construction.

### 6.4 The SPI fallback guarantee

No `MISTER_DISABLE_SPI_*` is set, so every tier keeps its link path. A Main that serves no tier (or has not enabled
the LW window) runs every Minimig path over the link, exactly as on the DE10. The OCRAM UIO frames are write-only
copies of link words played onto the same nets, so the core's decoders see the same words either way; Main must
order them (MR5/MR6).

### 6.5 Core-side work

- **F1 (required): the `HPS_BUS` cut.** `Minimig.sv:76` passes `{HPS_BUS[45:42], ce_pix, HPS_BUS[40:0]}`. With
  `MISTER_LW` the bus is 384 bits (`sys/emu_ports.vh:40-44`); the cut would drop the PAD write arm (`HPS_BUS[94:46]`)
  and the presence bits (`[375]`, `[376]`), silently. Under `` `ifdef MISTER_LW ``:
  `{HPS_BUS[383:42], ce_pix, HPS_BUS[40:0]}`. Bit 41 is `hps_io`'s `ce_pix` input (`sys/hps_io.sv:604`) in both.
- **F2: `CONF_STR`** under `MISTER_DE25`: `"Minimig;", `SYS_LW_CAPS ";"` (field 1 becomes
  `AXI:40000:80000:LW,` with an empty last token; check Main's parser accepts it, else use the SNES form with a
  harmless token), no UART/MIDI field. The `J`/`jn`/`jp`, MT32 `I` and `V` lines unchanged.
- **F3:** the macros above in `Minimig_DE25.qsf`.
- **F4 (phase 2, with MR5/MR6):** `userio` and `paula_floppy` raise `IO_WAIT` one cycle after the strobe, inside the
  player's GAP - 3 rule at GAP 5. The `hps_ext` `0x61` sinks (IDE, Akiko, CDTV, CDDA FIFOs) have no wait; each must
  take one word per 5 `clk_sys` cycles. Bench `tb/de25/minimig_fio.sh` proves a ring-played sequence equals the
  SPI-played one at every sink.
- **F5 (future, shared framework file, not now):** an OCRAM EVT "core attention" cause from `ide_req`, `akiko_req`,
  `cdda_req`, `cdtv_req`, so Main stops polling `0x63`.

## 7. Quartus Prime Pro trap fixes

From a static sweep of every file the DE10 build reads (`sys/` excluded: the framework replaces it), confirmed by
reading the sites marked READ. Fix all HIGH items before fit 1; the build's 16788 gate catches the rest.

| # | Trap | Sites | Fix under `MISTER_DE25` |
|---|---|---|---|
| 1 | 16746/16788 forward references, 255 hits in 19 files (44 initialised declarations after first use, 70 regs, 141 instance-driven wires) | `Minimig.sv` 87, `cpu_wrapper.v` 55, `agnus.v` 36 (`data_blt` 16-bit read before its declaration: an implicit 1-bit net would corrupt the custom-chip read bus), `ide.v` 18, `fastchip.v` 10, `gayle.v` 8, `paula_floppy.v` 7, `sdram_ctrl.v` 6, `agnus_beamcounter.v` 6, `minimig.v` 5, `userio.v` 4, `hps_ext.v` 4 (incl. `localparam` forward refs at `:99-100`), `cart.v` 3, `denise.v`, `ddram_ctrl.v`, `MiSTerFloppyi2c.v`, `MiSTerFloppyRAWIO.v` 2 each, `rtg.v`, `minimig_bankmapper.v` 1 | declare above first use; `wire x = e;` becomes an early `wire x;` and `assign x = e;` (SNES 5a30229 pattern); worklist committed as `de25/fwdref-worklist.txt` |
| 2 | SV `.*` port connection to names declared later | `Minimig.sv:152` `hps_ext hps_ext(.*, ...)`: 19 names declared after it (`clk_sys` at 160 ... `cdda_flush` at 1566) | move the instance below its last name (no logic change) under the guard |
| 3 | 16754 initialiser inside `always` (READ) | `hps_ext.v:116-118` (`ide_cs`, `cdda_cs`, `cdda_cs_flush`), `rtl/userio.v:440-441` (`ide_cfg`, `cpu_cfg`), `Minimig.sv:1333` (`alt`), `rtl/MiSTerFloppyi2c.v:68` (`old_st`), `Minimig.sv:195-196` (replaced on DE25) | hoist to module scope |
| 4 | 13458 `reg` driven only by a port (READ) | `Minimig.sv:71` `mister_floppy_status`; `rtl/fx68k/fx68k.sv:310` `Irc` | `wire` / `logic` |
| 5 | `inout reg` SDRAM DQ (READ) | `rtl/sdram_ctrl.v:49, :319` | S1: new file; S0: output and enable registers |
| 6 | altsyncram (no Agilex model) | `rtl/bram.vhd` (`dpram` used 17 times, all single-clock: `cpu_cache_new.v` 6, `akiko_nvram.v` 2 with `.mif` init, `rtg_blit.v` 2, `cdtv_nvram.v` 2, `cdtv_bridge.v` 1, `ide.v` 2); `rtl/denise_colortable_ram_mf.v` (256x32 DUAL_PORT, byte enables, OLD_DATA) | `de25/rtl/bram_a5.sv` (module `dpram`, same ports and generics) and `de25/rtl/denise_colortable_ram_a5.sv` (simple dual-port with byte enables, old data), listed in place of the originals in `files_de25.qip`; benched against `altera_mf` (`tb/de25/minimig_ram_a5.sh`); `.hex` init for the NVRAM |
| 7 | Cyclone V PLL and `pll_cfg` | `rtl/pll*.v`, `Minimig.sv:163-228` | section 2 |
| 8 | 272006 `ramstyle "M10K"` (READ) | `rtl/fpga-toccata/toccata_fifo.sv:25` | `"M20K"` |
| 9 | declaration initialiser plus `always_comb` writer (READ) | `toccata_fifo.sv:30, :32` | drop the `= 0` (same logic) |
| 10 | SDC: Cyclone V clock names; `entity:` prefixes Pro drops | `Minimig.sdc` (`derive_pll_clocks`, `cyclonev_pll|counter[N]`, `pll_hdmi` uncertainty, `*fx68k:*|Ir[*]` keepers) | `Minimig_DE25.sdc` with a pattern-must-match proc (SNES_DE25.sdc); `de25/sdc_disposition`: `Minimig.sdc|ported as Minimig_DE25.sdc` |
| 11 | ROM init paths | `cpu_cycles.v:55-56` `ram_init_file "rtl/tg68k/*.mif"`, `fx68k.sv:2477/2488` `$readmemb("microrom.mem")` | confirm in fit 1's RAM summary; DE25 path under the guard if all-zero |
| 12 | partly port-driven SV structs, `output logic` from submodule ports | `toccata.sv:58/136/197`, `toccata.sv:25-26/159-160`, `fx68k.sv:1810/1814/1620/251` | only if fit 1 flags them |
| 13 | mixed-language generics | `cpu_wrapper.v:262-278` TG68KdotC_Kernel (integer generics; no 2.6 risk) | read the parameter table after synthesis |
| 14 | First `EXT_BUS` user under Quartus Pro: no released DE25 port uses `hps_io`'s `inout [35:0] EXT_BUS` | `Minimig.sv:100, :151` (`hps_ext` via `.*`), `hps_ext.v:92-97` (bits 15:0 and 32 driven by the core, 31:16 and 33-35 by `hps_io`) | read fit 1's 16788 report and the undriven/ignored-net lists for every `EXT_BUS` bit; if Pro resolves the bidirectional port badly, split it into two unidirectional buses under the guard |
| - | No hits: 13356 (largest loop 16), 13630/17821 (ghdl synth clean), 13386, 13406, NATURAL sign loss (one guarded index, `TG68KdotC_Kernel.vhd:5081`, read at fit 1) | | |

Project rules: keep `SYSTEMVERILOG_2005`; no `VHDL_INPUT_VERSION` (the DE10 sets none); `ALLOW_POWER_UP_DONT_CARE`
off; no `SEED`; `VERILOG_CONSTANT_LOOP_LIMIT 2000000` (harmless); `SDC_FILE de25/de25.sdc` before every
`IP_FILE`; `files_de25.qip` flat with `-library work` on each VHDL file; every IOPLL placed (2.3).

## 8. Fit

No DE10 fit report exists for this tree. Task T02 compiles `375e344` on Quartus 17 for the DE10 ALM and M10K
figures. Estimate for the DE25: the `emu` entity's ALMs from T02's hierarchy table (not the top total, which
includes the DE10's own `sys`) + about 10K DE25 shell + 1,930 `DDRAM2` + about 1.2K OCRAM tiers + about 300 for the
selectors, FSM and quiesce + the split and window offset (about 150). Device: 46,800 ALMs, 358 M20K. M20K estimate:
about 60-90 blocks for the core (section 4.2's buffers at M20K packing) + 29 for `DDRAM2` + the shell's. Read fit 1 against this estimate: far under means swept logic
(SNES fit 1 at 56 %).

## 9. Main requirements

Not implemented here; the list goes to the Main session.

- **MR1 (baseline):** a current Main loads `Minimig_DE25` with its manifest, serves PAD, OCRAM OSD and OCRAM EVT,
  and runs every Minimig path over the link. Confirm nothing in Main's Minimig profile is DE10-only (the ladder,
  `Grant::Mailbox`).
- **MR2 (DDR map; Main's input is `de25/MAIN-DDR-REGIONS.md`, this is the reply for its check):**
  - a. Share page at aperture offset `0x07FF_4000` (core `0x27FF_4000`, CPU `0xA7FF_4000`): unchanged, as Main has it.
    All Minimig HPS regions sit in one 16 MiB window whose HPS base is one parameter (4.4); if Main prefers another
    base, the core moves the whole window and Main changes its share (and A2065) row by the same delta.
  - b. Build 1 touches HPS DDR only in the window, core `0x2700_0000`-`0x27FF_FFFF` (CPU `0xA700_0000`-`0xA7FF_FFFF`;
    used: RTG `+0`-`+0x7F_FFFF`, drive sounds `+0x80_0000`-`+0xBF_FFFF`, A2065 `+0xF0_0000`-`+0xF0_FFFF`, share
    `+0xFF_4000`-`+0xFF_5FFF`); Main's framebuffer (core `0x2000_0000`-`0x21FF_FFFF`) and scaler output are never
    addressed (4.4). The RTG region is also read by the scaler.
  - c. A2065: add the NIC mailbox row at aperture offset `0x07F0_0000` (core `0x27F0_0000`, CPU `0xA7F0_0000`),
    64 KiB, same layout, and service the ring there. Until then Main keeps the card off, as it does now.
  - d. Drive sounds: Main's input lists no loader. To ship them, load `drivesounds.bin` at aperture offset
    `0x0780_0000` (core `0x2780_0000`), at most 4 MiB; without it the item shows "No file" and the core plays nothing.
  - e. The A/B test build (no `DDRAM2`) additionally uses core `0x2800_0000`-`0x3FFF_FFFF` (CPU `0xA800_0000`-
    `0xBFFF_FFFF`) for fast RAM, covering the Clean-HDMI copy address `0x3100_0000` and `mister-core@b0000000`.
    Main must not place anything there while that image runs. Test image only, never on the card.
- **MR3:** with `DDRAM2`, wait for `SHELL_STAT` bit 3 (or report bit 4) before the first `userio` write after a load
  (the core is held in reset about 1.2 s); the Kickstart upload starts after it. On bit 4 (CRAM_FAIL, calibration
  failed): the core stays in reset with no fast RAM, so Main should show an error ("fabric memory failed") and not
  upload; tell us what Main does today (test B14).
- **MR4:** keep the OCRAM RUN-drop rule before every load (generic).
- **MR5 (phase 2):** send `IoFrameSink` frames (Kickstart, ext ROM, config) through the OCRAM UIO lane when C_K[9]
  serves select 0, waiting for "played" before the next link word so reset/halt/release order holds.
- **MR6 (phase 2):** IDE and CD `0x61` data frames over the OCRAM UIO lane, same ordering rule; `0x62`/`0x63` stay
  on the link.
- **MR7:** keep Minimig keys and mouse off LW PAD KBM (true today).
- **MR8:** keep the scan-out block's CTRL bit 0 clear while Minimig shows RTG (scan-out wins over the core's FB).
- **MR9:** measure the DE25 link word rate and report Kickstart load time, IDE throughput and floppy track time;
  the estimate (2-3.6 us per acked word) gives 4-7 s per 1 MB Kickstart over SPI, the case for MR5.
- **MR10:** confirm the DE25 link ack timeout (`boards_table.h:331`, `Provisional{10'000'000ns}`) applies to every
  link word Minimig uses, including `IO_WAIT`-held ones; a region switch stops `clk_sys` for microseconds (2.3).
- **MR11:** the Integer-N pixel-clock solver finds V16 rates for Minimig's 49.92 Hz PAL and 59.83 Hz NTSC with
  `vsync_adjust` 1 and 2 (5), including interlace and the RTG modes' own rates.
- **MR12:** never send select-1 (FPGA select) OCRAM frames to Minimig: on this core select 1 is the floppy
  (6.3, "Select 1 hazard"). Only selects 0, 2, 3 (MR5/MR6 and OSD).

### 9.1 Framework requests

Not implemented here; the list goes to the framework (Template `de25-framework-routea`).

- **FR1:** an `ascal` burst-size macro not tied to `MENU_CORE` (e.g. `MISTER_DE25_ASCAL_BURST`), for RTG at 1080p (5).
- **FR2:** an OCRAM UIO build whose C_K[9] mask leaves out select 1 (UIO and OSD selects only) (6.3).
- **FR3:** for the A/B build only: keep `pll_audio` on `clk_br` at its HVIO site without `MISTER_DE25_DDRAM2`, so the
  freed IO96B site can carry a core clock (2.3, fallback c). Optional.
- **FR4 (question):** whether a clock-control output may drive `SDRAM_CLK` through `de25_sdram_clk`, or the
  forwarder needs a DDIO form for a selected clock (3.2).

## 10. Risks and fit levers

### 10.1 Risks

| # | Risk | Mitigation |
|---|---|---|
| R1 | tRCD: S0 is 2.1 % under the sheet; S1 moves the first cache fill one `clk_114` | S1 by default with the lockstep proof; S0 only with D1 and a board soak |
| R2 | Core-clock selectors are new (no port has muxed a core clock); a switch can land while the CPU runs (68k `RESET`, 2.1) and memory traffic is live | quiesce-first FSM (2.3); bench T09 at worst selector phase; board B6 incl. a `RESET`-instruction switch |
| R3 | Silent Pro synthesis differences (forward refs, `.*`, 16754) | fix before fit 1; 16788 gate; fit-1 ALM check |
| R4 | Fast-RAM latency in `DDRAM2` vs the DE10 | latency gate 4.5; A/B build D4 |
| R5 | First `MISTER_FB_PALETTE` user on the DE25 (`MISTER_FB` itself runs in PSX and N64) | board test B7 early; scan-out precedence documented (MR8) |
| R6 | A2065 page moved on the DE25 (`0x27F0_0000`): a DE25-only constant in a shared file | one parameter, guarded; Main's row MR2c; bench T10 checks the split routes it to `DDRAM` |
| R7 | Refresh starvation under a slot-filling CPU loop (DE10 has it too) | bench count; D2 |
| R8 | Fit: Minimig's DE10 size is unmeasured | T02 first; levers 10.2; staged drop 1.2 |
| R9 | Link speed: Kickstart, HDF and floppy over SPI are slower than on the DE10 | MR5/MR6 later; usable at normal speed |
| R10 | Timing closure: every core clock passes the cascade (extra jitter, DE25_PLL caveat 5; N64 saw 0.74 ns) and a selector with logic cells ahead of the clock network (DE25_PLL 2.3); dense single-cycle `clk_114 <-> clk_sys` crossings (CPU phase enables, `ram_ready`/`cpuRD`, `fastchip`); the DE10 already needed a blanket `clk_sys -> clk_114` multicycle and 0.4 ns fitter adders | port those clock-level constraints for both families (2.3); read `clk_114 <-> clk_sys` skew in G1; time NTSC at 114.545 MHz; fit 1 must close both families with no new exceptions beyond the DE10's |
| R11 | Clock resources: three selectors from an HVIO 6F PLL have never fitted (one clock gate in bank 6F) | gate G1 before T08-T10; fallbacks (a) 6H site, (b) S0, (c) no-`DDRAM2` layout (2.3) |
| R12 | RTG at 1080p32 underruns with 256-byte `ascal` bursts | FR1; B7 mode matrix; unsupported modes documented; `DDRAM2_FB` later (5) |

### 10.2 Levers, in order

L1 `CONF_STR_BRAM(1)`; L2 compile out the user-port features (MT32-pi, SNAC, MiSTer floppy adapter, UART) under
`MISTER_DE25`; L3 drop FIO/UIO; L4 `MISTER_DISABLE_ADAPTIVE` / `_DOWNSCALE` (not `_VGA_SCALER` without checking
`VGA_SCALER = FB_EN`); L5 drop `DDRAM2` (D4); then section 1.2.

## 11. Files and tasks

### 11.1 File-by-file

New, DE25 only (the DE10 build never reads them):

| File | What |
|---|---|
| `sys/`, `de25/` (framework part), `docs/`, `tb/` | one `git archive` of Template `439235e` (`sys de25 docs tb`); the DE10's `sys/` gains the framework's guarded text plus upstream's `arcade_video.v` fix (claimed by recon: the core's `sys/` is Template d6324f2 otherwise; verify at import) |
| `.gitignore` | `/gen/ /dni/ /qdb/ /tmp-clearbox/ /.quartus-run/ /de25/baseline /de25/baseline_hps.tcl` |
| `Minimig_DE25.qpf`, `Minimig_DE25.qsf` | from `Template_DE25.*`, section 6.3 macros, section 7 rules, PLL sites (2.3); required lines (DE25.md, lint (U)): `IP_FILE de25/ip/de25_emif_b.ip` and `SOURCE_TCL_SCRIPT_FILE de25/de25_lp4b_pins.tcl` (with `DDRAM2`), `IP_FILE` for `de25_pll_up.ip` (with `core_up`) and `de25_pll_vid.ip` (with `vid_mhz`), `mm_clkmux.ip` |
| `Minimig_DE25_ab.qsf` (revision) | the A/B build of D4: no `MISTER_DE25_DDRAM2`, no EMIF lines, its own site lines (4.3) |
| `Minimig_DE25.sdc` | section 2.3 and 7 #10 |
| `de25/core_up`, `de25/vid_mhz` | section 2.2 (phase P from 3.3) |
| `de25/files_de25.qip` | flat list; `rtl/bram.vhd`, `rtl/denise_colortable_ram_mf.v`, `rtl/pll.qip` (and `rtl/sdram_ctrl.v` under S1) replaced |
| `de25/rtl/pll.sv` | `pll` wrapper: cascaded PAL `de25_pll_core` with `permit_cal`, NTSC `de25_pll_vid` with gate, three selectors, region FSM, `locked` synchronisers |
| `de25/ip_core/mm_clkmux.ip` | the clock-control IP copy (D3) |
| `de25/rtl/sdram_ctrl_a5.v` | S1 controller |
| `de25/rtl/bram_a5.sv`, `de25/rtl/denise_colortable_ram_a5.sv` | RAM forms |
| `de25/rtl/minimig_ddr_map.vh` | the one parameter block of 4.4 |
| `de25/rtl/minimig_ddr_win.sv` | the port-A window offset on `DDRAM_ADDR` and on `FB_BASE` (4.4) |
| `de25/tools/ddr_map_check.py` | the static map check of 4.4 |
| `de25/fwdref-worklist.txt` | the forward-reference worklist of section 7 #1 (committed with this revision) |
| `de25/probe/` | G1's clock-skeleton probe project (2.3) |
| `de25/sdc_disposition`, `de25/tools/fwdref16788.allow` | gates |
| `tb/de25/minimig_de10_same.sh` + `.allow`, `minimig_sdram.sh`, `minimig_split.sh`, `minimig_ram_a5.sh`, `minimig_clksw.sh`, `minimig_fio.sh` | benches |
| `de25/ROUTEA-NOTES.md` | the running log; README DE25 section at release |

Guarded edits to shared files:

| File | Edit |
|---|---|
| `Minimig.sv` | `CONF_STR` (F2); `HPS_BUS` (F1); `pll`/`pll_cfg` block -> `pll` wrapper; `hps_ext` instance moved; forward refs; `alt` and `mister_floppy_status`; `de25_ddram_split` and `DDRAM2_*` wiring; debug word |
| `hps_ext.v` | 16754 hoists; `localparam` order; forward refs |
| `rtl/userio.v`, `rtl/MiSTerFloppyi2c.v` | 16754 hoists; forward refs |
| `rtl/fx68k/fx68k.sv` | `Irc` |
| `rtl/fpga-toccata/toccata_fifo.sv` | `M20K`; initialisers |
| `rtl/A2065/a2065_ddr3_mailbox.v`, `rtl/rtg_blit.v`, `rtl/drive_sounds.v` (default parameter only) | bases from `minimig_ddr_map.vh` (same values, except the A2065 base) |
| `rtl/ddram_ctrl.v` | the m0 split, port-A arbiter, optional port-A FIFO, `DDRAM2_*` ports and `ddr_idle` (4.3); latency counter behind `MINIMIG_DE25_DDRLAT`; forward refs |
| `rtl/sdram_ctrl.v` | only under S0: `inout reg`, quiesce input/`parked` (2.3), forward refs |
| `agnus.v`, `cpu_wrapper.v`, `ide.v`, `fastchip.v`, `gayle.v`, `paula_floppy.v`, `agnus_beamcounter.v`, `minimig.v`, `cart.v`, `denise.v`, `MiSTerFloppyRAWIO.v`, `rtg.v`, `minimig_bankmapper.v` | forward refs |

Owner decision D5: guarded edits in `Minimig.sv` (default, one file to sync with upstream) or a DE25-only top
`de25/Minimig_DE25.sv`.

### 11.2 Tasks

| # | Task | Gate |
|---|---|---|
| T01 | this spec | |
| T02 | DE10 Q17 compile of `375e344` on a `git archive` copy: ALM, M10K, timing baseline | report saved in `de25/` notes |
| T03 | framework import, `.gitignore`, `fetch-baseline.sh` | `de10_same` (sys only) |
| T04 | `minimig_de10_same.sh` with BASE = upstream `375e344` (pinned by SHA, not by a task name, so it stays unambiguous after the framework import), planted fault | fails on the fault, passes clean |
| T05 | revision files, qip, `core_up`, `vid_mhz`, `ddr_map.vh`, `ddr_map_check.py`; send the 4.4 layout (window base, offsets, MR2) to Main's maintainer | `port-check --pre`, `lint-a5 --strict`, `ddr_map_check.py`; Main's layout check back before T12 |
| G1 | clock-skeleton probe fit (2.3), one Quartus build via `run-queue.sh`; also the A/B site variant | site lines chosen and recorded before T08-T10 |
| T06 | legality pass (section 7 #1-4, 8, 9, 11-13) | `de10_same` |
| T07 | RAM forms + bench | `minimig_ram_a5.sh` |
| T08 | S1 controller (with quiesce) + datasheet/lockstep bench (and S0 legality form) | `minimig_sdram.sh`; first-fill analysis written |
| T09 | clocks: `pll.sv`, selectors, region FSM, SDC | `minimig_clksw.sh`; ipgen "Able to implement" for both PLLs |
| T10 | `DDRAM2` split + bench + latency counter | `minimig_split.sh` |
| T11 | `emu` wiring: F1, F2, macros; debug word | `de10_same` |
| T12 | DE25 fit 1 (one Quartus build at a time, `run-queue.sh`) | fwdref, powerup, parameter tables, RAM summary, ALMs vs section 8, HPS IO hash `DF9589F2...`, timing |
| T13 | SDRAM tester branch `de25-memtest-mmctl` (S1 per phase, S0) | builds; handed to the owner |
| T14 | DE10 Q17 compile of the branch head | compiles; ALMs equal T02's within noise |
| T15 | FIO/UIO pacing bench (F4) | `minimig_fio.sh` |
| T16 | release build: `_Computer/Minimig_YYYYMMDD.{rbf,json}`, fork tag `de25-minimig-YYYYMMDD`, README DE25 section | owner board results B0-B6 |
| T17 | Buildroot card entry (`package/de25-cores`: list line `mcfbytes/Minimig-AGA_MiSTer:de25-minimig-YYYYMMDD:Minimig_DE25:_Computer:Minimig_YYYYMMDD`, licence "GPL-3.0 (Minimig)", hashes, `docs/de25-sdcard.md`), direct to master | `check-core.py` |

## 12. Test plan

Sims and static checks: T04, T06-T10, T15 benches (T10's `minimig_split.sh` also checks A2065 ring ordering: ring
entries and the mailbox RAM written by the card are seen by a modelled reader in write order, under a blitter and
drive-sounds load and a scaler-held port A); `ddr_map_check.py`; `port-check --pre/--post`; `lint-a5 --strict`; `de10_same` after
every edit, on a clean tree (a leftover `build_id.v` fails it).

Fits: DE25 fit 1 read in full before any board run; DE10 Q17 compile at T02 and T14.

Debug provisions (never shipped): a 32-bit debug word on screen behind a commented-out qsf macro
(`MINIMIG_DE25_DBGSTAT`; reuse the MT32 LCD overlay's text path or a small hex overlay), showing the three `locked`
bits, the region select, `parked`, `ddr_idle`, `DDRAM2` ready (and CRAM_FAIL), the SDRAM init state and the first
DDR error; `MISTER_DE25_PROBE` clock
meter build for B0.

Board tests, run by the owner or the main session, in order:

| # | Test | Pass |
|---|---|---|
| B0 | shell status, `locked` bits, clock meter on PAL and NTSC | `clk_sys` 28.375164 / 28.636364 MHz within the meter's error; no lock loss |
| B1 | SDRAM tester sweep (3.3), both regions | a clean window at least 2 ns wide; chosen point clean 20 min |
| B2 | Kickstart boot: A500 OCS (1.3) and A1200 AGA (3.x) to the insert-disk screen, PAL and NTSC | picture; frame rate equal to the DE10's measured rate (about 49.92 Hz PAL, 59.83 Hz NTSC) within 1 ppm-class meter error |
| B3 | ADF floppy: Workbench boot, a game, a write and read-back | works; load time noted |
| B4 | HDF: classic and fast IDE, boot and write | works; throughput noted |
| B5 | mouse, keyboard, joystick (PAD over LW and over SPI) | works |
| B6 | region change ten times each way: (i) Main's menu + Main's reset; (ii) option changed, then a 68k `RESET` instruction from running software (a small test program); (iii) as (ii) with RTG shown and drive sounds playing (DDR traffic in flight) | no hang; correct clock each time; Kickstart checksum (a ROM-checksum tool) and a chip-RAM pattern written before the switch verify after it |
| B7 | RTG mode matrix (5): 1920x1080 at 8/16/32 bpp, 1280x720 at 16/32, 800x600 and 640x480 palette modes; blitter-heavy redraw; at 256-byte bursts and with FR1 | correct picture, no underrun streaks; failing modes listed as unsupported |
| B8 | CD32 game with CDDA | boots, audio |
| B9 | CDTV title | boots |
| B10 | latency gate 4.5 benchmarks against the DE10 | fast RAM not slower; chip RAM equal |
| B11 | drive sounds, Toccata | audible (drive sounds needs MR2d) |
| B12 | A2065, including ring ordering under a ping flood with RTG and drive sounds running | needs MR2c; no lost or reordered packets |
| B13 | `$DD` share page read and write from the Amiga and from Main, in PAL and in NTSC, with an RTG screen shown | files round-trip intact (the only HPS region build 1 uses with Main) |
| B14 | CRAM_FAIL (`SHELL_STAT` bit 4): forced by a debug build that holds the EMIF in reset | the core stays in reset; record what Main shows (MR3) |
| B15 | reload timing: core load -> `DDRAM2` calibration -> Kickstart upload (MR3), ten loads, cold and warm | boots every time; time to the insert-disk screen recorded against the DE10 |
| B16 | SDRAM soak in the real core image: an Amiga memory tester on chip and slow RAM, 30 minutes or more, at the chosen phase, each region | zero errors |

## 13. Owner decisions (the implementation proceeds on the defaults)

| # | Decision | Default |
|---|---|---|
| D1 | SDRAM form: S1 (datasheet-clean, tRCD 3 clocks; first cache fill one `clk_114` later, must be shown CPU-invisible; needs a third selector and its own SDRAM clock path, so the region switch must keep command and clock coherent across two selectors) or S0 (DE10-identical controller; tRCD = **one SDRAM clock**, 17.62 ns, 2.1 % under the sheet, which is the class of the hard rule "1-clock tRCD fails on the DE25" and needs your explicit exception; SDRAM clock coherent with commands by construction; two selectors, so it is also G1's fallback (b)) | **S1**; S0 built as the A/B tester image; S0 ships only with your yes |
| D2 | Refresh starvation, if the bench finds it: measure only, or force refreshes (steals chipset slots) | **measure only** |
| D3 | Region selectors: core-local copy of the clock-control IP, or a framework "core alternate rate" feature | **core-local copy** |
| D4 | Fast RAM in `DDRAM2` (private, +1,930 ALMs and 29 M20K, 1.2 s calibration per load) or `DDRAM` (shared with the scaler). Tied to the clock plan: without `DDRAM2` the IO96B site `N84` is free (G1 fallback c) | **`DDRAM2`**, subject to gate 4.5 |
| D5 | Guarded edits in `Minimig.sv` or a DE25-only top | **guarded edits** |
| D6 | HPS DDR addresses: one 16 MiB window at core `0x2700_0000` (`MM_DDR_WIN_WBASE`), so every DE10 address is kept except the A2065 page, which moves into the window at +`0xF0_0000` (core `0x27F0_0000`); alternative: keep `0x1FF0_0000` (CPU `0x9FF0_0000`, outside Main's aperture, in the scaler node's tail) | **window at `0x2700_0000`, A2065 at +`0xF0_0000`**, PROVISIONAL until Main's maintainer checks the layout (T05) |
| D7 | FIO + UIO built before Main uses them | **built** (lever L3) |
| D8 | Staged feature drop order if the fit fails (1.2) | A2065, Toccata, CDTV, RTG blitter, CD32 |
| D9 | RTG VRAM/blitter on the shared port: accept a measured gap against the DE10 (4.5), or move RTG to `DDRAM2_FB` once proven | **accept only if B7/B10 pass at the documented modes**; otherwise unsupported modes listed |
| D10 | Region-switch clocks: G1's site fallbacks in order (a) 6H site, (b) S0, (c) no `DDRAM2` | **(a)** if G1 fails at `X106_Y2` |

## Appendix A. Review response (review of `a09d06d`, 2026-12-20)

Each finding was checked against the source before the change; none was rejected. "Partly" means the finding is
right but the stated mechanism or fix differs as noted.

| # | Finding | Verdict | Where |
|---|---|---|---|
| 1 | NTSC PLL's selectors may not fit at the 6F HVIO site | accepted (DE25_PLL.md 1.1: one gate for `X121_Y6`/`X106_Y2`) | 2.3 gate G1 and fallbacks a-c; R11; D10; task G1 |
| 2 | region switch can corrupt SDRAM; a 68k `RESET` applies it while running | accepted (`_cpu_reset_in` = `cpu_nrst_out`, the CPU's reset output; `reset_d` excludes the Amiga reset) | 2.1, 2.3 quiesce-first FSM and bench; 3.4; B6; D1 |
| 3 | split after `ddram_ctrl` ties fast RAM to HPS-DDR worst case | accepted (`a2065_ddram_arbiter` holds `busy` until all read beats return) | 4.3: split on m0 inside `ddram_ctrl`, m1 on port A only |
| 4 | posted-write FIFO on the wrong port | accepted | 4.3: port-A FIFO, barrier waits for drain, read-after-write check |
| 5 | latency gate compares only a mean, no load | accepted | 4.5: histogram, max, late-`ram_ready` count, loaded runs, RTG VRAM and blitter |
| 6 | RTG at 1080p32 likely underruns | accepted (`ASCAL_BURST = 256` unless `MENU_CORE`) | 5; FR1; B7 matrix; R12; D9 |
| 7 | "one parameter block" not met | accepted | 4.4: movable 16 MiB window, `FB_BASE` translated, `A_LO/HI` derived, `ddr_map_check.py` |
| 8 | select-1 frames would reach the floppy | accepted (`io_fpga` = `EXT_BUS[35]` -> `paula_floppy`) | 6.3; MR12; FR2 |
| 9 | one SDRAM phase for two clock paths; selector-driven `SDRAM_CLK` unproven | accepted | 3.2, 3.3 (`P_PAL`, `P_NTSC`); G1 pin delay; DDIO fallback; FR4 |
| 10 | timing closure missing from risks | accepted (`Minimig.sdc` tail: counter[1]->counter[0] multicycle, 0.4 ns adders) | 2.3 SDC; R10 |
| 11 | fit estimate double-counts the shell | accepted | 8 |
| 12 | drive sounds read raw `DDRAM_DOUT` | partly: with the old split it was equal in practice (every drive-sounds read is port A, so `m_dout = a_dout` when its strobe fires), but fragile; with the new split `DDRAM_DOUT` is exactly the port-A stream m1 sees | 4.3: explicit port-A data net for `drive_sounds` and `mem2_readdata`; m0 on `m_dout` |
| 13 | no-`DDRAM2` A/B build underspecified | accepted | 4.3 A/B paragraph and sites; 4.4; MR2e; `Minimig_DE25_ab.qsf` |
| 14 | not the first `MISTER_FB` core | accepted (`PSX_DE25.qsf:63`, `N64_DE25.qsf:47`) | 1.1; 5; R5 |
| 15 | PAL/NTSC separation figure | accepted: +9,205 ppm | 2.2 |
| 16 | B2 frame rates | accepted | 5; B2 |
| 17 | capture REPLY is built | accepted | 6.2 floppy row |
| 18 | revision-file details | accepted (bank 3A's two sites never ours; qsf lines; `DDRAM2_CLK` = `DDRAM_CLK`) | 2.3 sites; 11.1; 4.3 clocks |
| 19 | worklist in scratch | accepted | committed as `de25/fwdref-worklist.txt`; 7 #1 |
| 20 | T04 baseline | accepted | T04 pinned to `375e344` |
| 21 | missing tests | accepted | B6, B7, B12-B16; `minimig_split.sh` ring ordering; `minimig_clksw.sh` with DDR traffic |
| 22 | missing Main requirements | accepted; the ack timeout is now sourced: Main `boards_table.h:331`, 10 ms PROVISIONAL | 2.3; MR3 (CRAM_FAIL), MR10, MR11, MR2e |
| 23 | D1 should quote the hard rule | accepted | 3.2 S0; D1 |
| 24 | first `EXT_BUS` user under Pro | accepted | 7 #14 |
