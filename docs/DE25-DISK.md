<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# The disk lane of the DE25: every `sd_*` slot over the OCRAM mailbox

`MISTER_OCRAM_DISK` carries the block requests of `hps_io` (reads and writes, up to 10 slots, up to 16 KB a request) over
the mailbox of [OCRAM_MAILBOX.md](OCRAM_MAILBOX.md) instead of the serial link. The core's text does not change, and
the link stays as the fallback. Without the macro nothing is built.

Status: **simulated and fitted, never run on a board. No released Main serves the lane.** A core built with it works on such a Main
over the serial link, unless it also sets `MISTER_DISABLE_SPI_BLK`: then its slots do not work at all. Two cores were built with Quartus
with and without the lane, and met timing ("Cost"). The bench is `tb/de25/disk.sh`; what is owed is in
[tb/de25/OWED-disk.md](../tb/de25/OWED-disk.md). Times here are computed unless a line says otherwise.

Why: a link word must be acknowledged on the DE25. If two stores and two reads cost what they cost on the other
HPS bridge, that is about 2.8 us a word, so 8 KB on an 8-bit core takes about 23 ms (4.3 ms measured on the DE10).

## The files

| file | clock | what it does |
|---|---|---|
| `sys/hps_io.sv` | `clk_sys` | under the macro: the link's block signals become `sd_*_l`, and `de25_disk_sys` stands between them and the `sd_*` ports |
| `sys/de25/de25_disk_sys.sv` | `clk_sys` | instance `disk_lane` of `hps_io`: picks a slot, holds its request, makes the strobes, samples a write's buffer |
| `sys/de25/de25_disk.sv` | both | in `sys_top_de25`: the ring half and all the crossings |
| `sys/de25/de25_disk_ring.sv` | mailbox | reads ring 4 on consumer port 1, writes the lane's EVT records |

The halves meet on `HPS_BUS`: to the core `[131:95]` = {bind, enable, code[2:0], d[31:0]}, from it `[218:132]` =
{BLKSZ, on, answer[31:0], ok, go, tag, wr, rd, slot, blk_cnt, lba, go}. These are the block slots' wires of the LW and
SECTOR tiers, so the lane cannot be built with those. A mix stops the build with a module name that says why.

## Macros

| macro | value | meaning |
|---|---|---|
| `MISTER_OCRAM_DISK` | defined or not | build the lane. Needs `MISTER_DE25`, `MISTER_LW`, `MISTER_OCRAM` |
| `MISTER_OCRAM_DISK_GAP` | 3 to 15, default 4 | clocks from one `sd_buff_wr` to the next. Address and data are steady one clock before and after it |
| `MISTER_OCRAM_DISK_WGAP` | 3 to 31, default 8 | clocks each write address stays. `sd_buff_din` may follow it by up to this less 2 |

Not with: `MISTER_OCRAM_SECTOR_SLOT`, `MISTER_OCRAM_MOUNT0/1_SLOT`, `MISTER_LW_SECTOR_SLOT`, `MISTER_OCRAM_DIAG`,
`MISTER_OCRAM_FIO_RING` 13 (it lies in ring 4's words).

`MISTER_DISABLE_SPI_BLK` may stand beside the lane. It takes the link's block commands out of the core, so there is no fallback, and a cut
transfer ends in another way (next chapters). C_CAPS bit 16 tells Main. The lane counts as the tier of every slot, so
`MISTER_DISABLE_SPI_BLK_UNUSED` must stay 0. Set it only when every Main the core will meet serves the lane.

## Registers

| offset | word | bits used |
|---|---|---|
| `0x0C` | H_SECTOR | bit 3: Main asks for the lane |
| `0x1C`, `0x20` | H_IDX[3], H_IDX[4] | Main's tail of the EVT ring, its head of ring 4 |
| `0x88` | C_CAPS | bit 13: the lane is built. Bit 4: ring 4 exists |
| `0x8C` | C_STATE | bit 11, bit 12: the EVT ring, ring 4 stopped on a fault until the next hello |
| `0x9C`, `0xA0` | C_IDX[3], C_IDX[4] | the EVT ring's head, ring 4's tail |
| `0xA4` | C_BIND | bit 3: the lane has the slots |
| `0xC0` | C_RING[4] | `0x38341C00`: kind 7 (disk), 8,192 words at `0x7000` |

## Records

The first word is {kind[31:24], arg[23:16], length in words[15:0]}. `tag` is arg[3:0].

| ring | kind | arg | length | meaning |
|---|---|---|---|---|
| EVT | `0x2B` DREQ | tag | 2 | a request: the word `GET_SDSTAT` would return, then the LBA |
| EVT | `0x2C` DWSEG | {last, 0, tag} | 32 to 128 | the next words of a write, first byte in [7:0]. **Length 0 is legal: skip it** |
| 4 | `0x12` DSEG | {last, 0, tag} | 1 to 8,191 | the next words of a read's answer |
| 4 | `0x13` DSKIP | tag | 0 | no answer now: go on to the other slots |
| 4 | `0x14` DTAKE | tag | 0 | Main takes this write |

The fabric skips any other record on ring 4 by its length, and any with a tag that is not the open request's.
Example: `0x2B030002, 0x0000BE45, 0x00000022` is tag 3, slot 1, a read of 32 blocks of 256 bytes from LBA 0x22.

## What the fabric does

1. **Pick.** It looks at the slots in turn. A request must hold still for 64 clocks; then DREQ is posted.
2. **Wait.** `sd_ack` stays low. If the core changes or withdraws the request, the tag is spent: the old answer is
   skipped and the new request is posted. The LBA may therefore settle late, for writes as well.
3. **Skip.** After DSKIP the slot is left alone for up to 65,536 clocks (2 ms at 32 MHz), then asked again.
4. **Read.** `sd_ack` rises with the first DSEG. 32 clocks later the strobes start; 32 clocks after the last, it falls.
   Main sets the length: the answer ends with `last`. The address stops at its top, as in `hps_io`.
5. **Write.** `sd_ack` rises with DTAKE. The fabric counts `(count + 1) << (BLKSZ + 7)` bytes, at most 16,384.
   `sd_ack` falls only after Main's H_IDX[3] has passed the last DWSEG.
6. **Hold.** A slot just served is not looked at for 128 clocks, since a core may drop its request late.

**Cut transfers, with the link's block commands built.** If the session ends in a transfer (Main died, RUN or the I/O view fell, a ring fault), `sd_ack` stays
up and `GET_SDSTAT` on the link shows that request and no other. The next block command finishes it. A read's
strobes that were already made are not repeated; a write is sent whole again. A mount on that slot also ends it, without
the write: old data must not reach a new image. **So a mount before the link's round costs the core that transfer:** a
write is lost, a read ends short, and the core is not told. On ring 4's fault a write in progress still finishes on the EVT ring.
The `clk_sys` half watches RUN and the view itself, so this holds if the mailbox's clock has died.

**Cut transfers with `MISTER_DISABLE_SPI_BLK`.** `sd_ack` stays up, and only two things end the transfer: a mount notice on that slot, or
a load of the core. The data is lost either way. `GET_SDSTAT` reads 0; `0x17` and `0x18` do nothing. A new hello does not end it, and the lane
does not bind while it stands: C_BIND bit 3 stays 0. So Main must load the core again after it lost the lane in a transfer.

**Mounts while bound.** The lane looks at a mount notice only in a cut transfer. While it is bound, a notice on any slot changes nothing in
the lane: a request on another slot goes on, and one on the same slot too. That is why Main shuts the slot first (rule 6).

**No timeout.** A posted DREQ waits for ever, and no other slot is served meanwhile. The other mailbox tiers go on.

**Errors on the on-chip RAM.** A failed read or store is made again; the eighth failure in a row stops ring 4. A failed
head store of a request posts it again. A failed one of a write's last segment posts a DWSEG of length 0.

**The crossings.** One word at a time goes to `clk_sys`, and the next only after its answer; that round trip is longer than
the handshake needs. Two requests are at least 64 `clk_sys` apart. So no launch meets a busy crossing; the bench checks it.

## Times (computed)

Word time = the largest of (strobes x GAP clocks), (about 45 ns + 5.5 clocks) and one ring read. The ring read has not been
measured on this board; above the first figure (500 ns at 32 MHz, 8-bit) it sets the pace.

| | clock | lane | link here |
|---|---|---|---|
| 8 KB read, 8-bit, GAP 4 | 32 MHz | 1.02 ms | 23 ms |
| the same | 28 MHz | 1.17 ms | 23 ms |
| 16 KB read, 8-bit, GAP 3 | 14.3 MHz | 3.4 ms | 46 ms |
| 8 KB write, 8-bit, WGAP 8 | 32 MHz | 2.05 ms and Main's drains | 23 ms |

In simulation, with an on-chip RAM that answers in about 100 ns and a host that answers at once: 1.04 ms and 2.09 ms for 8 KB at 32 MHz, 8-bit.

Main's time comes on top. The fabric reads H_IDX[3] at the poll period (41 us), so each wait for Main's tail adds up to that.

**The longest pause between two steps of an index,** for Main's timeout. An index moves once a segment. At 14.3 MHz and the longest gaps the
pause is 2.1 ms in a read and 1.1 ms in a write. 100 ms without a step means the lane is lost, with three exceptions: `clk_sys`
stands still; a core with `MISTER_OCRAM_LANE` holds `ioctl_wait` while a capture's REPLY is open; the EVT ring is full, which only Main can end.

## Cost (fitted, Quartus Prime Pro 26.3)

| core | slots | without | with | |
|---|---|---|---|---|
| Template with its two-slot example | 2 | 13,534 ALMs | 14,136 | +602, the example's own logic among them |
| PC-FX | 3 | 34,673 ALMs | 35,347 | +674 |

No M20K, DSP or PLL. Both had the mailbox already; a core without `MISTER_OCRAM` pays its floor as well. A core that leaves the SECTOR or mount
tiers for the lane gets their ALMs back.

## Recipe: moving a core

**The macros, by case.** All go into the DE25 `.qsf`, beside `MISTER_LW` and `MISTER_OCRAM`.

| the core has | set | look at |
|---|---|---|
| one CD image, read only | `MISTER_OCRAM_DISK` | Main sets the length of a read, so 2,352 or 2,448 bytes a block need no macro. Tie the slot's `sd_wr` to 0. A buffer that takes a strobe every 3 clocks may set `_GAP` 3 |
| a hard disk or floppy with writes | the same | the write buffer (step 3). `_WGAP` when `sd_buff_din` comes later than 6 clocks after the address |
| a save file in a slot | the same | alone it is not worth 600 ALMs: a save is small and seldom |
| several slots | the same | the lane has all slots of `hps_io`, up to 10, and serves one request at a time. There is no choice by slot |
| `BLKSZ` other than 512 bytes | nothing more | the lane takes `BLKSZ` from `hps_io`. `MISTER_OCRAM_BLKSZ` belongs to the mount tiers: remove it |
| `WIDE(1)` | nothing more | a strobe carries two bytes, so the same gap gives twice the rate |
| only Mains that serve the lane | also `MISTER_DISABLE_SPI_BLK` | not today |

**The steps.**

1. Remove the block-slot macros named above and any `lw_blk_mux` or `lw_save_mux`; `sd_*` goes straight to `hps_io`. Tie `sd_blk_cnt`
   to 0 where it is not used. A request, `(sd_blk_cnt + 1)` blocks, may be at most 16 KB.
2. **GAP:** nothing in the core may need more clocks a strobe. **WGAP:** count the clocks from `sd_buff_addr` to `sd_buff_din`; at most
   WGAP - 2. A buffer on another clock or in SDRAM needs its own count.
3. The write buffer must be final when `sd_wr` rises, as the link requires too.
4. From the rise of `sd_ack` the LBA, the count and the direction must stand still until it falls. A request may change or be dropped before it.
5. **Timing constraints:** `hps_io`'s registers keep their paths, except the block outputs. `sd_ack` and `sd_buff_*` now come from
   registers in `emu|hps_io|disk_lane|` and from `emu|hps_io|sd_ack_l` and `sd_buff_*_l`. Search the core's `.sdc` files:
   `grep -nE 'hps_io\|(sd_|\*)' *.sdc`. Give each hit the same rule for `hps_io|disk_lane|*`, and check in the timing report
   that no collection is empty: Quartus only warns about one. The Saturn has such a line.
6. First build without the lane, second with it. Then time `sd_rd` to the fall of `sd_ack` on both carriers.

The Template shows it: the two commented lines in `Template_DE25.qsf` build a user of two slots, `de25/rtl/tpl_disk_user.sv`.

**What makes the lane unsuitable.**

- The data does not come through `sd_*`: disks on `EXT_BUS` (ao486, PCXT, Minimig, Archie's hard disks), the AtariST's ACSI, and CD sectors sent
  as downloads (TurboGrafx16, Mega CD, Neo Geo, 3DO, Saturn). The downloads are on the mailbox already where the core sets `MISTER_OCRAM_FIO`.
- One slot must go on while another waits for a slow file. The lane serves one request at a time.
- More than 10 slots, or a request above 16 KB.
- The core needs another tier on ring 4: SECTOR, a mount tier, `MISTER_OCRAM_FIO_RING` 13. The PSX stays on SECTOR and the mount tiers.
- The DE10 build needs it too: the lane is DE25 only.
- Fewer than about 700 ALMs are free, or the core meets timing only with a lucky seed.

### Which images Main must serve

The lane has all slots or none, so a Main that binds must serve **every** kind of image of that core on it. In the Main tree read, some images have
handlers with link calls of their own, beside the common block service: whole Commodore tracks (`c64_readGCR`, `c64_writeGCR`), Apple DSK
(`a2_readDSK`, `a2_writeDSK`), Apple-IIgs (`iigs_read`, `iigs_write`), the Mac's toolbox and CD (`mac_sd_service`), PC-FX's CD
(`pcfx_sd_service`), N64's saves (`n64_process_save`). A Main that sends all of them through one sender needs no list by core; another
one must port the handlers first. Whole tracks differ in two ways:

- A read has the track's length, often no multiple of 4: rule 4.
- A write has the formula's 8,192 (or 13,568) bytes, of which the handler uses the first 7,936 (13,312). Drain it all.

## Main's side

These are the rules agreed for Main. **No released Main has them yet.**

1. **Bind once, in the hello.** Conditions: C_CAPS bits 13 and 4 are 1, C_RING[4] is `0x38341C00`, C_BIND bit 3 reads 0. A 1 is another
   run's bind: load the core again. Set H_SECTOR bit 3 after the hello's echo, before the first block command and the first mount notice.
   C_BIND bit 3 = 1 within 10 ms: the lane has every slot until the session ends. Otherwise clear the bit, wait 1 ms, read C_BIND
   bit 3 = 0, and serve the link. If C_CAPS bit 16 is 1 there is no link service: refuse the core and say what is missing.
2. **While bound,** send no block command (`0x16`, `0x17`, `0x18`), and do not unbind for a mount, an eject or a reset.
3. **Answer every DREQ:** DSEGs for a read, DTAKE for a write, DSKIP if there is no answer now. After a read error send the link's filler.
   A skipped slot asks again after up to 65,536 `clk_sys` (4.6 ms at 14.3 MHz; 1.6 ms seen in simulation at 32 MHz).
4. **Length of a read:** the bytes the link would send, which need not be the request's formula, rounded **up** to a multiple of 4 and filled
   with zeros. The core gets up to 3 more strobes (1 on a 16-bit core); a core that counts strobes needs a check first.
5. **Only the newest DREQ counts.** Look for a newer one before each DSEG. Another tag: the core changed or dropped the request, so
   leave the old answer where it is. **The same tag: a repeat** after a failed store, ignore it.
6. **Before a mount, an eject or a swap of a slot:** finish the slot's open transfer (rule 9 says when it is over), and answer its new
   requests with DSKIP until the notice is out and the new image can be read. The lane does not check this: a notice in a read gives the core a
   mixed answer, and one in a write lets old data reach the new image. Other slots need not wait.
7. **Ring 4.** Store the words, a write barrier, then H_IDX[4] = head + length + 1 (modulo 2^16). Use aligned stores of 4, 8 or 16 bytes:
   the mapping is Device memory. **Check the room before each record:** 8,192 - ((head - C_IDX[4]) & 0xFFFF). An answer nobody
   wants may still lie there, and two answers of 16 KB (4,105 words each) do not fit. Send 128 words at once, then segments of up to 512.
8. **Writes.** After **every** segment copy its words out, then store H_IDX[3] past that record; a segment of length 0 needs only the
   store. The store past `last` releases the core; make no file access before it. **Never wait for `last` with the tail held back:** the EVT
   ring holds 15 full segments, so a write above 7,680 bytes would stop for good and block every EVT record. Check the total
   against the formula; if it differs, log and discard.
   **A core may drop a write before the lane has read DTAKE.** Then neither a DWSEG nor a new DREQ need come. So: once C_IDX[4] has passed the
   DTAKE and 10 ms bring no DWSEG, the write is off.
9. **When a transfer is over for the core** (`sd_ack` low), which Main needs for rule 6:
   a read, when C_IDX[4] has reached the head, plus 100 `clk_sys`. That is later than the last store: 16 KB play for up to 2 ms at 32 MHz.
   A write, 100 us after the last tail store (a poll of up to 41 us and 32 clocks; 9 to 38 us in simulation).
10. **Resets.** A reset by a status bit does not touch the lane: the transfer goes to its end. The core reset by the GPO word drops RUN and the I/O
    view, and so ends the session: finish the open transfer first, and say hello again after it.
11. **The session is lost** when the hello's echo is gone, C_STATE bit 11 or 12 is 1, or 100 ms pass without a step in an open transfer (see
    "Times"). Then load the core again, or, if it has the link's block commands, serve the cut request there with one `GET_SDSTAT` round before any
    mount. The same for a Main that has just started and finds a core running.

| state | event | action | next |
|---|---|---|---|
| **Idle** | DREQ, read | get the data, then the first DSEG | **Reading** |
| Idle | DREQ, write | DTAKE | **Writing** |
| Idle | DREQ, no image, or the slot is shut for a mount | DSKIP | Idle |
| **Reading** | room on ring 4, the tag still the newest | the next DSEG, `last` on the final one | Idle after `last` |
| Reading, Writing | DREQ with the same tag | ignore | the same |
| Reading, Writing | DREQ with another tag | leave the answer, discard the partial write | by the new request |
| Writing | DWSEG, no `last` | copy, store the tail | Writing |
| Writing | DWSEG with `last` | copy, store the tail, check the length, then the file | Idle |
| Writing | DTAKE read, 10 ms without a DWSEG | the core dropped the write | Idle |
| any | rule 11 | forget the tags | session over |

An older Main never sets H_SECTOR bit 3, so the link serves. A newer Main on an older core finds C_CAPS bit 13 at 0 and does the same.

## What changed against the first design

- One empty drive would have blocked all the others for good: DSKIP, and rule 3.
- Binding and unbinding around every mount is gone: the bind stands for the session, and DSKIP keeps a slot quiet.
- A write whose LBA settles late was a known hole: DTAKE makes a write wait and cancel as a read does.
- The commit mark is gone. An unanswered link request would have held it up and the bind would never have happened.
- The lane sits in `hps_io`, as first planned. A wrapper around it was tried and dropped: it moved every register of `hps_io` one level
  down, and constraints such as Jaguar's `hps_io|status[85]` or CoCo3's `hps_io|img_mounted[n]` would have matched nothing.
- The BIND records, C_CAPS bit 10 and the C_K words are not needed.
- GAP 2 is not offered: it leaves no clock of address and data on both sides of the strobe.
- A cut transfer counts as rest for the hello; otherwise a restarted Main would never get its echo.
