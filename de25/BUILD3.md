# Build 3 contract (frozen 2026-12-21)

Build 3 moves the floppy's track reads onto OCRAM ring 1 and its poll, its standing word and IDE's request word onto
the WORDS block. Main is coding against this page. Values taken from Main's design note (§5.9, §5.10, §6.6.2,
§6.6.3, §6.6.6, Q6, Q7) are marked "Main"; values the note left to the core are marked **core-frozen 2026-12-21**.
Build 2 ships the WORDS block with the four STAGE roles; build 3 adds the four disk roles below and the track
opcode, and declares the disk roles only in an image that decodes the opcode.

## 1. The WORDS block (Main, as Main coded it)

- Directory entry kind **6** (Words), VERSION major **2** (`0x0002_0000`), no LINE, no CAUSE, no enable link.
- The block is **0x100 bytes**; the entry's SIZE declares exactly that.
- Block word 0 = role count (at most 31). Then two words per role, role i at block bytes `4 + 8i` and `8 + 8i`:
  - descriptor = `use[15:0] | protocol[23:16] | dir[24] | 0[31:25]`; dir 0 = read, 1 = write;
  - the role's word as a byte offset inside the block: 4-aligned, past the table, below 0x100.
- Reads have no side effect. A write role is a full-word posted store; a store to any other offset is dropped.
- Main refuses the whole table on a known role with a bad offset, a role named twice, or a count the block cannot
  hold; it ignores unknown uses and protocols, and reserved bits.

**Core-frozen 2026-12-21, the framework's layout:** role i's word is at block byte `0x80 + 4i`, so a block holds
at most 15 roles (the table then ends at 0x7C). The roles are listed in the core's own order and a later build
only appends, so an offset never moves between builds.

### Use ids (Main)

| use | id | dir |
|---|---|---|
| DiskRequest | 1 | read |
| DiskFifo | 2 | read |
| DiskStanding | 3 | write |
| StageDoorbell | 4 | write |
| StageDone | 5 | read |
| StageBase | 6 | read (the extent's core base) |
| StageSize | 7 | read (the extent's bytes) |

### Protocol ids

0 = None (every STAGE role). **AmigaFloppy = 3, Ide = 4**: Main's design note keys the disk roles by `DiskProtocol`
but gives no numbers; these are the label values of Main's `DiskProtocol` (None 0, Acsi 1, IsaBus 2, AmigaFloppy 3,
Ide 4), frozen as wire values (**core-frozen 2026-12-21**).

## 2. Minimig's role table

| i | offset | descriptor | role | build |
|---|---|---|---|---|
| 0 | 0x80 | `0x0100_0004` | {StageDoorbell, None}, write | 2 |
| 1 | 0x84 | `0x0000_0005` | {StageDone, None}, read | 2 |
| 2 | 0x88 | `0x0000_0006` | {StageBase, None}, read: `0x27C0_0000` | 2 |
| 3 | 0x8C | `0x0000_0007` | {StageSize, None}, read: `0x0030_0000` | 2 |
| 4 | 0x90 | `0x0003_0001` | {DiskRequest, AmigaFloppy}, read | 3 |
| 5 | 0x94 | `0x0003_0002` | {DiskFifo, AmigaFloppy}, read | 3 |
| 6 | 0x98 | `0x0103_0003` | {DiskStanding, AmigaFloppy}, write | 3 |
| 7 | 0x9C | `0x0004_0001` | {DiskRequest, Ide}, read | 3 |

Build 2's count is 4; build 3's is 8.

## 3. Floppy status on WORDS

The select-1 beat's three replies, as `paula_floppy` forms them (`rtl/paula_floppy.v`, the transmit mux), each a
registered mirror of the value the link would answer at that moment:

- **{DiskRequest, AmigaFloppy}** = `{sync[31:16], status[15:0]}` (Main): reply 1 high, reply 0 low. `status` =
  `{drive sel[15:14], drives[13:12], 1[11], zero_active[10], write request[9], read request[8], track[7:0]}`,
  `track` = `{cylinder[7:1], head[0]}`, `sync` = DSKSYNC. Main's masks hold: read bit `0x0100`, write bit `0x0200`,
  read tag `0x01FF`, write tag `0x02FF`.
- **{DiskFifo, AmigaFloppy}** = `{16'd0, reply 2}`: with a read request `{dmaen, dsklen[14:0]}`; else with a write
  request `{dmaen & dsklen[14], 3'b000, FIFO count[11:0]}`; else 0 (Main's "count" reply).
- **{DiskStanding, AmigaFloppy}** write: **core-frozen 2026-12-21**. The stored word's `[15:0]` is the link's
  standing word. A store does what the link's poll transaction does: when `[15:12]` = `0001` it sets
  `{flux mode[11:8], writable[7:4], present[3:0]}`, and every store is also the poll's DMA start (below).

**The one side effect the link's poll has (found in the RTL; Main's design note says the poll has none).**
`paula_floppy`'s DMA leaves IDLE only on a host transaction: the second strobe of a select-1 transaction whose first
word has `[15:13]` = `000` (`cmd_fdd && stb7 && cmd_cnt == 1`), with DSKLEN armed. The read request bit therefore
rises only at the host's next poll after the Amiga arms DSKLEN. WORDS reads must stay free of side effects, so the
trigger moves to the write role: **every DiskStanding store counts as that poll**. Main must store DiskStanding
**once every poll round**, not only when the word changes (the design note's "two loads and one posted store" a
round). A Main that never stores it never sees a read request. Older Mains keep the link's poll and its trigger.

## 4. IDE status on WORDS

- **{DiskRequest, Ide}** = `{16'd0, the 0x63 answer}` (Main), exactly the first reply word of `0x63` (`hps_ext.v`):
  `{akiko_rst_cnt[15:14], cdtv_card_dirty[13], cdtv_nvr_dirty[12], akiko_req[11], akiko_sec_req[10],
  akiko_rx_busy[9], cdda_req[8], akiko_nvr_dirty[7], cdtv_req[6], ide_req[5:0]}`. Bits 0-5 = the IDE request,
  bit 8 = the CDDA request (Main). Checked: the `0x63` reply has no read side effect (the dirty flags clear only on
  their own NVRAM and card reads, `ide_req` only by the transfer). The task file (`0x62`) stays on the link.

## 5. The track opcode (ring 1, select 0, write-only)

**Core-frozen 2026-12-21:**
- **Opcode `0x0064`** (`UIO_FLOPPY_TRACK`): free in `hps_io`, in Main's `UioOp` table and in `hps_ext`'s ranges.
- Record: `{kind 0x30, sel 0}`; ring words as every UIO record (two link words each, low half first).
  Link word 0 = `0x0064`; link word 1 = **the tag**, the DiskRequest low half Main checked before publishing
  (`status` above: drive, request bits and track); link words 2.. = the act's MFM data words, 1 to 256 of them.
  Length = 2 + N link words; `odd` as every record.
- The core compares the tag with the live status under `0x01FF` (read bit and track, Main's `kFloppyReadTag`).
  On a mismatch it drops the record's data words, as Main's own check drops the act. This closes the record-play
  window too; the drive bits `[15:14]` are carried but not compared.
- Each data word goes to `paula_floppy` exactly as a select-1 data word: the same `rx_data` path, the DSKSYNC match,
  `trackrdok` and `~lenzero`. With no read request active it is discarded. Unlike a select-1 data word it **never
  pops the FIFO**: a word that arrives while a write request stands is discarded, never treated as capture.
- Pacing per Main's §5.4 (F4): the sink raises `IO_WAIT` within GAP − 3 cycles of each strobe and holds it while
  `paula_floppy` takes the word (two `clk7_en` periods, about 8 `clk_sys` cycles).
- Completion: none on the record. PLAYED (C_IDX[1]) means every data word has reached `paula_floppy`, so a WORDS read
  after it sees the FIFO count and request that the words produced. **Framework duty for build 3:** the WORDS
  mirrors refresh every role in a bounded sweep (`N` × the crossing's handshake, under 1 µs at 15 roles). The ring's
  C_IDX[1] store waits one full sweep after the record's select drops, so "a WORDS read reflects every played
  record" holds by construction.
- A short record at RUN's fall is tolerated: the select drops and the sink stops, as with a short select-1 run.
- The select-1 arm stays built: older Mains, the write path (capture) and DSKLEN's start for them.

## 6. Stays on the link

Floppy write capture, the IDE task file (`0x62`) and `0x61` set_regs (ring 1 under L5), core-to-host sectors,
reset/halt/release/config frames, the RTC, CD32/CDTV status and crop. As build 2.

## 7. STAGE (build 2, for reference)

- Extent: core `0x27C0_0000`, `0x0030_0000` bytes (StageBase, StageSize).
- Table at the extent's head: header `{"STG1" = 0x3147_5453, seq, count, 0}`, then `count` entries
  `{dest, src offset, len, 0}`, little-endian 32-bit words (Main). Header written last; DOORBELL = seq.
- **DONE = `{seq[23:0] in [31:8], status[7:0]}`** (**core-frozen 2026-12-21**): status 0 Busy, 1 Done, 2 BadTable,
  3 BadRange, 4 Refused (the order of Main's `StageStatus`). DONE's seq is DOORBELL's low 24 bits, so Main compares
  its seq mod 2^24. DONE reads `{0, Busy}` from reset, and a DOORBELL while Busy is ignored.
- Details of the checks: de25/BUILD2.md.
