# DE25 build notes: fits, timing, clocks, testers

This file records the first full fits of the DE25 core (2026-12-21). The design reasons are in SPEC.md and
ROUTEA-NOTES.md; the tester is described in TESTER.md. Nothing here has run on a board.

## Build 1's four conditions (MAIN-LAYOUT-REVIEW.md), checked before the fit

| # | Condition | Where | Evidence |
|---|---|---|---|
| 1 | OCRAM FIO + UIO with the FR2 mask: C_K[9] = `0x000D'0005` (selects 0, 2, 3; gap 5), never select 1; ring 1 log2 13 at `0x7000`; SHELL_CAPS bit 5 with DDRAM2 | both qsfs: `MISTER_OCRAM_FIO_GAP=5`, `_RING=13`, `_UIO`, `_FIO_SELS=13`; `sys/ocram_cfg.vh` (the mask option, default unchanged); `sys_top_de25.sv` `DE25_CAP_CRAM` | `tb/de25/minimig_fio.sh` PASSED at GAP 4-7: userio `0xF0` raises IO_WAIT 1 cycle after the strobe (GAP-3 allowed); every `0x61` sink pulse arrives (IDE, CDDA, Akiko, CDTV); records cut at RUN's fall leave the core sane; planted fault caught. With the option off, FR2 leaves hps_io/ocram_cfg/sys_top_de25 byte-identical under 8 macro sets (ROUTEA-NOTES). |
| 2 | `released` does not wait for DDRAM2 calibration | `MISTER_DE25_DDRAM2_SELF_HOLD` in `Minimig_DE25.qsf` | `tb/de25/minimig_mr3.sh` PASSED (re-run after fit 2's fix): `released` and the link ack do not wait for calibration in the framework RTL. |
| 3 | Link acked during calibration; 68k and Paula held until calibration; the Kickstart upload kept | `Minimig.sv` `cram_hold` (68k), `rtl/minimig.v` (Paula) | `minimig_mr3.sh`: with SELF_HOLD 768 of 768 Kickstart words land in SDRAM, all during calibration, 0 hold violations (also at GAP 7). With the default shell, 0 land. |
| 4 | A2065 off on the DE25; its base one parameter | `rtl/cpu_wrapper.v` (never autoconfigured), `rtl/minimig.v` (held in reset); `MM_DDR_A2065_OFS` in `de25/rtl/minimig_ddr_map.vh` | `ddr_map_check` 0 findings; `minimig_de10_same` (88 checks, the DE10 text unchanged). |

## Fits (revision Minimig_DE25, Quartus Prime Pro 26.3.0 Build 114)

| Fit | Tree state | Result |
|---|---|---|
| 1 | 7633450 | Elaboration error. T06's declarations in `rtl/cpu_wrapper.v` sat inside the `cpu_din_o` assign; the shared `sys/` video files Minimig.sv uses (`video_mixer` and its helpers, `video_freak`, `mt32pi`) were not listed. Fixed in 4dca9dc. `sys/mt32pi.sv` got a `MISTER_DE25` guard for Warning 16754 (its DE10 token stream is unchanged, checked with `iverilog -E`). |
| 2 | 4dca9dc | Periphery placement error: S1's `dq_out` (loaded in states 3 and 5 only) packed into the DQ I/O cells with a clock enable that had no route beside `dq_oe`'s duplicates. Fixed in 628e1c6 (`dq_out` loads every clock; the same words are on the pins whenever `dq_oe` drives them). Re-run after the fix: lockstep bench (PAL, NTSC, P 5000, 8 faults), clock-switch bench, MR3, all PASS. |
| 3 | 628e1c6 | **Compiles, meets timing, passes build.sh.** The reports step first stopped on three new Warnings 16788 in core files: `toccata.sv cap.rd`, `MiSTerFloppyPLL.v leadlag[1]`, `drive_sounds.v ph[1]`. These are constant bits that Quartus 17 also ties to 0, so they were allowed in 58d5b97. `build.sh --from reports` then passed: fwdref, powerup, clock IP, post-fit lint, port-check --post, the HPS IO hash and the manifest. |

Fit 3's image:

- `output_files/Minimig_DE25.core.rbf`, 3,842,048 bytes, sha256
  `82af3b647c7cc8b21c3cb06343a347a67d5d52bbcf03e4ff7bcd06fa2258a45a`;
  sof sha256 `3f11767f2afcff031404beb7d10ea2b39384e05457d1f1e9895381a55d1f1ba4`.
- Copies with the reports are in `/mnt/source/minimig-artefacts/fit3/`.
- HPS IO hash `DF9589F2122209AF6D453BEE8BA0DD18F3192FA556B0B6E245CD3CB1A8FE4B1F` at 0x6A374, generation 1, count 1.
  It is the same as G1's.

### Resources (fit 3)

| ALMs | Registers | Block RAM | RAM blocks | DSP | PLLs | Pins |
|---|---|---|---|---|---|---|
| 40,189 / 46,800 (86 %) | 50,527 | 2,441,972 bits (33 %) | 262 / 358 (73 %) | 57 / 188 | 8 / 11 | 278 / 351 |

### Worst slack per clock (fit 3, all four corners; ns)

| Clock | Setup | Hold | Recovery | Removal |
|---|---|---|---|---|
| PAL `clk_114` (`pll_core` outclk0) | 1.500 | **0.000** | 7.550 | 0.261 |
| PAL `clk_sys` (outclk1) | 1.391 | 0.030 | 13.129 | 0.336 |
| PAL SDRAM clock (outclk2) | 3.734 | 0.100 | | |
| NTSC `clk_114` (`pll_vid` outclk0) | 1.445 | 0.057 | 7.494 | 0.272 |
| NTSC `clk_sys` (outclk1) | 1.388 | **0.000** | 12.811 | 0.336 |
| NTSC SDRAM clock (outclk2) | 3.463 | 0.100 | | |
| `pll_ddr` (DDR, 100 MHz) | 1.328 | **0.000** | 8.058 | 0.202 |
| `pll_pix` outclk0 | 1.009 | 0.081 | 4.619 | 0.330 |
| `hdmi_tx_clk` | 0.160 | 0.542 | | |
| `clk_bf23` | 9.791 | 0.001 | 16.796 | 0.257 |
| `clk_v16` | 19.403 | 0.102 | | |
| `pll_audio` | 23.315 | 0.038 | 39.626 | 0.252 |
| `hps_internal_osc` | 5.531 | 2.090 | | |
| EMIF phy clocks (HPS, LP4B) | | 0.376 | | |

No failing endpoints at any corner. The smallest minimum pulse width slack is 0.220 ns (an HPS EMIF VCO clock).
G1 predicted hold margins of zero between `clk_114` and `clk_sys` at the fast corner, and fit 3 confirms it:
0.000 ns on PAL `clk_114` and NTSC `clk_sys`, met but with no margin. The router fixes hold to the requirement.
The usual margin is a board question: B16's soak and the testers below are where a hold failure would show.

`powerup.txt` lists 4 read-address registers absorbed into RAMs, whose power-up value is "not guaranteed":
`ascal o_v_poly_mem`, `drive_sounds idx`, the TG68K regfile and Paula's floppy command queue. Each is an address
register that is written before it is first used, so none depends on its power-up value.

## Clocks against the DE10 (fit 3's IOPLL settings; SPEC 2.2)

| Clock | DE10 (MHz) | DE25 (MHz) | ppm vs DE10 |
|---|---|---|---|
| PAL `clk_sys` | 28.37515994 | 28.37516404 (BF23 50 x 37 / 127 x 187 / 96) | +0.145 |
| PAL `clk_114` | 113.500640 | 113.500656 (/24) | +0.145 |
| PAL SDRAM clock | 56.750320 (`clk_114`/2, register) | 113.500656 at 6.010 ns (131 VCO steps of 45.9 ps) | +0.145 |
| NTSC `clk_sys` | 28.63635994 | 28.63636364 (BF23 50 x 252 / 5 / 88) | +0.129 |
| NTSC `clk_114` | 114.545440 | 114.545455 (/22) | +0.129 |
| NTSC SDRAM clock | 57.272720 | 114.545455 at 6.001 ns | +0.129 |
| `CLK_AUDIO` (shell) | 24.576 | 24.576271 | +11.0 (I2S rate only, not Paula's pitch) |

The STA's clock table shows the same periods: 8.810, 35.242, 8.730 and 34.920 ns, with phases 6.010 and 6.001 ns.
No core clock is on V16 or `pll_pix`.

## SDRAM testers (TESTER.md)

All tester builds are revision `Minimig_DE25` in a tree from `de25/tester/mktree.sh` (TESTER.md). The fit budget
for this stage was 6 full fits. Fits 1-3 were the core's; fits 4-6 were tester attempts at 6000/6000:

| Fit | Tree | Result |
|---|---|---|
| 4 | 6000/6000 at 60d1fe4+58d5b97 | Fitter Internal Error after register packing: `u2b2_re_network_tracer.cpp` line 196, in `U2B2_HVIO_HVIOWR_CONFIG_CREATOR_MODULE::rpi_map` / `l_rpi_port_map_ddio_signals`. Log `/mnt/source/de25-bench/minimig-sdt-6000-6000-try1.log`. |
| 5 | 6000/6000 at 2e363d6 (BA[1] kept at 0 as in the core, so the I/O packing count is the core's 78) | The same Internal Error. Log `...-try2.log`. The framework's SDRAM probe hit the same error, and the fix is the probe's (TESTER.md). |
| 6 | 6000/6000 at 06ac3cf (no fast output or output-enable register on `SDRAM_DQ`; the core's c1 multicycle into `ram1`) | **Compiles and meets timing.** build.sh's reports step stopped on the tester's own `da[2]` Warning 16788 (DDRAM2 reads step by 8). It was allowed in 596d36c, and `build.sh --from reports` then passed (HPS IO hash, manifest). Logs `minimig-sdt-6000-6000.log` and `-reports.log`. |

**Tester T1: P_PAL 6000 ps, P_NTSC 6000 ps** (the core image's own phases):

- `/mnt/source/minimig-sdt-6000-6000/output_files/Minimig_DE25.core.rbf`, 2,101,248 bytes, sha256
  `ce0c652089d3560ed970fac982c020890ec1c4ea6e20c6340acbe8a2ebac9e5c`.
- HPS IO hash `DF9589F2...4B1F`, the same as the core's.
- 15,973 ALMs (34 %), 22,722 registers, 69 RAM blocks.
- Worst setup per clock: `hdmi_tx_clk` 0.169, `pll_pix` 1.173, NTSC `clk_114` 1.398, `pll_ddr` 1.444, PAL `clk_114`
  1.450, SDRAM clocks 3.343 (NTSC) and 3.438 (PAL), `clk_sys` above 16.
- Worst hold: `pll_ddr` 0.000, `clk_bf23` 0.002, NTSC `clk_114` 0.009, PAL `clk_114` 0.027, `clk_sys` 0.085, the
  rest higher.
- Recovery at least 5.268, removal at least 0.247, minimum pulse width at least 0.220. No failing endpoint.

**Tester T2: P_PAL 7000 / P_NTSC 5000** (PAL {6, 7} ns and NTSC {5, 6} ns with T1): the tree
`/mnt/source/minimig-sdt-7000-5000` is made from 596d36c, with the allow file. It is **not built**, because fits 4
and 5 used its budget. It needs one fit: `run-queue.sh "/mnt/source/minimig-sdt-7000-5000:Minimig_DE25:minimig-sdt-7000-5000"`.

What T1's pin timing differs in, from `report_datasheet` on both databases (all corners; ns from `clk_bf23`). The
reports are in `/mnt/source/minimig-artefacts/`.

| Path | Core (fit 3) PAL / NTSC | Tester T1 PAL / NTSC |
|---|---|---|
| DQ write data, tco max | 10.87-11.02 / 11.53-11.68 | 11.77-11.93 / 12.22-12.38 |
| DQ write data, tco min | 8.94-9.08 / 9.65-9.78 | 9.17-9.31 / 9.68-9.82 |
| DQ output enable, max | 10.03-10.77 / 10.69-11.43 | 11.12-11.84 / 11.57-12.29 |
| DQ capture, setup / hold | -6.87..-6.84, 8.87..8.90 / -7.58..-7.54, 9.54..9.56 | -6.80..-6.76, 8.77..8.79 / -7.31..-7.27, 9.22..9.24 |
| Address tco max | 10.88-11.03 / 11.54-11.69 | 10.78-10.93 / 11.23-11.38 |
| `SDRAM_CLK` rise, max / min | 17.243, 15.287 / 17.706, 15.788 | 17.348, 15.344 / 17.705, 15.755 |

So T1 matches the core's read capture to within 0.1 ns (PAL) and 0.3 ns (NTSC), and its commands and SDRAM_CLK to
within 0.3 ns. Its write data reaches the pins up to 0.9 ns later than the core's. A phase where T1 writes cleanly
therefore has at least that much more write setup margin in the core, and at most about 0.25 ns less write hold
margin.

## Build 3 (one fit, 2026-12-21)

Tree `/mnt/source/minimig-b3`: `git archive` of 77194bd with `de25/baseline` (8d88fc5) copied in; one
`run-queue.sh` fit, log `/mnt/source/de25-bench/minimig-b3.log`. Compiles, meets timing at every corner, and
`build.sh` passes (check..manifest). Contents and benches: BUILD3.md "Build 3 as built".

- `output_files/Minimig_DE25.core.rbf`, 3,887,104 bytes, sha256
  `2cdfdfb6705ab3b2b6b7bcaf201f7606a63a247b636ce50f7ab5ab313956a1fe`; sof sha256
  `df0d0bc7fac02e09249fdede282e0b777e281ca51784ba8b6ade609cedd82554`. Copies in `/mnt/source/minimig-artefacts/b3/`.
- HPS IO hash `DF9589F2...4B1F` at 0x6A374, count 1, as fit 3's.
- 40,791 ALMs (87 %; fit 3 had 40,189), 52,051 registers, 264 RAM blocks, 2,443,988 block RAM bits, 57 DSP.
  The WORDS mirrors stay in registers (`mir` has ramstyle logic; synthesis reports it uninferred).
- Worst setup / hold (ns, all corners): PAL `clk_114` 1.296 / 0.045, PAL `clk_sys` 1.717 / 0.017, PAL SDRAM
  3.537 / 0.113, NTSC `clk_114` 1.242 / 0.000, NTSC `clk_sys` 1.372 / 0.000, NTSC SDRAM 3.165 / 0.115, `pll_ddr`
  1.043 / 0.000, `pll_pix` 1.224 / 0.090, `hdmi_tx_clk` 0.155 / 0.545, `clk_bf23` 9.788 / 0.001, `clk_v16` 19.509 /
  0.108, `pll_audio` 22.170 / 0.032, `hps_internal_osc` 5.532 / 2.090, EMIF phy clocks hold 0.376. No negative slack;
  minimum pulse width at least 0.220.

## Framework update, 2026-12-23 (not built yet)

Every shared file is Template `de25-framework-ddr` 152b982. The core's own files are `de25/files_de25.qip`,
`de25/rtl/pll.sv`, `de25/sdc_disposition` and `de25/tools/fwdref16788.allow`. No qsf macro, clock, pin, site or core RTL
file changes. Since `de25-minimig-20261221`, with this core's macros:

- **One logic change:** 4145d9c in `sys/hps_ocram_master.sv`. While the EVT line is up (an unread record), the poll's
  back-to-back re-reads could hold up a waiting record or C_BIND store; the store now takes its turn.
- The WORDS and code-set text moved behind its macros (131acf3). Same logic here; `sys/` preprocesses to the same
  tokens but for the `LW_WORDS_N` localparam's name.
- `ddr_ll`, `de25_axi_join`, the fast fabric-EMIF clock and the 1333 MHz memory option are present and off. `make-ip.sh`
  gives `ip-deploy` the same arguments for all eight IPs, checked with a recording stand-in for `ip-deploy`.

The capture lane (`MISTER_OCRAM_LANE`, branch `de25-minimig-b4-fit`) is not taken: it has not passed on hardware. That
branch's core files give the same tokens as these under this qsf's macros.

The framework requests below are all in the Template now.

## Low-latency fast RAM, 2026-12-24 (not built, not run on a board)

`Minimig_DE25.qsf` sets `MISTER_DE25_DDRAM2_LL`, `_FAST` and `_AP`, with `de25/ddr_fast_mhz` 266.666667 and
`de25/emif_b_mhz` 1333.333, as the N64 port does; the core's RTL does not change for it. `Minimig_DE25_ab.qsf` has no `DDRAM2`; `de25/probe/mktree.sh
ab` removes the two files, which `make-ip.sh` refuses without the memory. A new SDRAM tester tree inherits the options.

**Who uses `DDRAM2`.** Only `rtl/ddram_ctrl.v`'s m0, through `de25_ddram_split`: the CPU's caches, stream buffers and
write queue, and chip DMA (Akiko, CDTV). RTG, its blitter, the A2065, drive sounds and the share page are on `DDRAM`.

| Point | What the core does | With `ddr_ll` |
|---|---|---|
| Longest read | 2 words (a cache miss); 1 for streams and chip DMA | one AXI beat, two at a line's edge |
| 4 KiB page | a miss may cross one | two ARs; BUSY is high while the first word arrives |
| BUSY while collecting | not read: the core and the split count `DOUT_READY` alone | audit item C13 cannot lose a word here |
| Writes | single words with byte enables, 16 or 32 bits | merged by byte strobe; posted, as before |
| Order | a read after a write must see it; words in order | held (the hazard table) |
| Region switch | `clk_114` stops after `ddr_idle` | an open line waits in registers and leaves after the restart |

So this core does not need the C13 fix first. C13's proposed fix is safe too: `RD` and `WE` are registers, and the split
does not make them from BUSY. The SDRAM tester reads one word at a time and waits on `DOUT_READY` alone.

**A reset in the middle of a transfer.** Only `reset_d` (the shell's `RESET`, the reset button, a PAL/NTSC switch) resets
`ddram_ctrl` and the arbiters. The menu's reset and a Kickstart load go through `usrrst`/`cpurst` to `cpu_rst`, as the
keyboard reset does: the CPU caches only, for some frames. The CPU's `RESET` instruction does not reach the port.

- **No write burst can be cut.** Every write in the core is one word: the CPU's queue, chip DMA, the A2065, the RTG
  blitter. So `ddr_ll` is never left waiting for beats.
- A command waiting at `DDRAM2` survives the reset (`ram_rd`, `ram_we` clear only when BUSY is low). Words that come
  late are counted by the split and ignored; the 68k starts frames later.
- **One fault, in the released core too, fixed.** A CPU read of the window (RTG memory, the share page) that waited for the
  scaler's turn on `DDRAM` was dropped by the reset (`ddram_hold`), but the split went on waiting for its word. Every
  later fast-RAM read then hung until the core was loaded again. On the DE25 the held command now runs to its end.

**Benches.** `minimig_split.sh` now also has chip DMA, 32-bit writes, sequential runs, a miss across a page and the
clock stopped at each switch, resets at any moment, and runs again with the real `ddr_ll` and a memory that takes AXI's worst legal order.
Two seeds and the moved map with `ddr_ll`, 20,000 CPU accesses each, some 230 or more reads across a page a run. Nine
planted faults are caught: six in `ddram_ctrl.v`, three in `ddr_ll.sv`. A fourth `ddr_ll` fault (a write that passes an
older read) does not show in this core's traffic; the framework's `ddr_ll.sh F` catches it.
`minimig_mr3.sh` and `minimig_clksw.sh quick` pass; neither contains `ddr_ll`.

**What the CPU waits** (`minimig_lat.sh`, simulated ns from request to `ram_ready`, NTSC). The `de10` row is a fixed delay
fitted to ddrlat's 172 ns; the memory model is an estimate until ddrlat runs on a board with these options.

| | random miss | longest | read after a write to its line | code | in sequence |
|---|---|---|---|---|---|
| DE10 (fitted) | 201 | 201 | 218 | 46.5 | 26 |
| build 3 | 444 | 506 | 534 | 88.0 | 26 |
| `_LL` | 396 | 480 | 566 | 76.0 | 26 |
| `_LL` + `_FAST`, 1333 MHz | 280 | 358 | 394 | 55.2 | 26 |
| the same + `_AP` (the qsf) | 274 | 358 | 394 | 55.8 | 26 |

- `_AP` is worth 6 ns on random misses and costs 8 ns on misses within one 4 KiB row (267 against 259): near neutral here.
- **What the Amiga can notice.** The CPU's fast-RAM misses are shorter than in build 3 but still about 75 ns longer than
  the DE10's (175 ns after a write to the same line). In 68000 mode `DTACK` follows `ram_ready`, so a late miss costs whole
  7 MHz clocks; how often is gate 4.5 of SPEC.md, not measured. Nothing gets faster than the DE10.
- **What cannot notice.** Chip RAM, slow RAM, Kickstart, the chipset and its DMA slots are on SDRAM and `clk_sys`, untouched.
  RTG's own memory is on `DDRAM`, untouched; only the CPU's side of an RTG copy from fast RAM gains. Akiko and CDTV DMA
  wait for an acknowledge and only finish sooner.

**Fit and timing risk.**
- Size: `ddr_ll` took 1,393 ALMs and 8 M20K in N64's fit; build 3's `ddr_axi4` in the same place took 1,291 and 16. Expect
  about 40,900 ALMs (87 %) and 8 fewer M20K.
- Setup: N64 closed the same clock at 266.67 MHz with 0.461 ns, and its 125 MHz client side with 1.188 ns, at 95 % full.
  `clk_114` has 8.73 ns, but its address goes through the split's compare first. Build 3 had 1.242 ns there.
- Hold: 0.000 ns on `clk_114` and `clk_sys` (NTSC) and `pll_ddr` in build 3 is what the router repairs to, and N64's fits
  show it too. This change adds a clock domain and removes no margin, but it does not improve hold either.
- Clocks: one more output of `pll_ddr`, at the site N64 uses. This core's three region selectors already made clock
  placement hard (ROUTEA-NOTES.md, G1), so this is the first thing to read in the fit.
- 1333 MHz is the device's maximum for LPDDR4, with no margin above it (docs/DE25-DDR-LATENCY.md).

**Checks passed:** `port-check --pre`, `lint-a5 --strict`, `static.sh`, `ddr_map_check`, `minimig_de10_same` (95 checks), and
a Verilator elaboration of `de25_top` with the qsf's macros (no error, no implicit net; the CPU's VHDL, `ascal`, the PLLs and
`audio_out` as stand-ins). `MISTER_LW_EVT` is not set in this core.

**Board test:** ddrlat's figures with these options; SysInfo and a memory benchmark in 68000 and 68020 modes against the
DE10; a CD32 title that loads to fast RAM; an RTG copy from fast RAM; twenty PAL/NTSC switches with fast RAM in use.

## Framework 206dc07, 2026-12-24 (not built, not run on a board)

- Same function on the merged framework: no new lane is on, the disks keep this core's own write lane, and the SDRAM
  capture settings are as they were.
- **A warm reboot inside a DDRAM read no longer blocks the ports.** The ports lose the words they owe then. `ddram_ctrl` has
  a new input, `port_rst`: emu's `RESET`, not the core's reset, because only `RESET` reaches the ports as well. The splitter
  and the `ddr_idle` counters clear on it after 4096 clocks with nothing moving. The counters are this core's own: with
  only the splitter's reset connected, the next region switch waited for ever.
- A reset of the core alone (`reset_d`) inside a read was fixed in 59a0946; the words still come, so it clears nothing here.
- `tb/de25/minimig_split.sh` has the warm reboots, and a planted fault for each half.

## HDMI_TX_CLK's clock wire (trial, not built)

- With the framework of 811fc6e the HDMI data miss setup by 0.007 ns, the same with two seeds. Released build: +0.169.
- Same PLL site, clock regions, pad registers and set of clocks. The fitter took other wires for two clocks: `outclk1` reaches
  the HDMI_TX_CLK pad 0.14 ns earlier (1.799 ns, 1.94 ns before), `outclk0` the pad registers 0.03 ns later (2.338, 2.312).
- `outclk1` feeds one pad and gets a region of one sector, `outclk0` one of two. The qsf gives `outclk1` the same two sectors.
  Phase and output delays are unchanged.
- To check in the fit: the report's clock region of `outclk1` reads (0, 0) to (1, 0), the assignment is not in "Ignored
  Assignments", hdmi_tx_clk meets setup and hold (hold was +0.654, the longer wire takes from it).

## DE10 (Quartus 17.0.2 Lite)

The branch at 596d36c was compiled with `quartus_sh --flow compile Minimig` in `theypsilon/quartus-lite-c5:17.0.2`,
from a `git archive` copy (`/mnt/source/minimig-de10-q17`). Log: `/mnt/source/de25-bench/minimig-de10-q17.log`.

- Full Compilation succeeded with 0 errors in 17:55. 32,859 ALMs (78 %), 40,942 registers, 2,426,415 block memory bits.
- **`output_files/Minimig.rbf` is byte-identical to the upstream base's.** Both are 4,055,328 bytes with sha256
  `ade98edbbcd3891322a53fb455311b0518d312ed19d06d6844540e13fd592300`. The base is 375e344, compiled the same way in
  `/mnt/source/minimig-de10-up` (its 250 rtl/sys/project files equal 375e344, apart from the qsf's
  `LAST_QUARTUS_VERSION` that Quartus rewrites). Both builds have the same `BUILD_DATE` (261221). So the DE10
  bitstream is unchanged, not just equivalent.
- The timing is the base's: worst setup -0.128 ns (TNS -0.264) on `emu|pll` counter 0 and worst hold 0.210, the same
  numbers as the base compile. That is the upstream state; no seed was tried.
- Before that, `tb/de25/minimig_de10_same.sh` (with `build_id.v` at `000000`) PASSED: 88 checks, 0 allowlisted deltas.
  Its 8 failures in the first run were only the generated `build_id.v` date. `sys/mt32pi.sv` (not in that check)
  gives the same token stream under no macros and under `MISTER_LW` (`iverilog -E`).

## Framework suites with the sys/ changes (Template clone /mnt/source/minimig-fwtest)

Run in `/mnt/source/minimig-fwtest`, a Template clone carrying FR2 and SELF_HOLD (`sys/ocram_cfg.vh`, `sys/hps_io.sv`,
`sys/de25/sys_top_de25.sv`):

- `tb/run.sh` with `LW_TB_ARMS="S O D J X U Q"`: arms S, O and D PASSED (49 and 51 checks each, 0 failures). Arm J
  (the gold-twin `ocram_tb` on every edge) has been running since 2026-12-20 and had not finished when this was
  written. X, U and Q have not started yet. Log `run_arms.log`.
- `tb/de25/all.sh quick`: `top` PASSED. `run` was still running when this was written, and the remaining parts after it
  have not run. Log `all_quick.log`. It needs an image with GNU find (`de25-tb-iv:findutils`). With the plain
  `de25-tb-iv:local` image, `top.sh` fails on the bench's own `ddr_svc` copy check, a tool difference and not a
  finding.

## Framework requests (to go upstream into Template)

- FR2: `MISTER_OCRAM_FIO_SELS` in `sys/ocram_cfg.vh`, the FIO select mask (ROUTEA-NOTES).
- `MISTER_DE25_DDRAM2_SELF_HOLD` in `sys/de25/sys_top_de25.sv`: RESET without waiting for calibration.
- `sys/mt32pi.sv`: block-local initial values moved to module scope under `MISTER_DE25` (Warning 16754, lint rule 1).
  Any DE25 core that lists mt32pi needs it. The DE25 has no user port (`USER_IN` is tied off), so on the DE25
  MT32-pi is inert in any case.
- Build 3's WORDS fence: `sys/lw_words.sv` (`tick`), `sys/lw_sys_window.sv` (`words_tick`), `sys/hps_ocram_rx.sv`
  (`WORDS_N`, `w_tick`, the player's fence), and their wiring in `sys/sys_top.v` and `sys/de25/sys_top_de25.sv`.
  The Template's `tb/static.sh`, run with this tree's `sys/`, gives the same two failures as build 2's `sys/` (its
  rule that every listed kind has a LINE does not know WORDS) and nothing new; arm D of `tb/run.sh` passes.

## Main requirements (unchanged; ROUTEA-NOTES)

- C_K[9] = `0x000D0005`: never send select-1 frames. Select 3 has no decoder on the DE25.
- Keep RUN up until the last word's GAP cycles have passed.
- Ring 1 is log2 13 at `0x7000`.
- The Amiga reboots after every region switch, as on the DE10.
