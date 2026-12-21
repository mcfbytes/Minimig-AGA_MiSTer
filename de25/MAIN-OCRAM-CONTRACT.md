# The OCRAM wire contract with Main (2026-12-20)

Main's side of the full OCRAM path for Minimig is designed (not yet built or released). This is the part the core
and framework must meet. It extends the existing LFRAME record and ring 1 (framework `docs/OCRAM_MAILBOX.md`, "The
download tier as built", "The UIO and OSD frames as built"): no new record kind, no new C_CAPS bit.

## What the core advertises

| Word | Minimig build | Meaning to Main |
|---|---|---|
| C_CAPS bit 1, C_RING[1] | `{kind 5, line 5, log2 10, 0x1000}`, or log2 13 at `0x7000` | ring 1 exists; its size caps every record |
| C_K[9] | `0x000D'0005` with the FR2 mask (selects 0, 2, 3; gap 5); `0x000F'0005` without it | the selects the player plays, and its strobe gap |
| SHELL_CAPS bit 5, SHELL_STAT bits 3/4 | set with `MISTER_DE25_DDRAM2` | Main withholds RUN and the link until calibration is done (later Main) |

What select 1 means is Main's per-core fact: Main will never send select 1 to Minimig. The FR2 mask makes that
impossible on the core side too. Today's Mains (v0.7.8, v0.8.0) lack the per-core fact, so build 1 must not
advertise select 1.

## Record

`{kind 0x30, arg = {odd[7], tag 0[6:3], capture 0[2], sel[1:0]}, len}`, then `len` ring words. Each ring word is two
link words, low half first, opcode first; `odd` drops the last high half. One record is one link transaction: the
player raises `sel`, strobes each word GAP cycles apart (held by `IO_WAIT`), and drops the select at the record's end.
`sel` 0 = UIO (register frames, IDE/CD `0x61` data), 2/3 = OSD.

## Rules for the core

- **Sinks:** every decoder a record reaches (`userio` including `0xF0`, and the `0x61` sinks: IDE, Akiko, CDTV, CDDA
  FIFOs) takes one word per GAP `clk_sys` cycles, or raises `IO_WAIT` within GAP − 3 cycles of the strobe. No reply is
  read on the lane: `0x62`, `0x63`, the floppy and crop stay on the link.
- **Ordering:** the fabric plays records in ring order, only between link transactions, and stores C_IDX[1] only
  after the record's select has dropped. Main sends no link word while a record is unplayed.
- **Abandon:** when RUN falls, the record in flight ends short (the select drops, the walker discards the rest). The
  core must tolerate a partial `0xF0` or `0x61` run at RUN's fall.
- **Ring size:** log2 10 carries everything; log2 13 (8,192 words at `0x7000`, legal on Minimig: no SECTOR tier, no
  DIAG) halves the Kickstart's frame count. Recommended if the fit allows.

## What rides the lane (Main's plan)

| Traffic | Path | Main release |
|---|---|---|
| Kickstart, ext ROM, HRTmon | NOT on the lane: dropped for STAGE (HPS DDR staging plus a core copy, de25/BUILD2.md) | the wave after v0.8.0 |
| Config and reset frames | stay on the link | — |
| IDE sector writes (259 link words) | one record each | the wave after v0.8.0 |
| CD sectors (up to 1,179 link words) | one record each | the wave after v0.8.0 |
| Floppy | stays on the link: it reads replies on select 1. A lane path would need a write-only track-data opcode in the core (a core request) | not planned |

## Owner rulings (2026-12-20)

- A2065 on the DE25: deferred, no per-device DT node. The card stays off on the DE25.
- Main's real-time thread may copy sector bytes into the ring, so IDE and CD sectors go on the lane.
- Main gates the whole load on calibration: no RUN until SHELL_STAT bit 3; bit 4 gives a linkless entry and a message.
- Main's whole OCRAM path (select map, ROM/config frames, calibration gate, IDE and CD sectors, board tests) is one
  wave after Main v0.8.0, not a point-release trickle.
