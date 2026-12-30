<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Owed: the disk lane (`MISTER_OCRAM_DISK`)

What it is: [docs/DE25-DISK.md](../../docs/DE25-DISK.md).

The bench `tb/de25/disk.sh` passes in all 14 arms and each of the 26 planted faults turns its arm red (2026-12-29, Icarus 12). `top.sh`'s
run `d50` passes, and the shell's lint has no error with or without the link's block commands.
Two cores were built with Quartus with and without the lane (docs/DE25-DISK.md, "Cost"). **No board run has been made, and no released
Main serves the lane.**

`disk.sh run` takes 25 to 40 minutes of one CPU and `disk.sh F` 15 to 25: name arms or faults to split them over machines.

The bench gives `hps_io`'s `b_wr` its power-up 0: upstream's text has no initial value there, so a simulator starts it at X
(152b982 does the same; an FPGA does not). With one slot it adds a spare, undriven array element, since Icarus 12 refuses an array
port of one element.

## 1. The shell

Merged on 2026-12-24: `sys_top_de25`, `hps_ocram_master`, `ocram_cfg.vh` and the numbers in `docs/OCRAM_MAILBOX.md` (H_SECTOR and
C_BIND bit 3, C_CAPS bit 13, ring kind 7, records `0x12` to `0x14`, `0x2B`, `0x2C`). `top.sh`'s run `d50` passes the mailbox's session
with the lane built and no disk.

## 2. Runs owed, in this order

1. `tb/static.sh` needs a configuration with this macro (its check of the lwx names and of the addresses).
2. A Quartus build of a core whose `.sdc` names `hps_io|` registers (Jaguar or CoCo3): the same collections, none empty, in both builds.
   `de25_lw.sdc` finds the crossing cells by name patterns that these cells follow; check in the report that no crossing path is untimed or missed.
3. The board, before Main's code is written:

| | measure | what it decides |
|---|---|---|
| M1 | one fabric read and one store of the on-chip RAM | above 500 ns a read, it sets the pace, not the gap |
| M2 | a CPU copy of 16 KB to and from it | above 1 ms, the gain on short transfers shrinks |
| M3 | one acknowledged link word | below 0.6 us, only cores with a deadline need the lane |
| M4 | the longest gap between two passes of Main's loop, menu open and closed | Main may need a thread |

4. PET2001 as the pilot, with Main's side for the common service. C16 or VIC20 only after Main's GCR handler is ported; there also a write
   of 8,192 bytes and a G64 track of odd length. Then: kill Main in a read and in a write, change images during a transfer, leave a drive empty,
   change the core's clock (PAL and NTSC), a cold start.

What the bench does not cover: downloads and the OSD at the same time as a disk transfer, `clk_sys` changing its rate in a
transfer, a real core's buffer, the EVT ring full from other sources, and the 64-clock settle time (no fault is planted there).

## 3. Risks

- Rule 3 for Main (answer every DREQ) is new. A handler that forgets it stops all of the core's drives until the session ends.
- `hps_io.sv` is a shared file. Its block signals now go through the macro `LW_SD`, so an upstream change to those lines needs a merge by hand.
- No record was found of the mailbox's rings carrying traffic on this board. That comes before this lane.
