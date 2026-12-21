# The SDRAM phase tester (SPEC 3.3, 3.4; task T13)

The SDRAM clock phase of each region (`P_PAL`, `P_NTSC`) is a board measurement. This tester finds it. It is the
core's own clock and memory path with the Amiga taken out, so a clean run means the core image's SDRAM path holds
at that phase. It replaces the MemTest-branch plan (`de25-memtest-mmctl`, never built): a MemTest tree has an older
framework and no copy of `de25/rtl/pll.sv`'s region switch, so it could not test the path the core really uses.

## What it is

A scratch tree made by `de25/tester/mktree.sh DEST P_PAL P_NTSC`: HEAD's files with `de25/tester/files_de25.qip` in
place of the core's file list, and the two phases written into `de25/core_up` and `de25/vid_mhz`. The revision is
`Minimig_DE25`, so the qsf, the macros, the PLL sites, the DDRAM2 EMIF and `Minimig_DE25.sdc` are the core image's.
`emu` is `de25/tester/mm_sdt.sv`:

- `de25/rtl/pll.sv` unchanged: both PLLs, the three selectors, the region FSM with quiesce, park and the core reset.
- `de25/rtl/sdram_ctrl_a5.v` unchanged (`ram1`), with Minimig.sv's `reset_d` and `amiga_clk`'s `c1` as its 7 MHz.
  `SDRAM_CLK` comes from the third selector through `de25_sdram_clk`, as in the core.
- The DDRAM2 EMIF in use: one read at a time on `clk_114` after calibration, none while quiesced. A read that gets no
  reply within about 9 ms raises a flag. Each switch stops `DDRAM2_CLK` for a few microseconds, so this is the
  board check for risk B6 (ROUTEA-NOTES).
- `mm_sdt_core` (the engine) drives `ram1` slot by slot on `clk_114`, as the chipset and CPU do.

The pin registers differ from the core's in one way. The DQ input registers and the address, command and DQM output
registers are packed into the I/O cells, as in the core. The DQ output and output-enable registers are not:
`mktree.sh` drops `FAST_OUTPUT_REGISTER` and `FAST_OUTPUT_ENABLE_REGISTER` on `SDRAM_DQ` from the tree's
`de25_pins.tcl`. With them, Quartus 26.3 stopped twice in the Fitter with an Internal Error (`u2b2_re_network_tracer.cpp`
line 196, in the HVIO wrapper's DDIO port mapping, after register packing), even though the controller synthesised to
the same registers as in the core. This is the same Internal Error the framework's SDRAM probe hit, and the same
workaround. So the tester measures the core's read capture and command timing, but it launches write data from fabric
registers. Write data therefore reaches the chip later than in the core: the tester has less write setup margin and
more write hold margin. The tester's STA DQ paths are in de25/NOTES.md. The SDC has the core's c1 multicycle into
`ram1` (`mm_sdt.sdc`).

## The test

The engine covers the 16 MB the core addresses, banks 0 and 1. The core's synthesis makes `SDRAM_BA[1]` a constant
0, and the tester keeps it 0 too, so the pins and their I/O registers are the core's. (A first tester fit that also
drove BA[1] hit a Quartus internal error in the HVIO output mapping.) The 16 MB is split into 256 windows of 32K
words (64 KiB). The bank bit and five row bits come from the low word-index bits, so each window spans both banks.
The engine works in pairs of windows, a chipset window and a CPU window in the other half of memory, and repeats
these steps per window:

1. **Clear**: the CPU cache is reset.
2. **Fill**: 32-bit writes (`a_wr2`, two beats) over both windows, three slots in four, so refresh still gets
   idle slots.
3. **Mix**: 65,536 slots. A chipset request goes in 11 of every 16 slots:
   - 16-bit and 32-bit reads (`chipRD`, `chip48`, `chipRD2`) from any word, so bursts wrap;
   - byte-masked 16-bit writes, with the masked byte carrying wrong data;
   - 32-bit writes.

   Meanwhile the CPU makes instruction reads, data reads and byte-masked writes through `cpu_cache_new` in its own
   window. It makes one access at a time, held until `ramready`, then waits 8-71 clocks.
4. **Drain**: the CPU finishes its last access and the write buffer empties.
5. **Switch**, if the region controller asked for one: the region controller runs the switch through `pll.sv` (quiesce,
   park, select, core reset, controller re-init). The engine waits out `ram1`'s init.
6. **Verify**: 4-word reads over both windows. A verify after a switch checks that data written in one region
   reads back in the other.

Each word's expected value is a hash of its address and the pass seed, with each byte inverted while that byte's
generation bit is set. Every write flips the generation bits of the bytes it writes. The bits are kept in two M20K
maps, one entry per 4-word group. A read is checked against the map at the controller's own consumer states:
`chipRD` from state 9, `chip48` from states 11 to 15, `chipRD2` from 11, and the CPU's word at `ramready`. A pass
covers all 256 windows (about 5 s). The seed changes every pass.

## The region

The OSD option *Region* picks one of three modes:

- *Switch every 4s* (the default) alternates PAL and NTSC.
- *PAL only* and *NTSC only* hold one region.

Each switch first waits for the engine to drain, then for `pll.sv` to return to its idle state with the new select
and `locked`. A drain or switch that takes more than 2 s counts as a hang. *Restart test* clears everything.

## The screen (MemTest's layout)

| Field | Meaning |
|---|---|
| frequency | `clk_114` measured: 113 in PAL, 114 in NTSC (shows which region is running) |
| first digit of the top counter | sticky error kinds: 1 `chipRD`, 2 `chip48`/`chipRD2` (burst words 2-4), 4 a CPU read, 8 an error in the first verify after a switch |
| second digit | 1 an error while in PAL, 2 while in NTSC, 4 a hang (CPU access or region switch), 8 a lost DDRAM2 reply |
| next two digits | switches done (mod 256): must keep climbing in *Switch* mode |
| last four digits | passes |
| bottom counter | wrong words (a 4-word read counts each bad word) |
| the digit after "8" | 8 PAL, 9 NTSC; +2 while a switch is being made |
| elapsed | minutes |

The test passes when both flag digits stay at 0 while the pass counter climbs. Error digit 1 or 2 alone means data
capture: read words are wrong but writes landed. Digit 8 with nothing else, or flag 1 or 2 without the other region's,
places the fault in one region. LED_USER lights on any flag.

## Builds and the phase plan

There is one build per phase pair. The sweep is SPEC 3.3's: 4000, 5000, 5500, 6000, 6500, 7000, 7500 and 8000 ps,
3 minutes per point in *Switch* mode, then 20 minutes at each chosen point with the region held. Because the two
regions have separate phases, each build measures one point of each. Builds made: de25/NOTES.md, "SDRAM testers".
G1's pin delays give the two families different clock-to-pin times, NTSC about 0.6-0.8 ns later at the slow corner
(ROUTEA-NOTES), so the two windows are expected to differ by about that much.

## Bench

`tb/de25/minimig_sdt.sh` runs the engine and region controller on the clock models (`minimig_clk_models.sv`),
`pll.sv`, the S1 controller and the SDRAM model:

- runs in *Switch* mode, *PAL only* and *NTSC only*, and at phases 5000 and 7500;
- in each run, at least three windows, more than 500 chipset and 100 CPU reads checked, the switches made, no SDRAM
  timing error, and no command while parked;
- 7 planted faults (write data, second beat, a missing second beat, DQM, cache fill data, burst word 3, and the
  engine ignoring its generation map), each caught by the engine's own counters.

The SDRAM model has no data-valid window, so a phase outside the window shows up only as the model's setup
errors, not as data errors. A wrong phase on the board shows as data errors.
