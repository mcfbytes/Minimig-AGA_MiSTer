# The S1 SDRAM controller (`de25/rtl/sdram_ctrl_a5.v`)

The DE25 form of `rtl/sdram_ctrl.v` chosen in de25/SPEC.md 3.2 (decision D1). This note records how it is built, the
timing it gives, and what its bench (`tb/de25/minimig_sdram.sh`) shows. Every figure here is COMPUTED or SIMULATED.
None has been measured on a board. The SDRAM phase is a board measurement (SPEC 3.3).

## What is the DE10's and what is new

These parts are copied verbatim from `rtl/sdram_ctrl.v` (375e344): the 16-state slot reset on the `c_7m` edge, the
arbitration at state 0 (chipset first, then the write buffer, then the read cache, then refresh after 15 idle slots),
the `cpu_cache_new` instance, the write buffer, forwarding, the `chipWE`/`chipWE2`/`snoop2` windows, `write_ack`, and
the chip line read (`chipRD` at 9, `chip48_*` at 11/13/15, `chipRD2` at 11). The changes are:

- **Pins.** One command per `clk_114` cycle, registered so it is on the pins during the state it is named for:
  ACTIVE or REFRESH in state 1, READ/WRITE with auto precharge in state 4 (tRCD 3 clocks = 26.4 ns), the second
  beat of a 32-bit chip write in state 6 (with auto precharge; the first beat has none, as on the DE10). The mode
  register is CL3, BL4, single-location writes (`13'b0001000110010`). `SDRAM_CLK` is the PLL's third output at
  phase P, forwarded by `de25_sdram_clk` in `Minimig.sv`; the controller's `sd_clk` port is tied low.
- **DQ.** `sd_data` is driven by `assign` from an output register and an output-enable register, so it is not an
  `inout reg` (Pro refuses that). Read words go through a pad input register (`dq_q`, `useioff`).
- **Read words at the DE10's states.** Word k is live in `dq_q` in state `CAP+1+k` and held in `wk` after that. The
  mux `sdata_w` gives each consumer the word the DE10 gave it at the same state. `cache_fill` pulses at `CAP`, 9, 11, 13.
- **Quiesce.** `quiesce` (two flops) stops new slots. The next idle slot issues PRECHARGE ALL in state 1, and
  `parked` rises at the end of its state 15. While parked, no command is issued. On release, `parked` drops at the
  next state 0 and that slot stays idle (a refresh, if one is due, is allowed in it).

## The capture state, and why there is no first-fill shift

Take CL = n. A READ latched at SDRAM edge m puts word 0 on DQ from tAC after edge m+n-1 until tOH after edge m+n.
With the READ on the pins in state 4, it is latched at 4T+P (T = 8.81 ns PAL, 8.73 ns NTSC). Word 0 reaches the pad
input register over [6T+P+tAC+t_in, 7T+P+tOH+t_in]. The `clk_114` edge at the end of state 7 (8T) falls inside that
interval for P from about 4.8 ns to about 9 ns (tAC 5.5, tOH 2.5, t_in about 2, register setup and hold about 0.5).
That is the interval SPEC 3.3 gives (4.3 to 8.8 ns). With `CAP = 7`, the first word is therefore available at the
DE10's state, and the cache's first fill stays at state 7: **no consumer moves**. SPEC 3.2 put the capture at the
end of state 8 because it counted tAC from edge m+n, which is one edge late. The parameter stays, so if the board
window comes out late, `CAP = 8` is a one-line rebuild. The fault `cap8` in the bench shows that with P = 6 ns
`CAP = 8` reads the wrong word, so the parameter has to follow the board sweep.

If `CAP = 8` is ever chosen, the CPU sees `cpu_ack` one `clk_114` later (start of state 10 instead of 9). `c_7m` is
`c1`, a `clk_sys` register, so `sdram_state` 0 starts one `clk_114` after a `clk_sys` edge. The `clk_sys` edges
therefore fall at the starts of states 3, 7, 11 and 15. The `clk_sys` domain samples `ramready` at the start of
state 11 in both cases, so the shift would not cross a `clk_sys` edge. That holds as long as `clk_sys` and `clk_114`
come from one PLL, phase-aligned, as on the DE10.

## Datasheet timing (IS42VM16320G, -6 figures recorded by SNES)

| Parameter | Sheet | S1 (PAL / NTSC) | DE10 controller on this chip |
|---|---|---|---|
| tRCD | 18 ns | 3T = 26.4 / 26.2 ns | 17.6 / 17.5 ns (one SDRAM clock) |
| tRAS (single write, auto precharge after tWR in whole clocks) | 42 ns | 5T = 44.1 / 43.7 ns | 35.2 / 34.9 ns |
| tRC | 60 ns | 16T = 141 ns | 141 ns |
| tRFC | 80 ns | 16T | 16T |
| tWR / tDAL | 15 / 30 ns | 2T after the last beat; next ACTIVE 11 clocks later | as the DE10 |
| refresh | 8192 / 64 ms | the DE10's policy (one per 15 idle slots) | same |

The bench's model flags tRCD, tRP, tRAS, tRC, tRRD, tRFC, tMRD, a READ/WRITE to a closed or precharging bank, ACTIVE
to an open bank, REFRESH with a bank open, a WRITE during a read burst, and command setup/hold at the SDRAM pins
(S1 only). The DE10 side of the lockstep runs against the same model with tRCD 17 ns and tRAS 34 ns, which are its
known figures above.

## Bench result (`tb/de25/minimig_sdram.sh`)

Both controllers get the same chipset traffic: one request per 7 MHz cycle (16- and 32-bit reads with `chip48`,
16-bit writes with byte masks, 32-bit `a_wr2` writes). They also get the same CPU traffic (instruction and data
reads through the cache, posted writes, all in the chipset's address window, so forwarding and snooping happen).
Every `clk_sys` edge compares `chipRD`, `chipRD2`, `chip48`, `ramready` and the CPU's read data. A region-switch
quiesce runs every 20,000 slots, and the chipset keeps requesting while parked.

Result (2026-12-20): PASS. PAL, NTSC and PAL at P = 5000 ps each ran 320,000 slots: 136,744 chip reads,
82,153 chip writes and 112,450 CPU operations, giving 1,272,097 compares, all equal, with no SDRAM timing error.
Refresh came to about 11,400 per 64 ms, with 15 parks and no command while parked. The planted faults
(`tb/de25/minimig_sdram_faults.txt`) must each fail:

- tRCD 2;
- auto precharge on the first beat of a 32-bit write (the N64 bug);
- no auto precharge;
- CL2 in the mode register;
- `CAP = 8` at P = 6 ns;
- a chip request accepted while parked;
- PRECHARGE issued while parked;
- REFRESH while quiesced.

## Open

- The phase P (`P_PAL`, `P_NTSC`) and `CAP` come from the board sweep (SPEC 3.3), through the MemTest tester
  (`de25-memtest-mmctl`).
- Chip requests that arrive while the controller is quiesced are not served: no DMA slot is skipped, but the
  chipset reads stale data for the microseconds of a switch. The DE10's retune instead loses lock (SPEC 2.4).
  SPEC 2.3 accepts this. B6 on the board checks it.
- Refresh under a CPU loop that fills every slot: the DE10's policy, measure only (D2).
