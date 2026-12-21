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
1.598 ns PAL; SDRAM clock 3.413 / 3.602 ns; `clk_sys` 5.055 / 5.429 ns; worst hold 0.000 ns). Still owed from the
g1f database (`/mnt/source/minimig-g1f`, kept): the `SDRAM_CLK` pin delay at both corners per family, and the
`clk_114 <-> clk_sys` skew per family (quartus_sta `report_timing` runs; no further build needed).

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

## Main's layout review (de25/MAIN-LAYOUT-REVIEW.md, 2026-12-20) and what changed here

- Memory layout: accepted. `de25/rtl/minimig_ddr_map.vh` stays as it is, still marked PROVISIONAL until a Main
  release carries the rows.
- MR12 hazard: today's Main sends select-1 frames to any core that advertises select 1 in C_K[9], and on Minimig
  those reach `paula_floppy`. The framework has no FR2 mask yet, so `Minimig_DE25.qsf` no longer sets
  `MISTER_OCRAM_FIO`, `MISTER_OCRAM_FIO_GAP` or `MISTER_OCRAM_UIO`. Main then refuses the OCRAM lanes and runs
  everything over SPI. OSD and EVT stay.
- "released independent of calibration" and "the link acks during calibration" (MR3a/b): the framework's
  `sys_top_de25.sv` holds the core's `reset` until `cram_ok` with `MISTER_DE25_DDRAM2`. Whether `released` and the
  link ack depend on that is the framework's behaviour. It must be checked before fit 1 (not changed here).
- A2065 card off on the DE25: T11 must force the card off under `MISTER_DE25` (not done; T11 not started).
