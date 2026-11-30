title: 65816X: the PPU manual
accent: PPU
lang: en
mark: 65816X PPU
kicker: Video manual
subtitle: The video part of 65816X: timing, memories, registers, and pictures.
footer: 65816X PPU manual

::: readme
**What this is.** The manual of the video part (PPU) of 65816X, an enhanced SNES written in Verilog.

**How to read it.** The column "Today" says what the design does now. "Works" means that tests in the simulator pass. "Stored" means that the register keeps its value and has no effect yet. Nothing was tried on a real board or compared with a real console.

**Sources.** The bit meanings come from public documentation, mainly the SNESdev wiki. The behaviour comes from the sources of this repository.
:::

# What works today

| Function | Today |
|---|---|
| Line and frame timing, NTSC and PAL | works |
| All registers `$2100-$213F`, with their latches | works |
| Video memory, colour memory, sprite memory | works |
| Counter latch, product `$2134-$2136` | works |
| Picture: backdrop colour, brightness, black screen | works |
| Backgrounds, modes 0 to 6 | works |
| Scroll for each column, direct colour | works |
| 512 pixels in a line, modes 5 and 6 | works |
| Sprites, with their limits and flags | works |
| Mode 7 picture, with its second layer | works |
| Windows and colour math | works |
| Mosaic, backgrounds | works |
| Overscan, interlace, 512 pixels in the other modes | works in the simulator |
| Video output, 640 x 480 picture | works in the simulator |
| Signals of the HDMI connector (DVI) | work in the simulator |
| Picture seen on a screen | **[to be developed]** |
| Enhanced 3D video (PPU+) | **[to be developed]** |

## Specifications

| Item | Value |
|---|---|
| Picture | 256 x 224 pixels; 512 pixels in a line in modes 5 and 6; 239 lines with overscan |
| Colours | 256 colours from 32,768 (15 bits); direct colour for one layer of modes 3 and 4 |
| Video memory | 64 KB, as 32,768 words |
| Colour memory | 256 words of 15 bits |
| Sprite memory | 544 bytes: 512 and 32 |
| Sprites | 128; up to 32 in a line and 34 tiles in a line |
| Backgrounds | up to 4 layers |

# Timing

The video part counts master clocks with the enable `mce`. In the simulation, one FPGA clock is one master clock. On the board, an accumulator makes the pulses of `mce` from the 25 MHz clock.

| Item | NTSC | PAL |
|---|---|---|
| Master clocks in a dot | 4; dots 323 and 327 take 6 | the same |
| Dots in a line | 340 | 340 |
| Master clocks in a line | 1364 | 1364 |
| Lines in a frame | 262 | 312 |
| Visible lines | 1 to 224, or 239 with overscan | the same |
| Visible dots | 22 to 277 | 22 to 277 |
| Vertical blank | from line 225, or 240 with overscan | the same |
| Horizontal blank | dot 274 to the end of dot 0 | the same |

- With interlace, the first field has one line more.
- NTSC without interlace: line 240 of the second field has 1360 master clocks.
- PAL with interlace: line 311 of the second field has 1368 master clocks and 341 dots.
- `$2133` selects interlace and overscan.
- The system uses NTSC today.

# Memories

The processor reaches the three memories only through registers.

| Memory | Write | Read | Address | Safe time to write |
|---|---|---|---|---|
| Video (VRAM) | `$2118-$2119` | `$2139-$213A` | `$2115-$2117` | blank period |
| Colour (CGRAM) | `$2122` | `$213B` | `$2121` | blank period, horizontal blank |
| Sprite (OAM) | `$2104` | `$2138` | `$2102-$2103` | blank period |

A blank period is the black screen (`$2100` bit 7) or the vertical blank. After reset the screen is black.

| Outside a blank period | The design | The real chip |
|---|---|---|
| Write to the video memory | lost; the address advances | the same |
| Read of the video memory | the buffer keeps its value | the value is not usable |
| Write to the sprite memory | lost; the address advances | goes to another address |
| Write to the colour memory | accepted | goes to another address |

## Colour memory

A colour has 15 bits: blue in bits 14-10, green in bits 9-5, red in bits 4-0. Write the low byte, then the high byte.

::: copy
        SEP #$20            ; 8-bit accumulator
        LDA #$00
        STA $2121           ; colour number 0
        LDA #$1F
        STA $2122           ; low byte
        LDA #$02
        STA $2122           ; high byte: colour $021F, orange
:::

Read a colour back in the same way. Bit 7 of the second byte is not part of the colour.

::: copy
        LDA #$00
        STA $2121           ; colour number 0
        LDA $213B
        STA $0010           ; low byte: $1F
        LDA $213B
        AND #$7F
        STA $0011           ; high byte: $02
:::

## Video memory

The address counts words. Write the two bytes of each word.

::: copy
        LDA #$80
        STA $2115           ; step 1 after the high byte
        LDA #$00
        STA $2116
        LDA #$10
        STA $2117           ; word address $1000
        LDA #$34
        STA $2118
        LDA #$12
        STA $2119           ; word $1234
        LDA #$78
        STA $2118
        LDA #$56
        STA $2119           ; word $5678
:::

A read gives the content of a buffer. After a new address, the first pair of reads and the second pair give the same word. Thus discard the first pair.

::: copy
        LDA #$00
        STA $2116
        LDA #$10
        STA $2117           ; address $1000 again
        LDA $2139
        LDA $213A           ; the first pair: discard it
        LDA $2139
        STA $0012           ; $34
        LDA $213A
        STA $0013           ; $12
        LDA $2139
        STA $0014           ; $78
        LDA $213A
        STA $0015           ; $56
:::

## Sprite memory

The first 512 bytes take one word at a time: the second byte stores both. The last 32 bytes take one byte at a time.

::: copy
        LDA #$00
        STA $2102
        STA $2103           ; sprite memory address 0
        LDA #$40
        STA $2104           ; X
        LDA #$50
        STA $2104           ; Y: the two bytes are stored now
        LDA #$02
        STA $2104           ; tile
        LDA #$30
        STA $2104           ; attributes: stored now
:::

::: copy
        LDA #$00
        STA $2102
        STA $2103
        LDA $2138
        STA $0016           ; $40
        LDA $2138
        STA $0017           ; $50
        LDA $2138
        STA $0018           ; $02
        LDA $2138
        STA $0019           ; $30
:::

# Registers

| Address | Name | Use | Today |
|---|---|---|---|
| `$2100` | INIDISP | screen and brightness | works |
| `$2101` | OBJSEL | sprite size and tiles | works |
| `$2102-$2103` | OAMADD | sprite memory address | works |
| `$2104` | OAMDATA | sprite memory write | works |
| `$2105` | BGMODE | background mode | works |
| `$2106` | MOSAIC | mosaic | works |
| `$2107-$210A` | BG1SC-BG4SC | background maps | works |
| `$210B-$210C` | BG12NBA, BG34NBA | background tiles | works |
| `$210D-$2114` | BGnHOFS, BGnVOFS | scroll | works |
| `$2115` | VMAIN | video memory step | works |
| `$2116-$2117` | VMADD | video memory address | works |
| `$2118-$2119` | VMDATA | video memory write | works |
| `$211A` | M7SEL | Mode 7 options | works |
| `$211B-$2120` | M7A-M7D, M7X, M7Y | Mode 7 matrix and centre | works |
| `$2121` | CGADD | colour number | works |
| `$2122` | CGDATA | colour write | works |
| `$2123-$2125` | W12SEL, W34SEL, WOBJSEL | window selection | works |
| `$2126-$2129` | WH0-WH3 | window edges | works |
| `$212A-$212B` | WBGLOG, WOBJLOG | window logic | works |
| `$212C-$212D` | TM, TS | main and sub screen | works |
| `$212E-$212F` | TMW, TSW | window masks | works |
| `$2130-$2132` | CGWSEL, CGADSUB, COLDATA | colour math | works |
| `$2133` | SETINI | screen settings | works; bit 7 is stored |
| `$2134-$2136` | MPY | product | works |
| `$2137` | SLHV | latch the counters | works |
| `$2138` | OAMDATAREAD | sprite memory read | works |
| `$2139-$213A` | VMDATAREAD | video memory read | works |
| `$213B` | CGDATAREAD | colour read | works |
| `$213C-$213D` | OPHCT, OPVCT | dot and line counters | works |
| `$213E-$213F` | STAT77, STAT78 | status | works |

"Two writes" means that the program writes the same address two times: first the low byte.

## Screen: $2100

| Bits | Meaning |
|---|---|
| 7 | 1: black screen, and the memories are free |
| 3-0 | brightness: 0 (dark) to 15 (full) |

::: copy
        LDA #$0F
        STA $2100           ; screen on, full brightness
:::

## Sprites: $2101-$2104

`$2101`:

| Bits | Meaning |
|---|---|
| 7-5 | size pair: 0 8x8 and 16x16; 1 8x8 and 32x32; 2 8x8 and 64x64; 3 16x16 and 32x32; 4 16x16 and 64x64; 5 32x32 and 64x64; 6 16x32 and 32x64; 7 16x32 and 32x32 (6 and 7 are not official) |
| 4-3 | place of the second tile block: (value + 1) x 4096 words after the first |
| 1-0 | first tile block: word address value x 8192 |

`$2102` and `$2103`:

| Bits | Meaning |
|---|---|
| `$2102` 7-0 | word address, low bits |
| `$2103` 0 | word address, bit 8: the 32-byte table |
| `$2103` 7 | 1: the sprite at the address gets the highest priority |

A write to one of the two registers loads the address again. The address also loads again at the start of the vertical blank, if the screen is not black.

## Background mode and mosaic: $2105-$2106

| Bits | Meaning |
|---|---|
| `$2105` 2-0 | mode 0 to 7 |
| `$2105` 3 | mode 1: layer 3 in front |
| `$2105` 7-4 | tile size of layers 4 to 1: 0 8x8, 1 16x16 |
| `$2106` 7-4 | mosaic block: value + 1 pixels |
| `$2106` 3-0 | mosaic on layers 4 to 1 |

| Mode | Bits per pixel of the layers | Scroll for each column |
|---|---|---|
| 0 | 2, 2, 2, 2 | no |
| 1 | 4, 4, 2 | no |
| 2 | 4, 4 | yes |
| 3 | 8, 4 | no |
| 4 | 8, 2 | yes |
| 5 | 4, 2; high resolution | no |
| 6 | 4; high resolution | yes |
| 7 | 8; one rotating layer | no |

A mosaic shows a layer in blocks. All pixels of a block show its upper left pixel. Sprites never have blocks. Windows and colour math act after the mosaic.

- Across, the blocks start at the left edge of the picture.
- Down, they start at the first line of the picture. During the picture, a new size starts new blocks at its line. The mosaic of a first layer does the same. Another change of the layer bits starts nothing.
- A write in the horizontal blank, after the picture of a line, also counts for that line.
- In modes 5 and 6, both pixels of a pair show the left pixel of the block. Thus the size 1 also has an effect.
- Change `$2106` in the horizontal blank or the vertical blank.

## Background maps, tiles, and scroll: $2107-$2114

| Bits | Meaning |
|---|---|
| `$2107-$210A` 7-2 | map address: value x 1024 words |
| `$2107-$210A` 1 | 1: two maps, one below the other |
| `$2107-$210A` 0 | 1: two maps, side by side |
| `$210B` 3-0 and 7-4 | tile address of layers 1 and 2: value x 4096 words |
| `$210C` 3-0 and 7-4 | tile address of layers 3 and 4 |

| Address | Content (two writes) |
|---|---|
| `$210D`, `$210E` | horizontal and vertical scroll of layer 1, 10 bits; also the Mode 7 scroll, 13 bits |
| `$210F`, `$2110` | scroll of layer 2 |
| `$2111`, `$2112` | scroll of layer 3 |
| `$2113`, `$2114` | scroll of layer 4 |

The scroll registers share two latches. Write the two bytes of a register one after the other.

## Video memory: $2115-$2119

| Bits | Meaning |
|---|---|
| `$2115` 7 | 0: the address advances after `$2118` or `$2139`; 1: after `$2119` or `$213A` |
| `$2115` 3-2 | address remap: 0 none; 1, 2, 3 rotate the low 8, 9, or 10 bits left by 3 |
| `$2115` 1-0 | step: 0 1 word; 1 32 words; 2 and 3 128 words |
| `$2116-$2117` | word address; bit 15 has no effect; a write also loads the read buffer |
| `$2118-$2119` | low and high byte of the word |

The remap helps to write tiles of 2, 4, or 8 bits per pixel as pictures.

## Mode 7 and the product: $211A-$2120, $2134-$2136

Mode 7 draws one layer from a field of 1024 x 1024 pixels. The field has a map of 128 x 128 tile numbers and 256 tiles of 8 x 8 pixels. The map is in the low bytes of the video words 0 to 16383. The tiles are in the high bytes of the same words, with 8 bits for each pixel.

For the screen pixel x of line y, the video part computes one position in the field. HOFS and VOFS are the two writes of `$210D` and `$210E`. X0 and Y0 are the centre.

| Value | Formula |
|---|---|
| o and v | HOFS - X0 and VOFS - Y0, each one cut to 10 bits with its sign |
| x and y | the screen position; 255 - value with a mirror of `$211A` |
| field across | (A x o + B x v + B x y + A x x) / 256 + X0 |
| field down | (C x o + D x v + D x y + C x x) / 256 + Y0 |

- The chip drops the low 6 bits of each product with o, v, or y.
- Colour number 0 is transparent. With bit 0 of `$2130`, the pixel value is the colour: bits BBGGGRRR.
- With bit 6 of `$2133`, layer 2 shows the same pixel. Bit 7 is its priority, and bits 6-0 are its colour.
- Bit 0 of `$2106` gives layer 1 its mosaic. For layer 2, bit 1 acts across and bit 0 acts down.
- Change the Mode 7 registers in the horizontal blank or the vertical blank.

| Bits | Meaning |
|---|---|
| `$211A` 7 | 1: do not repeat the map |
| `$211A` 6 | outside the map: 0 transparent, 1 tile 0 |
| `$211A` 1 and 0 | mirror up-down and left-right |
| `$211B-$211E` | matrix A, B, C, D: signed, 8 bits after the point; two writes |
| `$211F-$2120` | centre X and Y: signed 13 bits; two writes |

`$2134-$2136` give the signed 24-bit product of A (16 bits) and the last byte written to `$211C` (8 bits). A program can use it as a fast multiplier.

::: copy
        LDA #$23
        STA $211B           ; M7A, low byte
        LDA #$01
        STA $211B           ; M7A = $0123 (291)
        LDA #$FE
        STA $211C           ; M7B = -2
        LDA $2134
        STA $001A           ; $BA
        LDA $2135
        STA $001B           ; $FD
        LDA $2136
        STA $001C           ; $FF: the product is -582
:::

## Colours: $2121-$2122, $213B

| Address | Use |
|---|---|
| `$2121` | colour number; the next byte is the low one |
| `$2122` | write: two writes for each colour, then the number advances |
| `$213B` | read: two reads for each colour, then the number advances |

## Windows and screens: $2123-$212F

Each of `$2123-$2125` holds two groups of 4 bits. The low group serves layer 1, layer 3, or the sprites. The high group serves layer 2, layer 4, or the colour window.

| Bits | Meaning |
|---|---|
| group bit 0 | invert window 1 |
| group bit 1 | use window 1 |
| group bit 2 | invert window 2 |
| group bit 3 | use window 2 |
| `$2126`, `$2127` | left and right edge of window 1 |
| `$2128`, `$2129` | left and right edge of window 2 |
| `$212A` | logic of layers 1 to 4, 2 bits each: 0 OR, 1 AND, 2 XOR, 3 XNOR |
| `$212B` 1-0 and 3-2 | logic of the sprites and of the colour window |
| `$212C`, `$212D` 4-0 | layers on the main and the sub screen: bits 0-3 layers 1-4, bit 4 sprites |
| `$212E`, `$212F` 4-0 | layers that the windows cut, on the main and the sub screen |

## Colour math: $2130-$2132

| Bits | Meaning |
|---|---|
| `$2130` 7-6 | where the main screen turns black: 0 nowhere, 1 outside the colour window, 2 inside, 3 everywhere |
| `$2130` 5-4 | where the sub screen turns transparent for the math: the same codes |
| `$2130` 1 | what the math adds: 0 the fixed colour, 1 the sub screen |
| `$2130` 0 | direct colour for 8-bit layers |
| `$2131` 7 | 0 add, 1 subtract |
| `$2131` 6 | 1: halve the result |
| `$2131` 5-0 | math on: backdrop, sprites, layers 4 to 1 |
| `$2132` 7, 6, 5 | write blue, green, red of the fixed colour |
| `$2132` 4-0 | the value, 0 to 31 |

## Screen settings: $2133

| Bits | Meaning |
|---|---|
| 7 | external sync |
| 6 | second layer in Mode 7 |
| 3 | 512 pixels with two screens |
| 2 | 239 lines (overscan) |
| 1 | sprite interlace |
| 0 | screen interlace |

| Bit | What the design does |
|---|---|
| 3 | The sub screen gives the left pixel of each pair, and the main screen the right one. Colour math acts as in modes 5 and 6. |
| 2 | The picture has 239 lines. The vertical blank, the sprites, and the NMI follow. |
| 1 | A sprite is half as high. Field 0 draws its even rows, field 1 its odd rows. |
| 0 | A frame of field 0 has one line more. In modes 5 and 6, line v of field f shows row 2v + f of a layer. |

- Change the bits 2 and 0 in the vertical blank.
- In interlace, a mosaic block of modes 5 and 6 shows its first row in both fields.
- In the other modes, both fields show the same picture.

This code splits each pair of pixels. Run it after the boxes of "A first background". The left pixel of each pair shows colour 0, dark blue here: the sub screen is empty.

::: copy
        LDA #$08
        STA $2133           ; 512 pixels in a line
:::

## Counters and status: $2137, $213C-$213F

A read of `$2137` stores the dot and the line. They are stored also when bit 7 of `$4201` goes from 1 to 0. While that bit is 0, `$2137` stores nothing, and a read of `$213F` keeps the latch flag. Read each counter two times: the low byte, then bit 8.

::: copy
        LDA $213F           ; the next read of a counter gives its low byte
        LDA $2137           ; latch the counters
        LDA $213C
        STA $001D           ; dot, low byte
        LDA $213C
        AND #$01
        STA $001E           ; dot, bit 8
        LDA $213D
        STA $001F           ; line, low byte
        LDA $213D
        AND #$01
        STA $0020           ; line, bit 8
:::

The processor register `$4201` can latch the counters without a read:

::: copy
        LDA #$00
        STA $4201           ; bit 7 from 1 to 0: the counters latch
        LDA #$80
        STA $4201           ; 1 again, so that $2137 works
:::

| Bits | Meaning |
|---|---|
| `$213E` 7 | more than 34 sprite tile lines in a line |
| `$213E` 6 | more than 32 sprites in a line |
| `$213E` 5 | master or slave: 0 |
| `$213E` 3-0 | version of the first chip: 1 |
| `$213F` 7 | field |
| `$213F` 6 | the counters were latched; a read clears it |
| `$213F` 4 | 0 NTSC, 1 PAL |
| `$213F` 3-0 | version of the second chip: 3 |

Some bits that no register drives keep the last value that the chip put on the bus. A read of most write-only addresses returns 0 in this design.

# The picture

- The video part sends one pixel for each visible dot. In modes 5 and 6 the pixel has two colours: the left one and the right one.
- A register write during a dot acts from the next dot. The background registers are read while the tiles are fetched: change them in the horizontal blank or the vertical blank.
- The pixel carries the colour and the brightness. The video output scales the colour (see "Video output").
- The test pictures scale a colour by brightness / 15. No document gives the formula.

![The brightness from 0 to 15, from the top to the bottom. The black band is a black screen.](shots/65816x-backdrop.png)

![The backdrop changed through the colour registers, line by line.](shots/ppu-colours.png)

## Backgrounds

| Mode | Layers | Colours of a tile, layers 1 to 4 | Special |
|---|---|---|---|
| 0 | 4 | 4, 4, 4, 4 | colour groups apart for each layer |
| 1 | 3 | 16, 16, 4 | layer 3 can go to the front |
| 2 | 2 | 16, 16 | scroll for each column |
| 3 | 2 | 256, 16 | direct colour |
| 4 | 2 | 256, 4 | scroll for each column, direct colour |
| 5 | 2 | 16, 4 | 512 pixels |
| 6 | 1 | 16 | 512 pixels, scroll for each column |

| Colours of a tile | Colour of the colour memory |
|---|---|
| 4 | colour group x 4 + number; in mode 0 add (layer - 1) x 32 |
| 16 | colour group x 16 + number |
| 256 | the number; the colour group has no effect |

A map word gives one tile:

| Bits | Meaning |
|---|---|
| 15 | mirror up-down |
| 14 | mirror left-right |
| 13 | priority: 1 in front |
| 12-10 | colour group (palette) |
| 9-0 | tile number |

- A map has 32 x 32 words. `$2107-$210A` select one, two, or four maps.
- A tile of 4 colours takes 8 words; 16 colours take 16 words; 256 colours take 32 words. Each word holds one row of two bit planes. The left pixel is bit 7.
- With a size of 16 x 16 (`$2105`), a tile uses the numbers n, n + 1, n + 16, and n + 17.
- Colour number 0 of a tile is transparent.
- Line 1 is the first line of the picture. It shows the map row 1 + vertical scroll.

| Place, front first | Mode 0 | Mode 1 | Modes 2 to 5 | Mode 6 |
|---|---|---|---|---|
| 1 | layers 1, 2 with priority | layers 1, 2 with priority | layers 1, 2 with priority | layer 1 with priority |
| 2 | layers 1, 2 without | layers 1, 2 without | layers 1, 2 without | layer 1 without |
| 3 | layers 3, 4 with priority | layer 3 with priority | none | none |
| 4 | layers 3, 4 without | layer 3 without | none | none |

In a place, the lower layer number is in front. In mode 1, bit 3 of `$2105` moves layer 3 with priority to the front.

## Scroll for each column

In modes 2, 4, and 6, layer 3 is not drawn. Its map is a table of scroll values. The picture is cut in columns of 8 dots, and each column can have its own scroll.

- The first column at the left edge always uses the scroll of the layer.
- The second column uses the table entry at the horizontal scroll of layer 3. Each next column uses the entry 8 pixels to the right.
- In modes 2 and 6, one table row gives the horizontal values. The row 8 pixels below it gives the vertical values.
- In mode 4, one row serves both. Bit 15 of a word selects the direction.
- The vertical scroll of layer 3 selects the first row. Bit 6 of `$2105` gives the table the tile size 16 x 16, as for a layer.

| Bits of a table word | Meaning |
|---|---|
| 15 | mode 4 only: 0 horizontal, 1 vertical |
| 14 | the value counts for layer 2 |
| 13 | the value counts for layer 1 |
| 9-0 | scroll value |

A horizontal value replaces bits 9-3 of the scroll of the layer. The bits 2-0 stay those of the layer. A vertical value replaces all 10 bits.

## Direct colour

In modes 3 and 4, set bit 0 of `$2130`. Then layer 1 does not use the colour memory. The 8 bits of a tile pixel and the 3 bits of the colour group give the colour. The number 0 stays transparent.

| Colour part | Bits, high first |
|---|---|
| red | tile bits 2, 1, 0; group bit 0; 0 |
| green | tile bits 5, 4, 3; group bit 1; 0 |
| blue | tile bits 7, 6; group bit 2; 0; 0 |

::: copy
        SEP #$20
        LDA #$03
        STA $2105           ; mode 3
        LDA #$01
        STA $2130           ; direct colour for layer 1
:::

## 512 pixels

In modes 5 and 6, a line has 512 pixels. The sub screen gives the left pixel of each pair. The main screen gives the right pixel.

- Write the same layers to `$212C` and `$212D` to get a full picture.
- A tile is 16 pixels wide: the numbers n and n + 1. The bits 4 to 7 of `$2105` change only the height.
- One step of the horizontal scroll moves 2 of the 512 pixels.

::: copy
        SEP #$20
        LDA #$05
        STA $2105           ; mode 5
        LDA #$03
        STA $212C           ; layers 1 and 2 on the main screen
        STA $212D           ; and on the sub screen
:::

## A first background

This code shows one tile: a white frame at the top left on a dark blue screen. Run the three boxes in their order.

::: copy
        SEP #$20
        ; screen off: the memories are free
        LDA #$80
        STA $2100
        ; mode 0; map of layer 1 at word 0, tiles at word $1000
        LDA #$00
        STA $2105
        STA $2107
        LDA #$01
        STA $210B
        ; scroll: horizontal 0, vertical -1 (line 1 shows row 0)
        LDA #$00
        STA $210D
        STA $210D
        LDA #$FF
        STA $210E
        LDA #$03
        STA $210E
        ; colour 0 (backdrop) dark blue, colour 1 white
        LDA #$00
        STA $2121
        STA $2122
        LDA #$30
        STA $2122
        LDA #$FF
        STA $2122
        LDA #$7F
        STA $2122
:::

::: copy
        ; tile 1: a square frame, 8 words at $1008
        LDA #$80
        STA $2115
        LDA #$08
        STA $2116
        LDA #$10
        STA $2117
        LDA #$FF
        STA $2118
        LDA #$00
        STA $2119
        LDA #$81
        STA $2118
        LDA #$00
        STA $2119
        LDA #$81
        STA $2118
        LDA #$00
        STA $2119
        LDA #$81
        STA $2118
        LDA #$00
        STA $2119
        LDA #$81
        STA $2118
        LDA #$00
        STA $2119
        LDA #$81
        STA $2118
        LDA #$00
        STA $2119
        LDA #$81
        STA $2118
        LDA #$00
        STA $2119
        LDA #$FF
        STA $2118
        LDA #$00
        STA $2119
:::

::: copy
        ; map entry at word 0: tile 1, colours 0 to 3
        STA $2116
        STA $2117
        LDA #$01
        STA $2118
        LDA #$00
        STA $2119
        ; show layer 1; screen on
        LDA #$01
        STA $212C
        LDA #$0F
        STA $2100
:::

## A first mosaic

Run this box after the three boxes of "A first background". Layer 1 now has blocks of 4 x 4 pixels: the frame becomes three white blocks around a dark one.

::: copy
        LDA #$31
        STA $2106           ; blocks of 4 x 4 pixels on layer 1
:::

![Each size of the mosaic, from 1 at the top to 16 at the bottom, in bands of 14 lines.](shots/ppu-mosaic.png)

![Mode 1: three layers.](shots/ppu-mode1.png)

![Mode 0: mirrored tiles and priorities.](shots/ppu-mirror.png)

![Mode 2: a scroll for each column.](shots/ppu-offset.png)

![Mode 5: 512 pixels in a line.](shots/ppu-mode5.png)

## Sprites in the picture

A sprite is a small picture that a program can place anywhere. There are 128 of them. Each has 4 bytes in the sprite memory and 2 bits in the high table.

| Byte of sprite n | Content |
|---|---|
| 4 x n | X, bits 7-0 |
| 4 x n + 1 | Y |
| 4 x n + 2 | tile number, bits 7-0 |
| 4 x n + 3, bit 7 and 6 | mirror up-down, mirror left-right |
| 4 x n + 3, bits 5-4 | priority, 0 to 3 |
| 4 x n + 3, bits 3-1 | colour group |
| 4 x n + 3, bit 0 | tile number, bit 8 |
| 512 + n / 4, bit 2 x (n mod 4) | X, bit 8 |
| 512 + n / 4, bit 2 x (n mod 4) + 1 | size: 0 small, 1 large |

- A sprite with the value Y starts on line Y + 1. The lines wrap after 256.
- X goes from -256 to 255. A sprite at -256 is not drawn, but it counts for the limits.
- A tile has 16 colours and takes 16 words. A large sprite uses the next tiles in a grid of 16 x 16 tiles.
- The grid wraps: a column does not carry into the next row.
- A sprite of 16 x 32 or 32 x 64 mirrors up-down as two squares.
- The colours are 128 + group x 16 + number. The number 0 is transparent.
- Where sprites overlap, the lower sprite number is in front.
- With bit 7 of `$2103`, the sprite at the address of `$2102` comes first: value / 2.

| Limit in one line | What is lost | Flag |
|---|---|---|
| 32 sprites | the sprites after the first 32 | `$213E` bit 6 |
| 34 tile lines of 8 pixels | tiles of the first sprites of the list | `$213E` bit 7 |

The flags stay until the next frame starts with the screen on.

| Mode | Front to back (S: sprite priority; H: layer with priority; L: without) |
|---|---|
| 0 | S3, 1H, 2H, S2, 1L, 2L, S1, 3H, 4H, S0, 3L, 4L |
| 1 | S3, 1H, 2H, S2, 1L, 2L, S1, 3H, S0, 3L; with bit 3 of `$2105`, 3H comes first |
| 2 to 5 | S3, 1H, S2, 2H, S1, 1L, S0, 2L |
| 6 | S3, 1H, S2, S1, 1L, S0 |
| 7 | S3, S2, S1, 1, S0; with the second layer: S3, S2, 2H, S1, 1, S0, 2L |

![Sprites of all priorities over the layers, with a new mode in each band.](shots/ppu-sprites.png)

## Windows

There are two windows. A window holds the pixels from its left edge to its right edge. Each layer, the sprites, and the colour window can use none, one, or both.

- With the left edge after the right one, a window holds no pixel.
- With two windows, `$212A` and `$212B` join them: OR, AND, XOR, or XNOR.
- `$212E` hides the chosen layers inside their windows on the main screen. `$212F` does the same on the sub screen.

## Colour math

The video part can add a colour to a pixel of the main screen, or subtract it. It works on red, green, and blue apart. Each part stays from 0 to 31.

| Choice | Register |
|---|---|
| which layers take part, add or subtract, half | `$2131` |
| the colour to add: the fixed colour, or the sub screen | `$2130` bit 1 |
| the fixed colour | `$2132` |
| black pixels, and places without math, by the colour window | `$2130` bits 7-4 |

- Sprites take part with the colour groups 4 to 7 only.
- Where the sub screen shows no layer, the fixed colour takes its place, and nothing is halved.
- A black pixel of the colour window is not halved.
- In the modes 5 and 6, the left pixel of a pair takes the choices of the main pixel before it.
- That left pixel shows colour 0 where the sub screen is empty. With bit 1 of `$2130`, it adds the main colour as it was before a black window.

![Colour math with the sub screen, over the layers and the sprites.](shots/ppu-math.png)

## A first window

This code makes a purple band in the middle of a dark blue screen: red is added inside the colour window. Run it in native mode.

::: copy
        SEP #$20
        LDA #$80
        STA $2100           ; black screen
        LDA #$00
        STA $2121           ; colour 0 (backdrop)
        STA $2122
        LDA #$30
        STA $2122           ; dark blue
        LDA #$40
        STA $2126           ; window 1 from x = 64
        LDA #$BF
        STA $2127           ; to x = 191
        LDA #$20
        STA $2125           ; the colour window uses window 1
        LDA #$10
        STA $2130           ; no math outside the colour window
        LDA #$20
        STA $2131           ; add, on the backdrop
        LDA #$3F
        STA $2132           ; fixed colour: red 31
        LDA #$0F
        STA $2100           ; screen on
:::

## A first sprite

This code shows one sprite: a white square frame in the middle of a dark blue screen. Run the four boxes in their order, in native mode.

::: copy
        SEP #$20
        REP #$10            ; X: 16 bits
        LDA #$80
        STA $2100           ; black screen: the memories are free
        LDA #$00
        STA $2101           ; sprites 8 x 8 and 16 x 16, tiles at word 0
        ; colour 0 (backdrop) dark blue, colour 129 white
        STA $2121
        STA $2122
        LDA #$30
        STA $2122
        LDA #$81
        STA $2121
        LDA #$FF
        STA $2122
        LDA #$7F
        STA $2122
:::

::: copy
        ; tile 1: a square frame, at word $0010
        LDA #$80
        STA $2115
        LDX #$0010
        STX $2116
        LDA #$FF
        STA $2118
        LDA #$00
        STA $2119
        LDX #$0006
sides:  LDA #$81
        STA $2118
        LDA #$00
        STA $2119
        DEX
        BNE sides
        LDA #$FF
        STA $2118
        LDA #$00
        STA $2119
        LDX #$0008
empty:  STA $2118           ; the other two bit planes: empty
        STA $2119
        DEX
        BNE empty
:::

::: copy
        ; move all 128 sprites below the picture
        LDA #$00
        STA $2102
        STA $2103
        LDX #$0080
hide:   LDA #$00
        STA $2104           ; X
        LDA #$F0
        STA $2104           ; Y = 240
        LDA #$00
        STA $2104
        STA $2104
        DEX
        BNE hide
        LDX #$0020          ; the 32 bytes of the high table
rest:   STA $2104
        DEX
        BNE rest
:::

::: copy
        ; sprite 0 at X = 120, Y = 104
        LDA #$00
        STA $2102
        STA $2103
        LDA #$78
        STA $2104
        LDA #$68
        STA $2104
        LDA #$01
        STA $2104           ; tile 1
        LDA #$30
        STA $2104           ; priority 3, colour group 0
        LDA #$10
        STA $212C           ; show the sprites
        LDA #$0F
        STA $2100           ; screen on
:::

## A first Mode 7 picture

This code shows one white tile, twice as large, at the top left of a dark blue screen. Run the four boxes in their order, in native mode.

::: copy
        SEP #$20
        REP #$10            ; X: 16 bits
        LDA #$80
        STA $2100           ; black screen
        LDA #$07
        STA $2105           ; mode 7
        ; colour 0 (backdrop) dark blue, colour 1 white
        LDA #$00
        STA $2121
        STA $2122
        LDA #$30
        STA $2122
        LDA #$FF
        STA $2122
        LDA #$7F
        STA $2122
:::

::: copy
        ; clear the map (low bytes) and tile 0 (high bytes)
        LDA #$80
        STA $2115           ; step 1 after the high byte
        LDX #$0000
        STX $2116
        LDX #$4000
clear:  LDA #$00
        STA $2118
        STA $2119
        DEX
        BNE clear
:::

::: copy
        ; tile 1: all white, 64 high bytes from word $0040
        LDX #$0040
        STX $2116
        LDX #$0040
fill:   LDA #$01
        STA $2119
        DEX
        BNE fill
        ; map entry 0: tile 1
        LDA #$00
        STA $2115           ; step after the low byte
        LDX #$0000
        STX $2116
        LDA #$01
        STA $2118
:::

::: copy
        ; A = D = 0.5 (twice as large), B = C = 0
        LDA #$80
        STA $211B
        LDA #$00
        STA $211B
        STA $211C
        STA $211C
        STA $211D
        STA $211D
        LDA #$80
        STA $211E
        LDA #$00
        STA $211E
        ; centre and scroll 0
        STA $211F
        STA $211F
        STA $2120
        STA $2120
        STA $210D
        STA $210D
        STA $210E
        STA $210E
        LDA #$01
        STA $212C           ; show layer 1
        LDA #$0F
        STA $2100           ; screen on
:::

![Mode 7: the matrix changes on each line and gives a floor in perspective.](shots/ppu-mode7.png)

# Video output

The video output changes the picture of the SNES into a picture of 640 x 480 pixels. The board sends it as DVI signals to the HDMI connector. It works in the simulator. Nobody has seen it on a screen yet.

| Item | NTSC | PAL |
|---|---|---|
| Pixel clock | 25 MHz | 25 MHz |
| Clocks in a line | 794 | 801 |
| Lines in a frame | 524 | 624 |
| Frames in a second | 60.09 | 50.02 |

The board uses NTSC. Each colour of the screen has 8 bits: the colour of 5 bits times the brightness of `$2100`, rounded. No document gives the formula of the console.

- Each pixel of the SNES is 2 pixels wide and 2 lines high. In modes 5 and 6 each half dot is 1 pixel wide.
- The picture is 512 x 448, in the middle of the screen. With overscan it is 512 x 478.
- With interlace, the picture of the second field is one line lower.
- The output follows the frames of the console. It makes a frame one line longer or shorter, as necessary.
- The output shows each line less than 1 ms after the video part draws it. The design keeps 8 lines, and no full picture.

A game does nothing to use the video output. It uses `$2100` and `$2133` as on the console.

# The next steps

All these parts are **[to be developed]**.

| Step | Content |
|---|---|
| P14 | a test on a screen |
| P16 | fine corrections |

# Enhanced video

The enhanced video acts only in extended mode. It is **[to be developed]** and a proposal.

| Item | Plan |
|---|---|
| 3D layer | 256 x 224; 512 x 224 or 512 x 448 may follow |
| Drawing | triangles with depth, 2 pixels for each clock |
| Geometry | transform and light in hardware |
| Textures | palette and 15 bits, perspective, filter, compressed |
| Look | toon colours, outlines, transparency, fog, glow |
| Copies | 2 fast copy engines |
| Sprites | twice the number |
| Target | about 25,000 triangles at 30 pictures each second (estimate) |

# Test the video part

| Command | What it checks |
|---|---|
| `make ppu` | 373 test pictures against a reference model; pictures in `build/ppu/` |
| `make ppu-sys` | one picture of the full system against the model; in `build/ppu-sys/` |
| `make video` | the video output: the 640 x 480 picture, the DVI signals, and the pins of the board |
| `make ppu-unit` | the timing, and 30,000 random register accesses against the model |
| `make ppu-mutation` | that these tests find faults that a script puts into the design |
| `make synth-ppu` | the FPGA resources of the video part |

| Resource, video part alone | Measured on 2026-11-29 |
|---|---|
| Logic (equivalent LUT4), yosys 0.52 | 5,605 |
| Block RAM | 36 |
| Multipliers | 2 |

The video part with all original functions needs about 9,000 to 11,000 LUT4 (estimate).

# Differences from the real chip

- The counters latch at each read of `$2137`. One source latches only once until `$213F` is read.
- The sources differ about the long dots of a line. The design uses two dots of 6 master clocks.
- The horizontal scroll uses two latches. One source describes one latch.
- A change of `$2100` inside a line acts at the next dot. The real chip can lag or fade.
- In modes 5 and 6, the sources differ about the screen of the left pixel. The design takes the sub screen.
- In modes 5 and 6, a left pixel without a layer shows colour 0. The first left pixel of a line has no math. This was not checked on a chip.
- The sources differ about halving the backdrop. The design halves it.
- The accesses outside a blank period are simpler: see the chapter "Memories".
- The tiles are fetched in another order than on the real chip. A change of a background register inside a line can act differently.
- The priority rotation of the sprites takes the sprite from `$2102`. The real chip uses its internal address.
- A black screen inside a line does not stop the sprite unit.
- The sources differ about a change of the mosaic during the picture. The design starts new blocks at once for a new size. One source ends the current block first.
- A change of `$2106` inside a line can act in another way than on the real chip.
- In mode 7, one source limits the field instead of a repeat. The design repeats it.
- The colour 0 of the second layer of mode 7 is transparent. No source says it.
- The product `$2134-$2136` stays usable during the picture of mode 7. The real chip uses its multiplier then.
- No source gives the rows of each field in interlace. The design draws row 2v + f.
- The sources differ about the screen of the left pixel with bit 3 of `$2133`. The design takes the sub screen.
- A change of overscan or interlace during the picture was not checked on a chip.
- No chip was measured, and no picture was compared with a console.
- Three pictures of one game that uses mode 7 equal the pictures of one emulator, after a move of one line.
