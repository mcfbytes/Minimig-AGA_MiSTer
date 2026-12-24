# Route A notes: gate G1, the clock-skeleton probe (de25/SPEC.md 2.3)

Gate G1 must pass before T08-T10. The probe is `de25/probe/` (`g1_emu.sv`, built by `mktree.sh`), using the real
`de25/rtl/pll.sv`, the real qsf, the real sites and `Minimig_DE25.sdc`. Quartus Prime Pro 26.3.0.114 ran each build
through `/mnt/source/de25-bench/run-queue.sh`, one at a time. The logs are `/mnt/source/de25-bench/minimig-g1*.log`.

## Result: G1 PASSES with selectors that have no clock enable (g1f, S1, build 1 sites); every spec fallback failed

Chosen: **S1, build 1 sites unchanged, `de25/ip_core/mm_clkmux.ip` generated with `ENABLE=false`** (glitch-free
switchover kept). `de25/rtl/pll.sv` no longer stops the outputs (step 2 of SPEC 2.3): after `parked` and `ddr_idle` it
changes the select, and each selector stops low and restarts on the new PLL. g1f read: HPS IO hash
`DF9589F2...` (the baseline's); lint-a5 PASS; Agilex 5 placed no clock gate for the selectors (the shell's three
gates only); every core clock meets setup and hold at all corners (worst setup slack: `clk_114` 1.547 ns NTSC,
1.598 ns PAL; SDRAM clock 3.413 / 3.602 ns; `clk_sys` 5.055 / 5.429 ns; worst hold 0.000 ns). The owed readings
are below ("G1 STA readings").

| Build | Configuration | Result |
|---|---|---|
| g1 | build 1: S1 (3 selectors), NTSC PLL `IOPLL_X106_Y2_N346`, `DDRAM2` | Fitter: Error 175001/175006/24403. `mux_sdr` and `mux_114` clock gates: no legal location out of 4 |
| g1a | fallback (a): NTSC PLL at `IOPLL_X121_Y31_N846` | Fitter: Error 175001/175006. No core route from the HVIO PLL's third output (`O_OUT_CLK2`) at that site |
| g1b | fallback (b): S0 (2 selectors, 2 outputs per PLL), build 1 sites | Fitter: Error 175001/175006/24403. `mux_114`'s gate: no legal location |
| g1c | fallback (c): S0 without `DDRAM2` (`Minimig_DE25_ab.qsf`: `pll_audio` `X63_Y0_N0`, `pll_up` `X63_Y0_N84`) | Fitter: same class, `mux_114`'s gate unplaced |
| g1d | S0, build 1 sites, one enable and select register per selector | Fitter: same; Error 23276 "Could not find usable path between source core logic signal: OPORT_CORE_ROUTING and the clock gate: ENABLE[0]" |
| g1e | S0, build 1 sites, selectors generated without `ENABLE` | **fits**; timing met; HPS IO hash `DF9589F2...` |
| g1f | **S1 (3 selectors), build 1 sites, selectors without `ENABLE`** | **fits**; timing met; HPS IO hash `DF9589F2...`; lint-a5 PASS |

g1-g1d failed in periphery placement, before routing.

## What the fitter says (all builds)

- The fitter considers only four clock gates for a selector whose clock and enable come from core logic.
  `intelclkctrl`'s glitch-free selector is soft logic (`clksel_inst|reduce_or_0`) ahead of the gate. The four are
  `CLKGATE_X121_Y51_N151`, `CLKGATE_X121_Y4_N104`, `CLKGATE_X0_Y4_N104` and `CLKGATE_X60_Y4_N151`.
- At the three Y4 gates, no core-driven `ENABLE` path exists (Errors 175006/23276).
- At `CLKGATE_X121_Y51_N151`, the one core track into `ENABLE` is already taken by the shell. The wirecell `i46`
  drives `gate_fab` and `gate_ddr`'s enables (Error 24479/24480). With three selectors, the clock-input track is also
  taken: by `CLOCK2_50` into `gate_fab`/`gate_br`, and by `pll_up` into the core PLL's reference.
- One selector fits next to the shell (PSX's `pll_vid` did). The second does not. Moving PLL sites (a), dropping
  to two selectors (b), or freeing `N84` (c) does not change that count.

## What G1 decides

None of the spec's fallbacks a-c fit; option 3 below did, and is now the design. The other options stay on record:

1. **One selector for both clocks:** a single IOPLL whose reference is switched, so only the PLL changes and no
   output needs a selector. The IOPLL's hard reference-clock switchover takes two references and uses no clock gate.
   The PAL reference is `pll_up`'s 14.566929 MHz. The NTSC reference would have to be a second upstream at
   x1.009205 of it (14.701 MHz), with the same M/C. This needs a site and cascade study (DE25_PLL.md) and a
   `make-ip.sh` input.
2. **The framework frees the `X121_Y51` enable track:** for example, `gate_fab` and `gate_ddr` fed from a register
   the fitter can route elsewhere, or one framework gate instead of two. This is a framework request (FR, new).
3. **Selectors without `ENABLE` (CHOSEN, g1e/g1f fit):** the region FSM loses step 2 of SPEC 2.3 (stop every output low). Each selector then
   switches on its own after the quiesce, and `parked`/`ddr_idle` still hold all memory traffic. clk_114 and
   clk_sys come from the same PLL after the switch, so their 4:1 phase is restored. That still has to be shown on
   the bench (T09) and on the board (B6).
4. **One region per build (no live switch):** PAL and NTSC as two RBFs. That drops a DE10 feature (live PAL/NTSC
   change), so it breaks "never less than the DE10" and needs the owner.

## Clocks (unchanged, COMPUTED by `de25/tools/pll-search.py`)

| Clock | DE10 (MHz) | DE25 (MHz) | ppm vs DE10 |
|---|---|---|---|
| PAL `clk_sys` | 28.37515994 | 28.37516404 | +0.145 |
| PAL `clk_114` | 113.500640 | 113.500656 | +0.145 |
| NTSC `clk_sys` | 28.63635994 | 28.63636364 | +0.129 |
| NTSC `clk_114` | 114.545440 | 114.545455 | +0.129 |
| SDRAM clock (S1) | 56.750320 / 57.272720 (register, `clk_114`/2) | 113.500656 / 114.545455 at P | +0.145 / +0.129 |
| SDRAM clock (S0) | same | `clk_114`/2 register, as the DE10 | +0.145 / +0.129 |

## G1 STA readings (g1f database, quartus_sta only, 2026-12-20)

Script: `/mnt/source/minimig-g1f/sta-g1/g1_owed.tcl`, output `g1_owed.txt` there. The SDRAM clock's path from each
PLL's `out_clk[2]` through `mux_sdr` to the `SDRAM_CLK` pin:

| Corner | PAL (`pll_core`) | NTSC (`pll_vid`) | NTSC - PAL |
|---|---|---|---|
| Slow 100C | 9.248 ns | 10.064 ns | 0.816 ns |
| Slow 0C | 8.920 ns | 9.777 ns | 0.857 ns |
| Slow fix4a 0C | 9.082 ns | 9.996 ns | 0.914 ns |
| Fast 0C | 5.807 ns | 6.347 ns | 0.540 ns |

The two families differ by 0.5-0.9 ns at the pin, so each needs its own phase (`P_PAL`, `P_NTSC`): one board
measurement per family. The gap is up to 0.18 SDRAM clock periods.

`clk_114 <-> clk_sys` clock skew (from `get_timing_paths`, every path between the two):

| Corner | Family | 114->sys setup | 114->sys hold (worst slack) | sys->114 setup | sys->114 hold (worst slack) |
|---|---|---|---|---|---|
| Slow 100C | PAL | -0.905..-0.871 | 0.408..0.441 (0.173) | -0.450..-0.368 | 0.861..0.898 (0.337) |
| Slow 100C | NTSC | -1.231..-1.197 | 0.277..0.310 (0.334) | -0.319..-0.237 | 1.190..1.228 (0.038) |
| Slow 0C | PAL | -0.990..-0.972 | 0.419..0.442 (0.234) | -0.450..-0.402 | 0.963..0.991 (0.323) |
| Slow 0C | NTSC | -1.308..-1.290 | 0.278..0.302 (0.404) | -0.311..-0.263 | 1.282..1.311 (0.034) |
| Fast 0C | PAL | -0.588..-0.564 | 0.305..0.329 (0.001) | -0.332..-0.278 | 0.559..0.582 (0.145) |
| Fast 0C | NTSC | -0.761..-0.737 | 0.261..0.285 (0.075) | -0.289..-0.235 | 0.734..0.758 (0.000) |

(ns.) Hold is met everywhere, but with no margin at the fast corner: 0.001 ns PAL clk_114->clk_sys and 0.000 ns
NTSC clk_sys->clk_114. The selectors put about 1 ns of skew between the two clocks of a family. The first full fit
must re-read these. If hold goes negative, the fitter's hold fixing or a register on the path is the remedy, not a
phase change.

## The switch and reset (G1's condition: as the DE10)

Without a clock enable a selector changes over on its own (three flops per input, glitch-free), so the core must
not run across it. `de25/rtl/pll.sv` holds the core reset and the memory quiesce together, from before the select
moves until the new clock has run:

1. A change of `ntsc`, stable over two samples, with the target PLL locked: `quiesce` and the core reset (`rhold`:
   `locked` low, so Minimig.sv's `reset = ~locked | ...` rises) go up on the same `CLK_50M` edge.
2. Drain: `sdram_ctrl` parked (banks closed, no command) and `ddram_ctrl` `ddr_idle` (nothing owed or half-written
   on DDRAM or DDRAM2).
3. 31 cycles later the select moves; 127 cycles for the old clock to stop and the new one to start.
4. All three outputs toggle again (`running`), then 127 more cycles: the core reset falls.
5. `quiesce` falls 128 cycles later, after the `reset_d` pulse Minimig.sv makes when `reset` falls (8 `clk_sys`).
   That pulse resets both memory controllers, `sdram_ctrl` re-initialises the SDRAM, and the Amiga reboots.

This is the DE10's behaviour: there a region change re-tunes the PLL, `locked` falls, `reset` rises, and `reset_d`
pulses after the relock. Two consequences are the same on both boards and are not new: (a) a link word that arrives
while `reset` is high is acked, but its 0xF0 write is dropped, because `amiga_clk` in reset holds `cck` high; (b)
CPU writes in `ddram_ctrl`'s write queue and `sdram_ctrl`'s write buffer are lost at the `reset_d` pulse.

Bench: `tb/de25/minimig_clksw.sh` (T09). It runs the real `pll.sv`, Minimig.sv's `reset`/`reset_d`, `amiga_clk` and
the S1 controller on its SDRAM model. The PLLs are models, and `mm_clkmux` is a model of `intelclkctrl`'s selector,
plus one run on the generated RTL from g1f. Live chipset and CPU traffic runs throughout, and every third drain waits
28.6 us for DDR. Half of the switches come from a change of the chipset's latch with traffic live (a RESET
instruction re-latching `ntsc`), the other half from inside Main's user reset. Checks, all PASS at NTSC phases 0,
1234, 2222, 4400 and 7777 ps and SDRAM phases 5000/6000 ps:

- the select moves only with `reset`, `quiesce`, `parked` and `ddr_idle` all high;
- no runt phase on any output outside the reset, or on the SDRAM clock while a bank may be open;
- `reset` falls at least 32 `clk_sys` cycles after the select;
- no SDRAM command while parked, and 0 SDRAM timing errors;
- `clk_sys` rises with `clk_114`, and the controller's slot counter meets `c1` without a resync;
- every CPU read matches what the controller committed, and a final sweep reads back every word written.

Planted faults, each caught: reset raised at the select, reset released at the select, no drain, no DDR drain.
The DDR side of the drain is `tb/de25/minimig_split.sh`. Not covered: whether the framework's DDRAM `c` side
(`ddr_axi4`) tolerates `DDRAM_CLK`/`DDRAM2_CLK` (= `clk_114`) stopping for about 3 us while idle. It is drained
first, but this is a residual risk for board run B6. `DDRAM2` is `ddr_ll` since 2026-12-24: the split bench runs the
real one with its clock stopped at each switch.

## T10: the DDRAM2 split, the window offset, FB_BASE

`rtl/ddram_ctrl.v` under `MISTER_DE25`:

- `MISTER_DE25_DDRAM2`: the CPU cache and chip DMA port (m0) goes through `de25_ddram_split`. The window
  [`MM_DDR_WIN_LO`, +`MM_DDR_WIN_WORDS`) goes to DDRAM through the A2065 arbiter, everything else to DDRAM2
  (`DDRAM2_CLK = sysclk`). The A2065 port stays on DDRAM.
- Where the address leaves the core, `minimig_ddr_win_w` moves the window by `MM_DDR_WIN_WBASE - MM_DDR_WIN_LO`.
  Minimig.sv's FB_BASE goes through `minimig_ddr_win` (byte form). With today's map (`WBASE = LO`) both are wires.
- `quiesce` stops new m0 transfers and new A2065-port transfers; a write burst already started finishes.
  `ddr_idle` is registered: quiesced, nothing requested, the state machine idle, the hold empty, and pin-level
  counters of owed read words and open write bursts at zero on both ports. `ram_rd`/`ram_we` get a power-up value
  under `MISTER_DE25`, so the counters start from a defined bus.
- Window edges: `de25_ddram_split` routes a burst by its first beat, and a CPU cache miss reads two words, (cpu,
  cpu+1) or, on a descending stream, (cpu-1, cpu). At an edge the second word would come from the wrong port and
  sit in the stream buffer with the wrong data. The full bench found this (seed 5: a descending miss at the window's
  first word read the word below and the first word from DDRAM2). Under `MISTER_DE25_DDRAM2` a miss whose pair
  would straddle `MM_DDR_WIN_LO` or the window's end reads one beat, ascending, like a `ramshared` read without the
  swap. Every other read is unchanged. The edge flags are registered from `cpuAddr`, as upstream's `cpu_below_sb` is.

Bench: `tb/de25/minimig_split.sh`. It runs the real `ddram_ctrl` (DE25 + DDRAM2), `de25_ddram_split`, the arbiter and
the window modules, with Avalon models (random waitrequest, latency, a 28.5 us scaler hold on DDRAM). Runs: the
build's map, and a map with WBASE moved to 0x0300_0000. CPU traffic covers the window, fast RAM, fast RAM high and
the word just below the window; A2065-port traffic, region-switch quiesces, and a `reset_d` pulse on every third.
CPU regions are 256 words on each side of both window edges, plus fast RAM low and high. Checks: DDRAM2 never sees
a window address and no burst crosses an edge; every DDRAM burst lies inside [WBASE, +WORDS); every CPU and A2065
read returns what was written; once `ddr_idle`, nothing is owed and no command until `quiesce` falls; FB_BASE and
the word form at and around the window's edges. Runs map (seeds 1 and 5) and moved: PASS, about 60000 CPU ops and
24000 read checks each. Planted faults caught: no offset, no m0 quiesce, no A2065 quiesce, `ddr_idle` ignoring
owed words, edge bursts allowed.

## MR3 (calibration): `released`, the link, the Kickstart upload

- MR3a, verified in the framework RTL: `released = fabric_release & ~rst_lw` does not wait for DDRAM2 calibration.
  The link's ack is in the shell's `clk_sys` domain, reset by `rst_sys` only, and withheld only by the core's
  `io_wait`.
- MR3b, a real hazard with the default shell: under `MISTER_DE25_DDRAM2` the shell folds `~cram_ok` into the emu
  RESET. `amiga_clk` is then in reset and `cck` stays high, so `minimig_m68k_bridge` acks every host write
  (`_ta_n`) but never makes the bus cycle (`enable` needs `~cck`). Every 0xF0 Kickstart word sent during calibration
  is acked and lost (bench: 0 of 768 land).
- Fix, framework option **`MISTER_DE25_DDRAM2_SELF_HOLD`** (`sys/de25/sys_top_de25.sv`): the emu RESET no longer
  waits for `cram_ok`. The core holds its own DDRAM2 users instead. Minimig.sv's `cram_hold` stays high until
  `DDRAM2_BUSY` is first seen low (`ddr_axi4` and `ddr_ll` keep BUSY high until the port opens after calibration). It gates the
  68k reset (`cpu_rst`) and Paula's reset (`rtl/minimig.v`). It is the same state as Main's RST_CPU|HLT during an
  upload, so the upload path is the DE10's. If calibration fails, the 68k stays held: the board shows no boot, as
  it would with the shell's hold. The macro needs `MISTER_DE25_DDRAM2` (a guard fails the build otherwise), and
  `Minimig_DE25.qsf` sets it. Upstream it into Template with FR2.
- Bench: `tb/de25/minimig_mr3.sh` runs userio's 0xF0, the bridge, gary, the bank mapper, the SRAM bridge,
  `chipdma_arb` and the S1 controller on the SDRAM model. The resets and `cram_hold` copy Minimig.sv's text.
  - With SELF_HOLD, 768/768 words land as SDRAM WRITEs, in order, all during calibration. The 68k and Paula are
    held exactly until BUSY falls. Also run at GAP 7 and NTSC `clk_114`.
  - With the default shell, 0/768 land.

## Sink pacing (the wire contract, de25/MAIN-OCRAM-CONTRACT.md)

Bench: `tb/de25/minimig_fio.sh`. It runs the real `hps_ext.v`, `userio.v`, `minimig_m68k_bridge.v` and `amiga_clk`,
with a player modelled on `hps_ocram_fplay`: after each strobe, GAP consecutive cycles with IO_WAIT low, then the next
strobe, and the select drops after the last word's GAP cycles. GAP 4-7 all PASS:

- userio 0xF0: every second byte raises IO_WAIT one cycle after its strobe (the contract allows GAP-3). The player
  never strobes while it is high. All 4232 words reach the bus in order, with the right address and data.
  No IO_WAIT change is needed under `MISTER_DE25`.
- The 0x61 sinks (IDE, CDDA, Akiko, CDTV): each word from the fourth on is a one-cycle write pulse, at least two
  cycles apart. The data is held through the next cycle, which the Akiko and CDTV NVRAM/card high-byte writes need.
  These sinks take one word per cycle, so any GAP >= 2 is enough. Their FIFO depth is paced by Main through the
  req bits (0x63), as on the DE10.
- Records cut at RUN's fall, after an odd byte, after an even byte, and on a pending write: userio clears mrx,
  IO_WAIT and the byte toggle, and hps_ext clears its selects. The next record is written correctly, and no host_cs
  or IO_WAIT is left high. A write pending at the cut may be dropped; it was never acked.
- Emu RESET high (`RESET_HIGH=1`): every 0xF0 word is acked and none written (MR3b's hazard, as above).

Planted fault caught: userio without IO_WAIT.

## OCRAM FIO/UIO restored with the FR2 mask

- Framework change **FR2** (`sys/ocram_cfg.vh`, guard in `sys/hps_io.sv`): `MISTER_OCRAM_FIO_SELS` replaces
  `OCRAM_FIO_SELS`, the select mask in C_K[9] and the player's. It is legal only with `MISTER_OCRAM_UIO`. Without the
  macro, every file preprocesses to the same token stream as before, under the Template, N64, SNES, MemTest, old
  Minimig, none, DE10+LW+OCRAM+UIO and DE25+NOHDMI macro sets. The framework's own benches and goldens were run on a
  clone of Template 439235e with the change applied. Upstream it into Template later, with SELF_HOLD.
- `Minimig_DE25.qsf` and `Minimig_DE25_ab.qsf` set `MISTER_OCRAM_FIO`, `_FIO_GAP=5`, `_FIO_RING=13` and `_UIO` again,
  and `MISTER_OCRAM_FIO_SELS=13`, so C_K[9] = 0x000D0005: selects 0, 2 and 3, never select 1 (Minimig's floppy, MR12).
  Ring 1 is log2 13 at 0x7000; that is legal because there is no SECTOR and no DIAG (hps_ocram_rx's `g_fio_span`
  guard).
- Discrepancy, for Main: select 3 (`osd_vga`) has no decoder on the DE25 (`osd_sel({1'b0, io_osd_hdmi})`), so the
  agreed 0xD declares a select that plays into nothing. 0x5 (selects 0 and 2) would be exact. 0xD is kept as agreed.
  Main must not send select-3 frames to this core, or must expect them to be dropped.

## Minimig.sv (T11)

Under `MISTER_DE25`:

- F1/F2 (CONF_STR `SYS_LW_CAPS`, `ce_pix` on HPS_BUS) and the `pll` instance with `quiesce`/`parked`/`ddr_idle`.
- `sdram_ctrl_a5` without `sd_clk`, and `de25_sdram_clk` on the PLL's third output.
- The DDRAM2 ports and FB_BASE through the window.
- `cram_hold`.
- The A2065 forced off: `cpu_wrapper`'s `a2065_ena` is 0 and the card's `rst_n_sys` is 0.

The DE10 `pll_cfg` block is under `ifndef MISTER_DE25`. `minimig_de10_same.sh` passes with 0 allowlisted deltas.
`MINIMIG_DE25_S0` is not wired in Minimig.sv; S1 is the design.

## Main requirements (from this stage)

- C_K[9] 0x000D0005: do not send select-1 (floppy) frames; select 3 plays into nothing on this core.
- A complete record must keep RUN up until its last word's GAP cycles have passed (as `hps_ocram_fplay` does).
  Otherwise the last 0xF0 word of a record can be dropped.
- An Amiga reboot follows every region switch, as on the DE10.

## Main's layout review (de25/MAIN-LAYOUT-REVIEW.md, 2026-12-20) and what changed here

- Memory layout: accepted. `de25/rtl/minimig_ddr_map.vh` stays as it is, still marked PROVISIONAL until a Main
  release carries the rows.
- MR12: closed by the FR2 mask (above).
- MR3a/b: closed by SELF_HOLD (above).
- A2065 off on the DE25: done in T11.
