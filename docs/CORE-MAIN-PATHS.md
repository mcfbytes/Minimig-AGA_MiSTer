# How a core and Main talk: the link, the LW bridge and OCRAM

A plain-language guide for core authors and for people who write or read Main. It says which paths exist, how both
sides find out what the other can do, and what happens when one of them cannot. Register maps and exact rules are in
[LW_BRIDGE.md](LW_BRIDGE.md) and [OCRAM_MAILBOX.md](OCRAM_MAILBOX.md); where this page and they differ, they are right.

**In one minute**

- Every core has **the link**: the path MiSTer has always used. It always works, and it is slow for bulk data.
- A core may add **the LW bridge** (good for controllers) and **OCRAM** (good for disc data and menu rows).
- The core says what it has. Main looks at every core load. There is no setting to make.
- **If either side lacks a path, both use the link.** A core built with the extra paths still runs with a Main that has
  never heard of them, and such a core needs no second build. The exceptions are in
  ["When a core cannot fall back"](#when-a-core-cannot-fall-back).

## The three paths

| | the link | the LW bridge | OCRAM |
|---|---|---|---|
| also called | "SPI", `HPS_BUS`, GPO/GPI | lightweight bridge, "the window" | the mailbox |
| in a picture | handing over one card at a time and waiting for a nod | a row of pigeonholes in the core that Main can reach | a shared table: Main puts a parcel down, the core fetches it |
| who moves the data | Main's CPU, one word at a time | Main's CPU, 32 bits a store | the core, by itself |
| best for | commands, setup, everything small | controllers, status | disc sectors, memory cards, menu rows, downloads |
| cost in the core | none, it is always there | logic, and block memory for some parts | logic, no block memory |
| macro | - | `MISTER_LW` and its tiers | `MISTER_OCRAM` and its tiers |

"SPI" is a historical name: the link is two registers, not a serial bus.

**Why bulk data should leave the link.** The CPU moves every word itself and can do nothing else on that path
meanwhile. On the DE25-Nano the core must also confirm each word before the next one; on the DE10-Nano, Main may send
block data without waiting. Measured on a DE25-Nano: a core that asks for 14,688 bytes of disc data at once kept the
link busy for 31 ms, about two video frames. Controller input that shares the link waits that long.

## What to use for what

A good default for a new or ported core:

| data | path | tier |
|---|---|---|
| disc sectors (read only) | OCRAM | `MISTER_OCRAM_SECTOR_SLOT` |
| memory cards and other save images | OCRAM | `MISTER_OCRAM_MOUNT0_SLOT`, `MISTER_OCRAM_MOUNT1_SLOT` |
| games, BIOS and other files loaded at the start | OCRAM | `MISTER_OCRAM_FIO` |
| hard disks, floppy disks | the link; in Minimig also OCRAM | `MISTER_OCRAM_FIO` with `MISTER_OCRAM_UIO`, see below |
| controllers | the LW bridge | `MISTER_LW_PAD` |
| menu rows | OCRAM, or the LW bridge | `MISTER_OCRAM_OSD` or, on the DE10-Nano, `MISTER_LW_OSD` |
| "something happened" notices | an interrupt, where the core has room | `MISTER_OCRAM_EVT` or, on the DE10-Nano, `MISTER_LW_EVT` |
| everything else | the link | - |

Leave the default when there is a reason, such as no room in the FPGA, and write the reason down with the core.

Before you choose:

- **Every LW tier needs `MISTER_LW`, and every OCRAM tier needs `MISTER_OCRAM`.** The OCRAM tiers for slots and events
  need `MISTER_LW` as well.
- **Main must know the format of a core's disc** before it uses the disc tier. At present it knows only the PSX's. For
  any other core the disc stays on the link. The two mount slots and `MISTER_OCRAM_EVT` are used only together with the
  disc tier, so they wait for it too.
- **Whole link messages can travel through OCRAM's download channel.** With `MISTER_OCRAM_UIO` that covers more than
  files: Minimig gets its hard disk and CD32 disc data this way. Main must know it for the core; it does for Minimig.
- **`MISTER_OCRAM_DISK` is not ready.** It is meant to carry every slot. It has been simulated, and built for the
  DE25-Nano with the Template and with PC-FX; it has never run on a board, and no released Main serves it. A trial build
  for the DE10-Nano was too slow for its clock. [DE25-DISK.md](DE25-DISK.md) has the recipe for a core.
- Several other tiers are young. The reference pages say what is still untested.

## How Main finds out

Main does this after every core load and remembers nothing from the core before.

```mermaid
flowchart TD
    A[Core loaded: the link works] --> B{GPI bit 26 set?}
    B -- no --> F{AXI: ... :LW in CONF_STR<br/>and GPI bit 25 set?}
    B -- yes --> C[Handshake in OCRAM]
    C -- no answer --> F
    C -- answer --> D[Read the capability list:<br/>use OCRAM for what it names]
    D --> F
    F -- no --> H[Everything else stays on the link]
    F -- yes --> G[Read the window's directory:<br/>use LW for what it names]
    G --> H
```

### OCRAM: a bit, a handshake, a list

1. **A bit says "I have it".** The core sets GPI bit 26. Existing cores leave it 0, and then Main touches nothing.
2. **A handshake proves it is alive.** OCRAM is ordinary memory in the HPS and still holds what the last core wrote, so
   its contents prove nothing. Main clears the control page and starts the core's side (the run bit). The core answers
   "ready". Main writes a number it has just made up, and the core must write the same number back. If an answer does
   not come within a short time, Main does not use OCRAM for this core.
3. **A list says what it can do.** Before it writes the number back, the core writes its capabilities (`C_CAPS`) and
   the size and place of each channel: menu rows, disc slot, mount slots, downloads, events.
4. **Main asks for each function it wants, and the core confirms.** Until the core confirms (`C_BIND`), the link still
   serves that function.

### The LW bridge: a line of text, a bit, a directory

Reading an address in the core that nobody answers **freezes the whole board**. So Main never tries addresses out:

1. **`CONF_STR` names the window:** `AXI:40000:80000:LW`, its offset and its size.
2. **GPI bit 25 says the guard is there:** the part of the core that answers every address, used or not. Main also
   checks that no older access is stuck (bit 24; on the DE25-Nano this bit covers only writes).
3. **The window starts with a directory:** a magic word, a version, and one entry for each block that was built, such as
   controllers, events or menu rows.
4. **Main switches the window on.** Before that, the core ignores what is written there.

### What is different on the DE25-Nano

The order of the steps, the handshake and the fallback are the same. These things differ:

- **The link itself runs over the LW bridge there,** so the guard is always built and bit 25 is always 1. The framework
  needs `MISTER_LW` on this board.
- **Of the LW tiers, Main uses only two there** at present: `MISTER_LW_PAD`, for controllers (and for keys and mouse,
  if the core has `MISTER_LW_KBM`), and `MISTER_LW_WORDS`, a few registers that a core defines for itself. Menu rows,
  blocks and events do not use LW there, even if the core has those tiers. They use OCRAM or the link.
- **It needs a Main made for the board.** On the DE10-Nano, "a Main that knows only the link" includes the stock MiSTer
  Main. The stock Main cannot run on the DE25-Nano: it is a 32-bit program, the Linux system made for that board runs
  only 64-bit programs, and the registers it uses for the link do not exist on that chip.

Details are on the `de25-framework` branch, in `docs/DE25.md`.

### Interrupts or polling

On the link, Main has to keep asking "anything new?". With an events tier that Main uses, the core raises an interrupt
line instead, and Main looks only then. Which line belongs to which block is in the directory or in the OCRAM
channel's description. Otherwise Main asks again and again (it polls), as it always has.

## What happens in each combination

The choice is made **for each function**, not for the whole core. Controllers can use LW while the disc uses the link.

| the core has | Main knows | result |
|---|---|---|
| only the link | anything | the link, as always |
| LW and OCRAM | only the link | the link, as always. The core sees the same signals and does not notice |
| LW and OCRAM | both | each function on the path that both support |
| OCRAM for one disc slot | OCRAM and this core's disc format | that slot on OCRAM, the other slots on the link |
| OCRAM, but the handshake fails | OCRAM | LW if the core has it, otherwise the link |
| a tier that is newer than Main | an older version | Main does not ask for it; that function stays on the link |

Two rules keep this simple:

- **The core's own logic does not change.** Controllers arrive in `joystick_0`, blocks arrive with `sd_ack` and
  `sd_buff_wr`, whatever path they took. That is why one build serves both kinds of Main.
- **The choice is made once, when the core starts.** A Main should not move a function to another path in the middle of
  a game.

Which path wins when both are possible is Main's decision, not the core's.

## When a core cannot fall back

By default the link keeps all its functions, whatever else is built. Only these macros take something away, to save a
little logic:

| macro | missing with a Main that knows only the link |
|---|---|
| `MISTER_DISABLE_SPI_PAD` | controllers: buttons, sticks, paddles, spinners |
| `MISTER_DISABLE_SPI_KBM` | keyboard, mouse, analog triggers |
| `MISTER_DISABLE_SPI_BLK` | every slot: discs, disks, and saves kept in a slot, such as memory cards |
| `MISTER_DISABLE_SPI_OSD` | the menu's contents, and message boxes |
| `MISTER_DISABLE_SPI_EVT` | what the core tells Main: changed options, messages, "fetch my save now", rumble |

With `MISTER_DISABLE_SPI_BLK`, a save slot is always lost to such a Main: the macro removes the link's commands for all
slots at once. A save that Main fetches from the core as a file is not in a slot, so this macro does not touch it. The
core's request to fetch it is one of the notices that `MISTER_DISABLE_SPI_EVT` removes.

The build stops if a macro removes something that no other path in the core can carry. That proves only that the core
has the other path, not that Main uses it.

These macros are for tests and for cores that do not fit otherwise. **Do not use them in a core you publish** unless its
page says clearly which Main it needs. A core built with one of them declares it, so that Main can tell.

An example is the PSX for the DE25-Nano, release `de25-psx-20261225`. It is built with `MISTER_DISABLE_SPI_PAD`,
`MISTER_DISABLE_SPI_OSD` and `MISTER_DISABLE_SPI_BLK`. So it needs a Main that uses LW for controllers, and OCRAM for
menu rows, the disc and both memory cards.

Falling back is also no help where the link is too slow for the core. If a core needs OCRAM to keep up, say so too.

## Checklist for core authors

1. Get the core working on the link alone. That is the fallback, so it has to be good.
2. Add the macros in the `.qsf`. Most of them are in `Template.qsf`, commented out. For the DE25-Nano, copy them from
   there to the core's DE25 `.qsf`; `Template_DE25.qsf` already sets `MISTER_LW` and `MISTER_LW_PAD`. A combination
   that cannot work stops the build with a name that says why, for example `ocram_tier_needs_MISTER_OCRAM`.
3. Add the ports and muxes that the reference page lists for the tier.
4. Test the same `.rbf` **twice**: with a Main that uses the new paths, and with one that knows only the link. (On the
   DE25-Nano there is no stock Main for the second test; build the core without the extra tiers instead.) Try
   controllers, menu, loading, saving and a disc change each time.
5. Write down which slots use which path, and why if it is not the default.

## If something does not work

| what you see | look at |
|---|---|
| OCRAM is never used | GPI bit 26 (is `MISTER_OCRAM` in the `.qsf`?); then whether this Main supports OCRAM at all |
| the handshake gets no answer | whether the core's clocks run; whether the control page was cleared before the run bit rose |
| LW is never used | the `AXI:...:LW` part of `CONF_STR`; GPI bit 25 |
| one disc slot stays on the link | whether that slot is the one named in the macro; whether Main knows this core's disc format |
| the board freezes | an LW access to a core without the guard, or during a core load: "Discovery and safety" in [LW_BRIDGE.md](LW_BRIDGE.md) |
| on the DE25-Nano, an LW tier is built but not used | Main uses only controllers and `MISTER_LW_WORDS` there |
| works with one Main only | a `MISTER_DISABLE_SPI_*` macro |

## Words

- **HPS**: the ARM processor side of the chip, where Linux and Main run. **FPGA** or **fabric**: the side with the core.
- **GPO, GPI**: two registers between them, one for each direction. The link is built from them.
- **CONF_STR**: the text in which a core describes its menu and its abilities.
- **Slot**: one mounted image, such as a disc, a hard disk or a save file.
- **Block**: a piece of an image, such as 512 bytes. A core asks for its images block by block.
- **Stock Main**: the Main that the MiSTer project publishes. It knows only the link.
- **Tier**: one optional function of a path, switched on by its macro.
