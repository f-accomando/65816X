# PPU+ Formats and Command Set (Step X0)

This note defines the fixed-point formats, registers, and command words of PPU+ (phase F9).
Every PPU+ module in `rtl/ppup/` uses these definitions.

## 1. Fixed-point formats

| Quantity | Width | Format | Notes |
|---|---|---|---|
| Screen X, Y | 16 bits | signed `12.4` | bits `[15:4]` integer pixel, `[3:0]` subpixel; top-left fill rule |
| World vertex | 32 bits | signed `16.16` | input to `ppup_vertex` 3x4 transform |
| Depth Z | 16 bits | unsigned `0..65535` | `0` = near, `65535` = far; `<` depth test |
| Texture U, V | 16 bits | unsigned `8.8` | bits `[15:8]` texel, `[7:0]` fraction |
| Intensity | 8 bits | unsigned `0..255` | Gouraud vertex intensity or `N.L` |
| Pixel | 16 bits | `{cov, B[4:0], G[4:0], R[4:0]}` | `cov = 1` covered, `cov = 0` transparent |
| Object ID | 8 bits | unsigned `0..255` | used with Z for silhouette outlines |

## 2. Registers (`$5F40-$5F7F`, mode 2 only)

In modes 0 and 1, reads return `$00` and writes have no effect.

| Address | Name | Access | Content |
|---|---|---|---|
| `$5F40` | `PPUP_CTRL` | R/W | `[0]` layer on, `[1]` outline on, `[2]` toon on, `[3]` bilinear, `[4]` doubled sprites, `[5]` fog on |
| `$5F41` | `PPUP_STAT` | R | `[0]` busy, `[1]` fifo_full, `[2]` fifo_empty, `[3]` frame_done, `[4]` front_buf |
| `$5F42` | `PPUP_FIFO_LO` | W | low byte of next 16-bit command word |
| `$5F43` | `PPUP_FIFO_HI` | W | high byte; pushes `{wdata, fifo_lo}` to `ppup_fifo` |
| `$5F44-$5F46` | `PPUP_FB0` | R/W | 24-bit SDRAM word address of framebuffer 0 |
| `$5F48-$5F4A` | `PPUP_FB1` | R/W | 24-bit SDRAM word address of framebuffer 1 |
| `$5F4C-$5F4E` | `PPUP_ADMA_ADDR` | R/W | 24-bit SDRAM byte address of ADMA descriptor |
| `$5F4F` | `PPUP_ADMA_CTRL` | R/W | write `1` starts ADMA; read `[0]` = busy |
| `$5F50-$5F51` | `PPUP_CLEAR_COL` | R/W | 16-bit clear pixel `{cov, B, G, R}` |
| `$5F52-$5F53` | `PPUP_OUTLINE_COL` | R/W | 16-bit outline pixel |
| `$5F54` | `PPUP_OUTLINE_Z` | R/W | high byte of Z-step threshold for outline |
| `$5F55` | `PPUP_TOON_IDX` | W | 5-bit toon ramp index (`0..31`) |
| `$5F56` | `PPUP_TOON_VAL` | W | 5-bit toon output intensity (`0..31`) |
| `$5F57-$5F59` | `PPUP_FOG` | R/W | fog color (`$5F57-$5F58`) and start Z high byte (`$5F59`) |
| `$5F5A-$5F5C` | `PPUP_PAL` | W | palette index (`$5F5A`), low (`$5F5B`), high (`$5F5C`, writes entry) |
| `$5F5D` | `PPUP_PRIO` | R/W | `[1:0]` compositor slot (`0` backdrop, `1` mid, `2` front, `3` top) |

## 3. Command words (16-bit FIFO)

| Opcode | Name | Words | Payload |
|---|---|---|---|
| `$0000` | `NOP` | 1 | none |
| `$0001` | `CLEAR_FRAME` | 1 | clears band buffers to `PPUP_CLEAR_COL` and Z = `$FFFF` |
| `$0002` | `QUAD` | 6 | `x0`, `y0`, `w`, `h`, `color` (RGB555+cov) |
| `$0003` | `TRI` | 20 | `obj_id_flags`, 3 x (`x`, `y`, `z`, `u`, `v`, `i`) |
| `$0004` | `TEX_CFG` | 3 | `base_lo`, `{fmt[1:0], log2_h[2:0], log2_w[2:0], base_hi[7:0]}` |
| `$0005` | `END_FRAME` | 1 | runs outline pass, writes bands to SDRAM, swaps front/back at vblank |

## 4. Framebuffer layout

- Width: parameter `W = 256`, height: parameter `H = 224` (or `239` with overscan).
- Linear row-major 16-bit words in SDRAM: word address `fb_base + y * 256 + x`.
- Scan-out reads line `y` during line `y - 1` into a 256 x 16-bit line FIFO.
