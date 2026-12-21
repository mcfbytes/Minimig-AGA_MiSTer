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
