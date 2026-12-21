<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Minimig on the DE10-Nano with the LW bridge and OCRAM (Minimig_LWO)

`Minimig_LWO.qpf` / `Minimig_LWO.qsf` is a second DE10-Nano revision of this core. It carries the same transit as the
DE25 build 1 (de25/MAIN-OCRAM-CONTRACT.md): the LW bridge with its PAD block, and the OCRAM mailbox with the OSD,
EVT, download (FIO) and UIO tiers and the FR2 select mask. The stock revision, `Minimig.qpf` / `Minimig.qsf`, is
unchanged and still builds the upstream bitstream byte for byte. Nothing here has run on a board.

## What differs from the stock revision

- **The qsf.** `Minimig_LWO.qsf` is `Minimig.qsf` plus ten macros: `MISTER_LW`, `MISTER_LW_PAD`, `MISTER_OCRAM`,
  `MISTER_OCRAM_OSD`, `MISTER_OCRAM_EVT`, `MISTER_OCRAM_FIO`, `MISTER_OCRAM_FIO_GAP=5`, `MISTER_OCRAM_FIO_RING=13`,
  `MISTER_OCRAM_UIO` and `MISTER_OCRAM_FIO_SELS=13`. These are the DE25 qsf's transit lines; the DE25-only ones
  (`MISTER_DE25*`, the DDRAM2 self-hold) do not apply: the DE10 has no shell, no SHELL_CAPS/STAT and no DDRAM2.
- **Minimig.sv.** One `` `elsif MISTER_LW `` arm each, after the `MISTER_DE25` arm: CONF_STR field 1 starts with the
  LW window token (`` "Minimig;", `SYS_LW_CAPS "UART115200:230400,MIDI;" ``, the form PSX's LW build uses), and
  `hps_io` takes the 384-bit `HPS_BUS`. The DE25 arms and the stock arms are untouched.
- **The core's RTL** is otherwise the stock DE10 text. The Z3 fast RAM stays on the DE10's DDRAM (f2sdram), as
  upstream has it. The sinks a UIO record reaches (userio `0xF0`, the `0x61` IDE, CD, Akiko and CDTV paths) are the
  same RTL at the same `clk_sys` as on the DE25, where `tb/de25/minimig_fio.sh` showed they keep up at gap 4-7.

## Where sys/ comes from

This repository keeps one `sys/`: the DE25 framework (Template_MiSTer `de25-framework-routea` 439235e) plus the
FR2 mask. The DE10 framework branch, Template_MiSTer `lw-ocram-framework`, is the same code with the DE25 text, the
debug macros and the bench hooks left out. `tb/de10/lwo_sys_same.sh` holds the two together: every Verilog file of
`lw-ocram-framework` 2b8a830's `sys/` gives the same token stream as this tree's under every macro set (none, each,
all, all but each), with `MISTER_DE25*`, the DIAG names, the `LW_TB_*` hooks and the DE25 framework's two scaler trims
(`MISTER_DISABLE_DOWNSCALE`, `MISTER_DISABLE_VGA_SCALER`, which that branch lacks) held undefined; the check fails if
`Minimig_LWO.qsf` sets one of those. The other sys/ files the DE10 build reads (qip, tcl, sdc) are byte-identical.
One is not: `sys/ascal.vhd` has the DE25 framework's `OHRESC` (output counters to 4096). The stock revision's
bitstream is byte-identical to upstream's with it, so it changes nothing in this core's scaler, whose generics the
LWO macros do not touch.

So the LWO image is built from the DE10 framework at `lw-ocram-framework` 2b8a830 (its 9 dafd630 fixes and FR2 on
top of ed1ec56), as compiled text, without a second copy of the framework in this repository.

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
| LW directory | PAD (kind 1) only | PAD K9 = 0: the link's pad arms are built (no `MISTER_DISABLE_SPI_PAD`) |

The rings end at `0xF000`, the DE10's OCRAM window (HPS `0xFFFF_0000`, `0xF000` bytes). The values are computed from
`sys/ocram_cfg.vh` and `sys/hps_ocram_master.sv` at these macros, not read from a board. GPI bit 26 is the OCRAM
presence, bits 25 and 24 the LW firewall's, as on every LW/OCRAM DE10 build.

What Main does with it (the Main team's DE10 facts, 2026-12-21): the same hello and descriptors as the DE25; OCRAM
OSD wins over LW OSD; with the FR2 mask Main refuses the lane, so ring 1 stays unserved and downloads go over the
link, as on the DE25 build 1. Main grants the LW PAD only when the PAD block's K9 bit 0 is set; this image leaves it
clear (as the DE25 build 1 does), so pads stay on the link until that is settled.

## Builds

Quartus 17.0.2 Lite in `theypsilon/quartus-lite-c5:17.0.2`, from `git archive` copies of the branch:
`quartus_sh --flow compile Minimig` (stock) and `quartus_sh --flow compile Minimig_LWO`.

Both from f8270ae, built 2026-12-21 (`BUILD_DATE` 261221), each one fit at the qsf's seed 24:

| | Stock `Minimig` | `Minimig_LWO` |
|---|---|---|
| rbf | 4,055,328 bytes, sha256 `ade98edb…fd592300` | 4,067,088 bytes, sha256 `6264a00f2073ab2f4210b8f0678f1b00af73cc5ffe272125e3835549f3ddfada` |
| ALMs | 32,859 / 41,910 (78 %) | 34,522 (82 %), +1,663 |
| Registers | 40,942 | 42,970 |
| Block memory | 2,426,415 bits, 344 RAM blocks | 2,427,439 bits, 345 RAM blocks |
| DSP | 71 | 71 |

The stock rbf is byte-identical to the upstream base's (375e344, built the same way in `/mnt/source/minimig-de10-up`).

Worst slack per clock, ns (TimeQuest, the slow 1100 mV 85 C model; the qsf turns multicorner analysis off):

| Clock | Stock setup | LWO setup | Stock hold | LWO hold |
|---|---|---|---|---|
| `clk_114` (`emu|pll` counter 0, 113.53 MHz) | **-0.128** (TNS -0.264) | 0.175 | 0.240 | 0.247 |
| `clk_sys` (counter 1, 28.38 MHz) | 0.513 | 0.067 | 0.268 | 0.246 |
| HDMI (`pll_hdmi` counter 0) | 0.149 | 0.347 | 0.210 | 0.189 |
| `h2f_user0_clk` (100 MHz: the LW bridge, the OCRAM master) | 2.495 | 0.435 | 0.379 | 0.328 |
| `FPGA_CLK2_50` | 3.647 | 4.741 | 0.414 | 0.417 |
| `spi_sck` | 5.621 | 5.795 | 0.456 | 0.371 |
| `FPGA_CLK1_50` | 7.146 | 7.927 | 0.414 | 0.272 |
| `pll_audio` | 14.598 | 14.226 | 0.261 | 0.248 |

The LWO image meets timing on every clock (recovery at least 3.905, removal at least 1.104, minimum pulse width at
least 1.101). The stock image keeps upstream's -0.128 ns, as the base does. `lw_bridge.sdc`'s net-delay bounds on the
crossings hold (`report_net_delay`: worst slack 3.420 of 8.0 ns); the build has no Gray bus, so no max-skew bound.
`clk_sys` keeps only 0.067 ns of setup margin, so another seed or a later change could tip it.

## Checks

- `tb/de10/lwo_sys_same.sh <Template clone> [2b8a830]`: sys/'s DE10 text against `lw-ocram-framework` (above).
- `tb/de25/minimig_de10_same.sh`: the core's own files against upstream 375e344. It passes for no macro (stock) and
  every set without `MISTER_LW`, and fails on the four `MISTER_LW` sets of Minimig.sv, the LWO arms. The entry that
  admits them is in `tb/de25/minimig_de10_same.allow`, commented out until the owner signs it.
- The DE25 revision: Minimig.sv's token stream with `Minimig_DE25.qsf`'s macros is unchanged (9,431 tokens), and no
  other file it compiles is touched, so the DE25 fit 3 image stands.
