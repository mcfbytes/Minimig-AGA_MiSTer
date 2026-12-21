# Build 2 plan (after build 1's board run)

Agreed with Main for its wave after v0.8.0. Build 2 = the STAGE block and copier, `MISTER_LW_KBM` with the Amiga
adapter, and the wheel answer.

## Keyboard and mouse over the LW bridge (owner ruling, 2026-12-20)

- Enable `MISTER_LW_KBM` (with `MISTER_LW_PAD`). Minimig's `hps_io` sets no `PS2DIV` (default 0, `Minimig.sv:86`), so the
  tier's PS2DIV guard does not trip.
- A core-side adapter feeds Minimig's own handshake (`kbd_mouse_data`, `kbd_mouse_type`, `kbd_mouse_level`,
  `mouse_buttons`, `Minimig.sv:49-52`) from the tier's stores:
  - key store `0x05`: its byte is an Amiga keycode (Main declares this per core), not PS/2;
  - mouse store `0x04`: `{buttons, dx, dy}`.
- The link's key and mouse arms stay built, so an older Main still works over SPI.
- Estimate: 35-45 ALMs for the tier, 30-60 for the adapter. Sim: every key and mouse event reaches userio in order,
  with the FIFO level honoured.

## Kickstart, ext ROM and HRTmon via STAGE (owner ruling, 2026-12-20)

STAGE is a framework directory kind any core can declare (Main's contract, PROVISIONAL):
- **Discovery:** a STAGE directory entry in the core's LW window declares the staging extent `{core base, size}`
  (Minimig: core `0x27C0_0000`, 3 MiB, the HPS window's free gap) and two LW words, DOORBELL (write) and DONE (read).
  Main touches no STAGE offset the entry does not list.
- **Table** at the extent's head: header `{magic "STG1", seq, count, 0}`, then `count` entries `{dest, src offset,
  len, 0}` (32-bit little-endian words; `dest` in the core's own address space). Image bytes follow in the extent.
- **Main publishes** bytes, then entries, then the header last; a store barrier; one read-back of the header; then
  DOORBELL = `seq`.
- **The core, on DOORBELL:** read the header. A wrong magic or `seq != DOORBELL` answers `BadTable`; keep this check
  strict, because whether an HPS DDR write lands before a later LW store is unverified on both boards. An entry
  outside the extent or the core's writable map answers `BadRange`. A core not in its copy state (68k not held in
  reset) answers `Refused`. Otherwise copy every entry in order into SDRAM, then DONE = `{seq, Done}`; DONE reads
  `{seq, Busy}` meanwhile.
- **Abandon:** a teardown drops RUN first; a copy cut short leaves a core that is being reset or reloaded.
- Main then releases reset. Cores without STAGE (build 1, the DE10) keep loading ROMs over the link. OCRAM ROM
  frames are dropped.
- Work: the STAGE block in `sys/` (framework) and Minimig's copier (DDR port A read, SDRAM write through the host
  path with the 68k in reset; about 37 ms for 512 KB, computed).

## Key-store code set

The PAD entry's K9 bits 2:1 declare the code set (PROVISIONAL): 0 = PS/2 (every existing build), 1 = Amiga keycode.
Minimig declares 1. The key byte is the full Amiga keycode, bit 7 = key-up, as Main sends over the link today.

## Open: the mouse wheel

The link's mouse report carries a wheel byte; the mouse store has no slot for it. Minimig consumes one: `userio` keeps a
scroll count read at SCRDAT (`rtl/userio.v:348`). Plan: the PAD block's mouse-extension store (`0x04` index 1,
`ps2_mouse_ext[15:0]`). The adapter serialises each store into Minimig's one-byte typed events (x, y, wheel, buttons).

## Status words

Only STAGE's DONE word for now; LEDs, floppy motor/track and the machine-config echo wait for a UI that reads them.

## Unchanged

Joysticks on LW PAD, OSD on OCRAM OSD, status/MT32 on OCRAM EVT, IDE/CD sector data on OCRAM ring 1 (Main's wave).
Floppy, resets, config frames, RTC and IDE status reads stay on the link.

## WORDS (owner ruling, 2026-12-21): STAGE's words become roles

One generic WORDS directory kind: a per-core LW register block. Each word is a protocol-named role
`{use[15:0], protocol[23:16], dir[24]}` with one offset per word, touched only as listed. STAGE's DOORBELL, DONE and
extent are WORDS roles. Framework tier: est. 20-40 ALMs plus a read mux per word. Built in build 2 with STAGE.

# Build 3 plan

- Floppy tracks over OCRAM ring 1: a write-only track opcode on select 0 into `paula_floppy`'s FIFO; words arriving with
  no read request active are discarded. The select-1 path stays.
- Role words, declared only in a build that decodes them:
  - `{DiskRequest, AmigaFloppy}` read = `{sync[31:16], request[15:8], track[7:0]}`;
  - `{DiskFifo, AmigaFloppy}` read = FIFO count;
  - `{DiskStanding, AmigaFloppy}` write = the effect of `0x1000|bits`;
  - `{DiskRequest, Ide}` read = the `0x63` answer, bit 8 = the CDDA request.
- Reads have no side effects and reflect every acknowledged link word and played record before C_IDX[1] is stored
  (registered mirrors). Checked: the `0x63` reply and the floppy status word have no read side effect today; only the
  track-data words that follow pop the FIFO (write capture, which stays on the link).
- Stays on the link (ruled): reset/halt/release/config frames, the RTC, CD32/CDTV status and crop, floppy write
  capture, core-to-host sectors. The boot screen moves to STAGE with the Kickstart (no extra core work).

# Build 2 as built

The qsf adds `MISTER_LW_WORDS=4`, `MISTER_LW_KBM=1` and `MISTER_LW_KBM_CODES=1`; FR2 and ring 1 log2 13 are unchanged.
Benches: `tb/de25/minimig_words.sh`, `minimig_stage.sh`, `minimig_kbm.sh`, each with planted faults.

## WORDS (kind 6, version 2.0, block `0x01000`, 0x100 bytes)

The layout Main coded (docs/LW_BRIDGE.md "WORDS"); the ids are frozen in `de25/BUILD3.md` §1-§2. Build 2 lists roles 0-3:

| i | offset | descriptor | role | value |
|---|---|---|---|---|
| 0 | `0x80` | `0x0100_0004` | StageDoorbell (write) | reads 0 |
| 1 | `0x84` | `0x0000_0005` | StageDone | `{seq[23:0], status[7:0]}` |
| 2 | `0x88` | `0x0000_0006` | StageBase | `0x27C0_0000` |
| 3 | `0x8C` | `0x0000_0007` | StageSize | `0x0030_0000` |

## STAGE copier (`de25/rtl/minimig_stage.sv`)

- **DONE** status: 0 Busy, 1 Done, 2 BadTable, 3 BadRange, 4 Refused. `{0, Busy}` from reset. A doorbell while Busy is
  ignored; DONE's seq field is the doorbell word's low 24 bits, so Main counts seq mod 2^24 and never uses 0.
- **Doorbell:** the copier takes `seq` = the word stored. Without the copy state it answers Refused at once. The copy
  state is userio's `cpuhlt`, Main's 0xF1 HLT bit, the halt the m68k bridge's host path needs.
- **Checks, all before the first write:**
  - BadTable: the header's magic is not "STG1" (`0x3147_5453`), or its seq is not the doorbell's;
  - BadRange: `count > (SIZE-16)/16`; or, for any entry, `src >= SIZE`, `len > SIZE - src`, `dest >= 2^24`,
    `len > 2^24 - dest`, or an odd `dest` or `len`.
  - `count` 0 is Done. A zero-length entry is skipped.
- **Copy:** each entry is one 0xF0 frame into userio (`F0`, dest's three bytes, a page byte, then the data
  bytes), as Main's link upload makes it. userio's `bootrom` tracking (F80000/FE0000) therefore sees the same writes.
  - While the copier owns userio, the link sees no userio wait. It takes userio only between link UIO
    transactions and gives it back after one.
  - Its DDR reads are single 64-bit words at core `0x27C0_0000 + 8i`, through the drive-sounds arbiter's m0 port,
    the A2065's. The card is held in reset on DE25, so the port answers it with waitrequest.
- **Abandon:** if `cpuhlt` falls mid-copy, the frame is cut (ENA low) and DONE = Refused. If the core reset
  (`reset_d`) comes mid-copy, DONE = `{0, Busy}`. Either cut can let userio's last pair land late (it updates
  `host_cs` only under IO_ENA); the link's cut records do the same.
- Throughput is bound by the bridge's host write: the bench measures ~845 ns a word, about 0.22 s for 512 KB
  (the 37 ms estimate above did not count it).

## Keyboard and mouse (`de25/rtl/minimig_lw_kbm.sv`)

- PAD K9 bits 2:1 = 1 (the Amiga code set). The framework's `MISTER_DISABLE_SPI_KBM` flag moved from K9 bit 1 to
  bit 3 to make room (unset here).
- Key store `0x05` idx 0: byte = Amiga keycode, bit 7 = key-up. It becomes one type-2 event.
- Mouse ext store `0x04` idx 1: the wheel byte, signed; it is latched. Mouse store `0x04` idx 0 is
  `buttons | dx<<8 | dy<<16`. It becomes the link frame's events in the link's order:
  1. dx (type 0);
  2. dy (type 1);
  3. buttons (sets `mouse_buttons`, no level toggle);
  4. the latched wheel (type 1), which is then cleared.
- Events are 32 `clk_sys` cycles apart (ciaa samples on `clk7n_en`). A 16-deep queue sits behind PAD's 16-entry
  FIFO, and Main keeps to STAT's room as the PAD contract says. The link's 0x04/0x05 arms stay built.
