# Main's DDR regions for Minimig on the DE25 (agreed input, 2026-12-20)

From Main's maintainer, checked against Main's legacy code. The DE25 physical addresses are derived from the board's
aperture rows, not yet pinned by a test, and the DE25 memory attributes are unmeasured.

## Address mapping

The DE25 FPGA DDR aperture is physical 0xA000_0000..0xBFFF_FFFF (512 MiB). The core sees it as 0x2000_0000..0x3FFF_FFFF,
so physical = core + 0x8000_0000. On the DE10, physical equals the core address (aperture at 0x2000_0000).

## What Main reads or writes for Minimig

| Region | Core address | Size | DE25 physical | Main's access |
|---|---|---|---|---|
| Share page (AmigaDOS host files) | 0x27FF_4000 | 0x2000 | 0xA7FF_4000 | Main polls word 0 and serves packets; flag at +0, data at +0x1000. Main holds it as an offset into the aperture: if the port moves it, Main changes one row (tell Main the new offset). |
| A2065 NIC mailbox | DE10: physical 0x1FF0_0000, 64 KiB, below the aperture, via f2sdram2 at Avalon 0x03FE0000 | 64 KiB | not sourced on the DE25 | Main leaves the card off on the DE25. To ship networking, pick a home in HPS DDR and Main adds the row. Layout: RAM +0..0x7FFF, slots +0x8008..+0x8028, command ring +0x8800 (256 x 8 bytes). |

Not in DDR, so the core chooses where to keep them:
- Kickstart, extended ROM, HRTmon and the boot screen arrive over the SPI/GPO link as UIO_MM2_WR (0xF0) frames: a 4-byte
  68k address, then 512-byte blocks (kickstart 0xF80000/0xFC0000, ext 0xE00000, HRTmon 0xA10000, boot screen 0x080000).
- CD32/CDTV sectors, subcode, CDDA and NVRAM go over the link's 16-bit ext-block addresses (Akiko 0xF400..0xF5xx, CDDA
  0xF200, CDTV 0xF800..0xF8C0). CD support in the new Main is inert for now.
- RTG: Main has no RTG code; only option bits. Screenshots read the scaler output, never the core's VRAM.
- Savestates: none for Minimig. Main maps a savestate window only if CONF_STR carries SS<base>:<size>.

## What Main reserves on the DE25 (the core must avoid)

| Region | Where | Note |
|---|---|---|
| mister-fb (Main's HD OSD scanout, 4 x 8 MiB) | physical 0xA000_0000, 32 MiB = core 0x2000_0000..0x21FF_FFFF | INSIDE the aperture at offset 0. Avoid. Check ddram_ctrl.v's chip RAM base: on the DE10, Minimig keeps buffers there. |
| ascal scaler output (3 x 8 MiB) | physical 0x9E00_0000, 24 MiB | below the aperture; unreachable by the core |
| OCRAM mailbox | OCRAM offset 0x0, 0xF000 | not DDR; never past 0x7DFFF (BL31 uses 0x7EFF0..0x7EFFF) |
| LW bridge | physical 0x2000_0000, 2 MiB | not DDR |
| Clean-HDMI frame copy | core 0x3100_0000 (physical 0xB100_0000) | Main does not touch it on the DE25; framework-owned if the shell uses it |

## Chip, fast and RTG RAM

Main never reads or writes chip, fast or RTG RAM from the HPS (no debugger, savestate or RTG readback). They can go to
DDRAM2, SDRAM or M20K. The only HPS-reachable DDR Minimig needs is the share page, plus the A2065 page if networking ships.

Before the first fit, the final layout goes back to Main's maintainer for a check against Main's rows.
