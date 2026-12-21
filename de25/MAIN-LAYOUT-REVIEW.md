# Main's review of the DE25 layout (spec 94cdf3e), 2026-12-20

Checked by Main's maintainer, read-only, against Main's next release (v0.8.0). Main's file:line cites stay with them.

## Verdict

The memory layout is ACCEPTED. Build 1 must do these four things before the first full fit:

1. **No select 1 in OCRAM (MR12 is a live hazard).** If the core advertises select 1 in C_K[9] (`MISTER_OCRAM_FIO` with
   UIO), Main grants its ring-1 download lane to any core, and sends every non-empty ladder payload off-link as FIO
   bracket frames on select 1. On Minimig that means the Kickstart, config and reset frames go into `paula_floppy`.
   This applies to v0.7.8 and v0.8.0. Fix: use the FR2 mask (C_K[9] without select 1), or leave FIO's lane kind out
   of C_CAPS. Main then refuses the OCRAM lanes cleanly and runs everything over SPI. A per-core gate in Main comes
   later, not in v0.8.0.
2. **`released` independent of DDRAM2 calibration (MR3a).** Main reads only SHELL_STAT bit 1 (ddr_idle) and bit 2
   (released), with a 100 ms bound on released, then raises RUN. Bits 3 and 4 are never read (deferred past v0.8.0).
   If `released` waits for calibration, Main refuses the entry and the core stays dark.
3. **The link keeps acking during calibration (MR3b).** `hps_io` must ack link words during the ~1.2 s calibration.
   Hold the 68k and Paula in reset inside the core until bit 3 rises, and buffer or delay their use of the uploaded
   data. Main's 10 ms ack timeout applies to every word.
4. **A2065 card off.**

## Per item

| Item | Verdict | Note |
|---|---|---|
| Layout | OK | Main maps only video-fb (phys 0xA000_0000 +32 MiB), scaler-out (0x9E00_0000 +24 MiB), OCRAM 0..0xF000, the LW bridge, and the share page at aperture offset 0x07FF_4000 (8 KiB). Mapping is per region. Moving the window base moves that one row. |
| MR2e (A/B fast RAM in HPS DDR 0x2800_0000-0x3FFF_FFFF) | OK | Main maps nothing there for Minimig. Another core's CD buffer uses core 0x3100_0000; it matters only if both are live. |
| MR12 | HAZARD | see verdict item 1 |
| MR3 | deferred | see items 2 and 3; needs a capability bit and a Main-polled sub-state later |
| MR10 | OK | the 10 ms bound arms after 4096 GPI reads; a microsecond clk_sys stop is far below it; a guarded word posts on timeout |
| MR11 | reachable, untested | the integer PLL planner finds the exact clock with vsync_adjust; with scanrate lock the DE25 answers the table clock plus the Si5332 trim (±2000 ppm, unmeasured): 59.83 Hz against a 60 Hz table is -2833 ppm, outside the trim; against 59.94 it is -1835 ppm. Test rows for 49.92/59.83, interlace and RTG come after v0.8.0. |
| MR7 | OK | keyboard and mouse go to the link; LW keys only apply when the core's PAD entry lists key opcodes |
| MR8 | OK in steady state | CTRL bit 0 is set only while the user has the HD OSD open over a core; a first boot straight into Minimig may show the bootstrap picture until the UI asks |
| MR2c (A2065 at core 0x27F0_0000) | deferred past v0.8.0, needs an owner ruling | keep the 0x27F0_0000 slot reserved; card off until a DE25 rig run |
| MR2d (drive sounds) | deferred | no loader in Main; ship "No file" |
| MR5/MR6 (OCRAM UIO for Kickstart/config and IDE/CD) | design needed | Main's frame lane has a 64-word stage; MR5 needs chunked routing and lanes without select 1; MR6 is larger. Specified in phase 2. |
| MR9 | no DE25 recipe yet | first figure: timestamped strace plus a stopwatch on the Kickstart screen |
