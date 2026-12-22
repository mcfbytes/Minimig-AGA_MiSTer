<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Minimig on the DE10-Nano with the LW bridge and OCRAM (Minimig_LWO)

`Minimig_LWO.qpf` / `Minimig_LWO.qsf` is a second DE10-Nano revision of this core. It carries the same transit as the
DE25 builds 1-3 (de25/MAIN-OCRAM-CONTRACT.md, de25/BUILD2.md, de25/BUILD3.md): the LW bridge with its PAD block, the
Amiga key and mouse stores and the WORDS block, and the OCRAM mailbox with the OSD, EVT, download (FIO) and UIO tiers
and the FR2 select mask; on WORDS, the STAGE copier and the floppy and IDE roles; on ring 1, the floppy's track
opcode. The stock revision, `Minimig.qpf` / `Minimig.qsf`, is unchanged and still builds the upstream bitstream byte
for byte. Nothing here has run on a board.

## What differs from the stock revision

- **The qsf.** `Minimig_LWO.qsf` is `Minimig.qsf` plus thirteen macros and one file list: `MISTER_LW`,
  `MISTER_LW_PAD`, `MISTER_LW_WORDS=8`, `MISTER_LW_KBM`, `MISTER_LW_KBM_CODES=1`, `MISTER_OCRAM`, `MISTER_OCRAM_OSD`,
  `MISTER_OCRAM_EVT`, `MISTER_OCRAM_FIO`, `MISTER_OCRAM_FIO_GAP=5`, `MISTER_OCRAM_FIO_RING=13`, `MISTER_OCRAM_UIO`
  and `MISTER_OCRAM_FIO_SELS=13`, and `de10/files_lwo.qip`. These are the DE25 qsf's transit lines; the DE25-only
  ones (`MISTER_DE25*`, the DDRAM2 self-hold) do not apply: the DE10 has no shell, no SHELL_CAPS/STAT and no DDRAM2.
- **de10/files_lwo.qip** adds the builds 2 and 3 modules, which are board-neutral and stay in `de25/rtl/`
  (`minimig_stage.sv`, `minimig_lw_kbm.sv`, `minimig_uio_feed.sv`, `minimig_fdd_trk.sv`), and
  `de10/rtl/minimig_ddr_map.vh`, the STAGE extent.
- **The core's RTL.** The builds 2 and 3 arms of `hps_ext.v`, `rtl/minimig.v`, `rtl/paula.v` and `rtl/paula_floppy.v`
  sit under `MISTER_LW` (every DE25 qsf sets it, so the DE25 streams are unchanged): the KBM events into hps_ext,
  `{DiskRequest, Ide}`'s mirror and the 0x64 tag's sink gate, the copier's userio feed, the floppy's role mirrors,
  its DiskStanding store and its track opcode. Without `MISTER_LW` each file is upstream's text.
- **Minimig.sv.** `` `elsif MISTER_LW `` arms after the `MISTER_DE25` ones: CONF_STR field 1 starts with the LW window
  token, `hps_io` takes the 384-bit `HPS_BUS`, the LW wires, the minimig instance's feed and floppy ports, and the
  roles block (the STAGE copier, `stg_arb`, the eight roles, the KBM adapter). The DE25 arms and the stock arms are
  untouched. The Z3 fast RAM stays on the DE10's DDRAM (f2sdram), as upstream has it.

## STAGE on the DE10

The extent is core `0x27C0_0000`, 3 MiB (to `0x27EF_FFFF`), the DE25's, so the two boards read the same StageBase and
StageSize. It is PROVISIONAL: `de10/rtl/minimig_ddr_map.vh` holds it, and `MM_DE10_STAGE_W` is the only value to move.
On the DE10 the core's DDRAM address is the HPS physical one, and Main maps StageBase/StageSize through the fpga-ddr
aperture (`0x2000_0000-0x3FFF_FFFF`), refusing an extent not wholly inside it (Main's DE10 facts, 2026-12-21).

What the core puts in that part of DDR, from the RTL (core address = HPS physical):

| Region | Address | Size | Source |
|---|---|---|---|
| Scaler buffers (sys/) | `0x2000_0000` | 8 MiB | `ascal` RAMBASE/RAMSIZE |
| RTG framebuffer, the blitter's | `0x2700_0000` | 8 MiB | `memory_router` (`sel_rtg`), `rtg_blit` (P96 at `$27000000`) |
| Drive sounds | `0x2780_0000` | 4 MiB | `drive_sounds` (`DS_BASE` `0x09E`) |
| **STAGE** | `0x27C0_0000` | 3 MiB | this build |
| (unused) | `0x27F0_0000` | to `0x27FF_3FFF`, and past the share page | the DE25 keeps its A2065 page here |
| Share page (AmigaDOS host files) | `0x27FF_4000` | 8 KiB | `memory_router` (`sel_dd`), Main |
| Z3 RAM 0 | `0x2800_0000` | 128 MiB | `memory_router` |
| Z2 / Z3 RAM 1 | `0x3000_0000` | 256 MiB | `memory_router` |
| A2065 mailbox | `0x1FF0_0000` | 64 KiB | `a2065_ddr3_mailbox` (below the aperture) |

So the extent touches none of them. The copier's reads are single 64-bit words. On the DE25 they take the
drive-sounds arbiter's m0 port, the A2065's, because the card is off there. On the DE10 the card stays on: `stg_arb`
(an `a2065_ddram_arbiter`) puts the card on m0, with priority, and the copier on m1, and its output takes
`dsnd_arb`'s m0. The copier only runs with the 68k halted, so the extra level costs the card and the drive sounds
nothing in normal use.

## Where sys/ comes from

This repository keeps one `sys/`: the DE25 framework (Template_MiSTer `de25-framework-routea` 131acf3). The DE10
framework branch, Template_MiSTer `lw-ocram-framework`, is the same code with the DE25 text, the debug macros and the
bench hooks left out. `tb/de10/lwo_sys_same.sh` holds the two together: every Verilog file of `lw-ocram-framework`
45ded85's `sys/` gives the same token stream as this tree's under every macro set (none, each, all, all but each),
with `MISTER_DE25*`, the DIAG names, the `LW_TB_*` hooks and the DE25 framework's two scaler trims
(`MISTER_DISABLE_DOWNSCALE`, `MISTER_DISABLE_VGA_SCALER`, which that branch lacks) held undefined; the check fails if
`Minimig_LWO.qsf` sets one of those. The other sys/ files the DE10 build reads (qip, tcl, sdc) are byte-identical.
One is not: `sys/ascal.vhd` has the DE25 framework's `OHRESC` (output counters to 4096). The stock revision's
bitstream is byte-identical to upstream's with it, so it changes nothing in this core's scaler, whose generics the
LWO macros do not touch.

So the LWO image is built from the DE10 framework at `lw-ocram-framework` 45ded85 (2b8a830, then the WORDS block, the
K9 code set, the ring-1 fence and their macro gating), as compiled text, without a second copy of the framework in
this repository.

## What the image advertises

| Word | Value | Meaning |
|---|---|---|
| C_VERSION | `0x0001_0000` | 1.0 |
| C_CAPS | `0x0000_080E` | bit 1 the download ring, 2 the OSD ring, 3 the EVT ring, 11 the events tier; no SECTOR, mount, LANE or removal bit |
| C_RING[1] | `0x2974_1C00` | kind 5, line 5, log2 13, 8,192 words at `0x7000` |
| C_RING[2] | `0x182C_0800` | OSD, 2,048 words at `0x2000` |
| C_RING[3] | `0x212C_1000` | EVT, line 4, 2,048 words at `0x4000` |
| C_K[8] | `0x0010_0100` | OSD: 16 rows of 256 bytes |
| C_K[9] | `0x000D_0005` | download player: selects 0, 2, 3 (never 1), gap 5 |
| LW directory | PAD (kind 1), WORDS (kind 6) | as the DE25 build 3 |
| PAD K0 / K1 / K2 | `0x040F_003C` / `0x2000_0000` / `0x0000_0040` | the honoured opcodes: 0x02-0x05, 0x10-0x13, 0x1A, 0x3D, 0x46 |
| PAD K9 | `0x0000_0002` | bit 0 clear (the link's pad arms are built), bits 2:1 = 1 (the Amiga code set), bit 3 clear (the link's key and mouse arms are built) |
| WORDS | kind 6, version `0x0002_0000`, window `0x01000`, `0x100` bytes, count 8 | the table below |

The WORDS table is the DE25 build 3's (de25/BUILD3.md 2), role i's word at block byte `0x80 + 4i`:

| i | descriptor | role | value |
|---|---|---|---|
| 0 | `0x0100_0004` | {StageDoorbell, None}, write | reads 0 |
| 1 | `0x0000_0005` | {StageDone, None} | `{seq[23:0], status[7:0]}` |
| 2 | `0x0000_0006` | {StageBase, None} | `0x27C0_0000` |
| 3 | `0x0000_0007` | {StageSize, None} | `0x0030_0000` |
| 4 | `0x0003_0001` | {DiskRequest, AmigaFloppy} | `{dsksync, status}`: the select-1 beat's first two replies |
| 5 | `0x0003_0002` | {DiskFifo, AmigaFloppy} | `{0, the third reply}`: the DMA word, or the FIFO count in a write |
| 6 | `0x0103_0003` | {DiskStanding, AmigaFloppy}, write | reads 0 |
| 7 | `0x0004_0001` | {DiskRequest, Ide} | `{0, the 0x63 answer}` |

The rings end at `0xF000`, the DE10's OCRAM window (HPS `0xFFFF_0000`, `0xF000` bytes). The values are computed from
`sys/ocram_cfg.vh`, `sys/hps_ocram_master.sv` and `sys/lw_sys_window.sv` at these macros, not read from a board. GPI
bit 26 is the OCRAM presence, bits 25 and 24 the LW firewall's, as on every LW/OCRAM DE10 build.

What Main does with it (the Main team's DE10 facts, 2026-12-21): the same hello and descriptors as the DE25; OCRAM
OSD wins over LW OSD; with the FR2 mask Main refuses the lane, so ring 1 stays unserved and downloads go over the
link, as on the DE25. Main grants the LW PAD only when the PAD block's K9 bit 0 is set; this image leaves it clear
(as the DE25 builds do), so pads stay on the link until that is settled. Main maps StageBase/StageSize through the
aperture with no DE10-specific change.

## Builds

Quartus 17.0.2 Lite in `theypsilon/quartus-lite-c5:17.0.2`, from `git archive` copies of the branch:
`quartus_sh --flow compile Minimig` (stock) and `quartus_sh --flow compile Minimig_LWO`.

Build 3, 2026-12-21 (`BUILD_DATE` 261221). Stock and fit 1 from e6c0a06 at the qsf's seed 24; fit 2 from 7258cea,
seed 1 (reverted in 89933c9). The stock rbf is byte-identical to upstream's (375e344) and to build 1's.

| | Stock `Minimig` | `Minimig_LWO` fit 1 (seed 24) | `Minimig_LWO` fit 2 (seed 1) |
|---|---|---|---|
| rbf | 4,055,328 bytes, sha256 `ade98edb…fd592300` | 4,090,396 bytes, sha256 `2a4252ff5c13997fa7b522c12d8c4506a4a11ac23b6b29263d6dd173047bf95b` | 4,062,144 bytes, sha256 `6f4d95909d5d1e20cf313f93f715a5fd96e2dcf67b1ab0c062fb4f136c7ddf39` |
| ALMs | 32,859 / 41,910 (78 %) | 35,033 (84 %): +2,174 on stock, +511 on build 1 | 35,072 (84 %) |
| Registers | 40,942 | 44,259 | 44,229 |
| Block memory | 2,426,415 bits, 344 RAM blocks | 2,429,423 bits, 347 RAM blocks | the same as fit 1 |
| DSP | 71 | 71 | 71 |

Worst slack per clock, ns, setup / hold (TimeQuest, the slow 1100 mV 85 C model; the qsf turns multicorner analysis
off):

| Clock | Stock | LWO fit 1 | LWO fit 2 |
|---|---|---|---|
| `clk_114` (`emu|pll` counter 0, 113.53 MHz) | **-0.128** (TNS -0.264) / 0.240 | **-0.002** (TNS -0.002) / 0.248 | **-0.159** (TNS -0.421) / 0.246 |
| `clk_sys` (counter 1, 28.38 MHz) | 0.513 / 0.268 | 0.344 / 0.254 | 0.393 / 0.250 |
| HDMI (`pll_hdmi` counter 0) | 0.149 / 0.210 | 0.177 / 0.243 | 0.174 / 0.260 |
| `h2f_user0_clk` (100 MHz: the LW bridge, the OCRAM master) | 2.495 / 0.379 | 0.894 / 0.322 | 0.786 / 0.325 |
| `FPGA_CLK2_50` | 3.647 / 0.414 | 6.136 / 0.414 | 5.057 / 0.417 |
| `spi_sck` | 5.621 / 0.456 | 5.056 / 0.465 | 5.677 / 0.347 |
| `FPGA_CLK1_50` | 7.146 / 0.414 | 7.642 / 0.410 | 8.141 / 0.414 |
| `pll_audio` | 14.598 / 0.261 | 14.188 / 0.251 | 14.374 / 0.261 |

**Neither LWO fit meets timing.** Both miss on `clk_114` setup, on upstream's own path: TG68K `exec[74]` (clk_sys) to
`sdram_ctrl` `sd_addr[7]` / `[11]` (clk_114), the path the stock image misses by 0.128 ns. None of the builds 2 and 3
logic is on the failing paths. Recovery is at least 3.774, removal at least 1.107 and minimum pulse width at least
1.101 in both fits. The `lw_bridge.sdc` net-delay bounds were not re-reported for build 3.

Build 1, from f8270ae (2026-12-21, `BUILD_DATE` 261221, seed 24): `Minimig_LWO` 4,067,088 bytes, sha256
`6264a00f2073ab2f4210b8f0678f1b00af73cc5ffe272125e3835549f3ddfada`, 34,522 ALMs (82 %), 42,970 registers, 2,427,439
block memory bits in 345 RAM blocks; worst setup slack `clk_sys` 0.067 ns, `clk_114` 0.175 ns (it met timing).

## Checks

- `tb/de10/lwo_sys_same.sh <Template clone> [45ded85]`: sys/'s DE10 text against `lw-ocram-framework` (above).
- `tb/de25/minimig_de10_same.sh`: the core's own files against upstream 375e344. Stock and every set without
  `MISTER_LW` match exactly; the `MISTER_LW` sets of Minimig.sv (the LWO arms) pass through the owner-signed entry in
  `tb/de25/minimig_de10_same.allow` (2026-12-21). The `MISTER_LW` sets of `hps_ext.v`, `rtl/minimig.v`,
  `rtl/paula.v` and `rtl/paula_floppy.v` (`[MISTER_LW]` and `[all]`, eight sets) have PROPOSED, commented entries:
  until they are signed the check fails on exactly those eight sets, and with them it passes.
- The DE10 arms of the builds 2 and 3 benches: `tb/de25/minimig_words.sh` (Minimig_LWO.qsf's count, the DE10 table
  and extent, the table's faults planted in the DE10 arm), `minimig_stage.sh` (the copier at the DE10 extent behind a
  card reader on `stg_arb`), `minimig_kbm.sh` and `minimig_fdd.sh` (without `MISTER_DE25`).
- The DE25 revisions: every core file `Minimig_DE25.qsf` and `Minimig_DE25_ab.qsf` compile preprocesses to the
  same token stream as on `de25-minimig-b3` (Minimig.sv 9,879 tokens under the DE25 qsf); sys/ moves only by the
  framework's WORDS gating.
