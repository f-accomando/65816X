# Performance and resources

This document keeps the bottlenecks, the theoretical speeds, and the cost in logic. It compares them
with the measured values as the project grows. Date of the first version: 2026-11-30.

Rule: after each step with a green CI, add a row to section 6. Update a value of the other sections
when it changes. Mark each value:

- **M** measured (a simulation, a synthesis, or place and route; never a board);
- **C** computed from the design;
- **E** estimate.

Units: MB/s means millions of bytes in each second in this document.

## 1. Clocks

| Clock | Value | Kind |
|---|---|---|
| Master clock of the console, NTSC / PAL | 21.47727 / 21.28137 MHz | C |
| System clock of the board | 25 MHz | C |
| Highest system clock | 25.30 MHz (step S7 of phase F4) | M |
| Pixel clock / bit clock of the video output | 25 / 125 MHz | C |
| Target of the project | 50 to 80 MHz | E |
| System clocks without a master clock at 25 MHz | 14% | C |

### Other system clocks (not planned)

| System clock | Master clocks | For | Against |
|---|---|---|---|
| 21.48 MHz | 1 clock each | steady rate; more margin; the form of most simulations | accelerated mode 14% slower |
| 25 MHz (today) | 1.16 clocks each | the oscillator of the board | pulses move up to 40 ns |
| 42.95 MHz | 2 clocks each | steady rate; accelerated mode up to 1.7 times today | needs 52% more frequency than measured |
| 64 to 86 MHz | 3 or 4 clocks each | more margin | out of reach today |

| Pixel clock | Clocks in a line | Lines made longer or shorter | Kind |
|---|---|---|---|
| 25 MHz (today) | 794 | about 1 each 11 pictures | C |
| 25.0044 MHz | 794 | almost none; hard to make | C |
| 25.38 MHz (13/11 of the master clock) | 806 | about 1 each 6 seconds; try it on the monitor | C |

## 2. Theoretical speed

### Processor

| Case | Clocks of the system for one cycle | Cycles in each second | Kind |
|---|---|---|---|
| SNES mode, fast / slow / serial ports | 6 / 8 / 12 master clocks | 3.58 / 2.68 / 1.79 million | C |
| SNES mode, memory refresh | 40 of 1,364 master clocks stop | 2.9% less | C |
| Accelerated, no access to the cartridge | 3 | 8.33 million | C |
| Accelerated, a read of the cartridge in the read buffer | 3 | 8.33 million | C |
| Accelerated, a read of the cartridge that misses the buffer | 7 | 3.57 million | C |
| The core without added waits | 2 | 12.5 million at 25 MHz | C |
| The same at 28.34 / 42.95 / 50 MHz | 2 | 14.2 / 21.5 / 25 million | C |

| Operation | Original (5A22) | Extension (`WDM`, extended mode) |
|---|---|---|
| Multiply | 8 x 8, 8 cycles of wait | 16 x 16, 2 cycles |
| Divide | 16 / 8, 16 cycles of wait | 16 / 16, 11 cycles |
| Sum of products | none | 32-bit total, 2 cycles |

### Memory and copies

| Item | Value | Kind |
|---|---|---|
| DMA, all modes | 8 master clocks for each byte: 2.68 MB/s | C |
| Bytes of DMA in one vertical blank, NTSC / PAL | about 6,100 / 14,400 | C |
| SDRAM, 16 bits at 25 MHz, peak | 50 MB/s | C |
| SDRAM at 100 MHz, peak | 200 MB/s | C |
| Processor in accelerated mode, bytes used | at most 4.2 MB/s, 8% of the peak | C |
| Need of the enhanced video (PPU plan, section 2.5) | 110 to 160 MB/s | E |

### Video

| Item | Value | Kind |
|---|---|---|
| One dot | 4 master clocks: 4.66 clocks at 25 MHz; the video part uses at most 4 | C |
| Sprite tiles of one line | 34 tiles x 4 clocks = 136 clocks | C |
| Free time from dot 278 to the next picture | about 390 clocks at 25 MHz | E |
| Picture of the screen / of the console | 60.09 / 60.10 each second | C |
| Delay from the console to the screen | less than 1 ms | C |
| Triangles of the enhanced video | about 25,000 at 30 pictures each second | E |

## 3. Bottlenecks

### Processor

| Bottleneck of the original | In the 65816X | Potential not used |
|---|---|---|
| 3.58 MHz at most, often 2.68 | passed in accelerated mode | 2 clocks for each cycle in place of 3; `$5F02` has no effect yet |
| Slow ROM | a read buffer of 16 bytes gives 3 clocks to a loop; a miss takes 7 | a larger cache, bursts, prefetch |
| Slow multiply and divide | solved with `WDM` | R0-R7, DOT3, CROSS3 (approved, not built) |
| 8-bit data | no change | a read of the SDRAM brings 16 bits and uses 8 |
| No prefetch, no cache | no change | prefetch of 3 stages, 4 KB instruction cache |
| DMA at 8 master clocks for each byte | no change, also in accelerated mode | copy engines (plan only) |
| Memory refresh | none in accelerated mode | - |
| System clock | 25 MHz | 25.30 MHz measured; 50 to 80 MHz is far |

### Video

| Bottleneck of the original | In the 65816X | Potential not used |
|---|---|---|
| Video memory writable only in a blank period | no change in any mode | framebuffer and fast copies of the enhanced video |
| 32 sprites and 34 tiles in a line | no change | twice the sprites seems to fit in the free time of a line (E) |
| 256 colours, 4 layers, 256 x 224 | no change | 3D layer not built |
| Time for one dot | at most 4 of 4.66 clocks | small margin |

In SNES mode the design keeps all of these on purpose.

## 4. Cost in logic

The LFE5U-85F holds 83,640 LUT4, 208 blocks of RAM (`DP16KD`), and 156 multipliers. The counts of
yosys 0.52 here are "equivalent LUT4" (see [VERIFICATION.md](VERIFICATION.md), section 4).

### Original machine

| Block | Plan, LUT4 | Measured, LUT4 | How measured |
|---|---|---|---|
| Processor, with the extensions of today | - | 3,200 | M, processor alone |
| 5A22: DMA and math | - | 1,600 | M |
| 5A22: HDMA | - | 550 | M |
| 5A22: other parts | 750 | - | E |
| Video part (PPU) alone | 800 + 9,000 | 5,428 | M, `make synth-ppu` |
| Video output (line ring, timing, DVI) | 1,000 | about 620 | M, difference of two builds at step P14 |
| Host port and serial line | - | about 440 | M, difference of two builds at step S6 |
| Audio: SPC700 and DSP | 7,000 | - | E |
| Memories, cartridge, SDRAM controller | 2,600 | - | E; to measure |
| **Total** | **about 26,500 (32%)** | board top today: 12,519 | E / M |

### Additions of the enhanced machine

| Addition | LUT4 | Blocks of RAM | Multipliers | Kind |
|---|---|---|---|---|
| Registers R0-R7 | 300 to 500 | 0 or 1 | 0 | E |
| DOT3, CROSS3 | 200 to 400 | 0 | 0 to 2 | E |
| Prefetch and instruction cache | about 800 | 3 for 4 KB | 0 | E |
| 32-bit mode (not planned) | about 3,000 | - | - | E |
| Second processor | 3,500 | - | - | E |
| All extensions of the processor, with FPU and caches | 16,000 | - | - | E |
| Enhanced video with 2 copy engines | 31,000 | 23 | about 30 | E |
| 16 audio voices with reverb | 5,500 | 9 | - | E |
| Start, SD card, keyboard, network link | 2,500 | - | - | E |
| **Whole enhanced machine** | **about 85,000 (about 100%)** | about 221 of 208 | - | E |

The sources of the estimates are [VARIANTS.md](VARIANTS.md) and
[design/ppu-plan.md](design/ppu-plan.md). Plan for 85% of the chip as the practical limit.

## 5. Targets of the next steps

| Step | Target | Compare with |
|---|---|---|
| S8 of phase F4, read buffer | the loop of `tb/tb_speed.v` gives 10,720 passes or more in accelerated mode (90% of 11,912) | reached: 11,911 |
| R0-R7 and DOT3 | 500 to 900 LUT4 | section 4 |
| Prefetch and cache | about 800 LUT4 and 3 blocks | section 4 |
| Each step | system clock above 25 MHz | section 6 |

## 6. History of the measurements

Place and route of the board top in the CI (yosys 0.33, nextpnr 0.6). "Logic" is `TRELLIS_COMB`.

| Step | Run | System MHz | Bit clock MHz | Logic | Flip-flops | RAM blocks | Multipliers |
|---|---|---|---|---|---|---|---|
| Before phase F3 | - | 20.84 | - | - | - | - | - |
| F3, S9 | 46370870685 | 25.91 | - | 15,915 | 2,932 | 130 | 3 |
| P13, video in the simulation | 46388241277 | 25.66 | - | 15,957 | 2,932 | 130 | 3 |
| P14, video output | 46396909782 | 26.38 | 353 | 17,322 | 3,276 | 134 | 3 |
| F4, S1, memory port | 46413180079 | 27.52 | 345 | 17,281 | 3,321 | 134 | 3 |
| F4, S3, SDRAM controller | 46419502819 | 27.81 | 318 | 17,687 | 3,321 | 134 | 3 |
| F4, S4, system with the controller | 46432981832 | 28.43 | 357 | 17,398 | 3,321 | 134 | 3 |
| F4, S5, SDRAM on the board | 46448543334 | 28.34 | 228 | 16,540 | 3,463 | 105 | 3 |
| F4, S6, host port | 46468453366 | 26.47 | 227 | 17,011 | 3,617 | 105 | 3 |
| F4, S8, read buffer | 46482310968 | 26.41 | 301 | 17,844 | 3,629 | 105 | 3 |
| F4, S7, start from a card | 46500681829 | 25.30 | 240 | 18,126 | 3,723 | 107 | 3 |

The first run of step P14 gave 22.90 MHz. The decode table of the processor then moved into logic.
Changes of a few MHz also come from the placement.

Start from an SD card (`make boot`): 64 KB take 1,894,094 clocks, 76 ms at 25 MHz. For 1 MB this
gives about 1.1 s (calculated). A real card adds its own times.

Loop of `tb/tb_speed.v`, passes in one picture:

| Step | SNES mode | Accelerated mode |
|---|---|---|
| F3, S5 | 5,414 | 11,912 |
| F3, S8, with the memory refresh | 5,256 | 11,912 |
| F4, S1, memory of 4 clocks of latency | 5,256 | 7,445 |
| F4, S8, read buffer of 16 bytes | 5,256 | 11,911 |

## 7. Benchmark of one minute

The program is `tests/bench.asm`; `sim/bench_rom.py` makes the ROM (`make bench-rom`). It reads
`$5F00` to find the 65816X, and needs no controller. Each measurement takes 170 pictures: a run takes
about 1 minute on the 65816X and about 30 s on a SNES (C). Its table has the columns SNES, FAST
(accelerated mode), and EXT (extended mode).

Method:

- A measurement repeats one unit of work until its pictures end. The value is the work in each second.
- DMA and Mode 7 give the work of one picture.
- The sprite rows search the largest count in a line that sets no flag of `$213E`.
- The enhanced video does not exist: its line says "not supported".

### Results

Simulation of 2026-12-01 (`make bench-measure`: 30 pictures for each measurement). All values are M.
Nothing was measured on a board or on a SNES.

| Row | Unit | SNES | Accelerated | Extended | Accelerated / SNES |
|---|---|---|---|---|---|
| Loop in RAM | passes each second | 155,648 | 470,528 | - | 3.02 |
| Loop in ROM | passes each second | 155,648 | 467,968 | - | 3.01 |
| Loop in the fast ROM | passes each second | 188,672 | - | - | - |
| 16-bit copy | KB each second | 283 | 838 | - | 2.96 |
| Block move (`MVN`) | KB each second | 382 | 1,125 | - | 2.95 |
| Multiply, 5A22 (8 x 8) | each second | 66,048 | 125,696 | - | 1.90 |
| Divide, 5A22 (16 / 8) | each second | 53,056 | 100,352 | - | 1.89 |
| Multiply, `WDM` (16 x 16) | each second | - | - | 299,008 | 4.53 against the 5A22 on a SNES |
| Divide, `WDM` (16 / 16) | each second | - | - | 233,408 | 4.40 against the 5A22 on a SNES |
| DMA | bytes each picture | 39,424 | 42,325 | - | 1.07 |
| Loop with 8 HDMA channels | passes each second | 140,800 | 427,008 | - | 3.03 |
| Mode 7 matrix changes | each picture | 1,031 | 1,780 | - | 1.73 |
| Sprites in a line / tiles in a line | count | 32 / 34 | - | - | - |

- The loops and copies run 3 times as fast: 3 clocks at 25 MHz take the place of 8 master clocks.
- DMA gains 7%: it keeps 8 master clocks for each byte, and loses only the refresh and its end wait.
- Multiply and divide of the 5A22 gain less: the program waits a fixed count of cycles.

### Score, version 1

The score gives one number for each column. A SNES gives 1000.

- score = 1000 x 9 / (sum, over 9 rows, of reference / value)
- Each term is the time for the same work, with a SNES as 1. A score of 2000 means half the time.
- The values are work in each second. A value of one picture counts 60 times.
- The extended column takes multiply and divide from the `WDM` rows, and the accelerated values for
  the other rows. The extended mode runs at the same speed.
- Not counted: the loop in the fast ROM, the sprite limits, and the enhanced video.

| Row of the score | Reference (a SNES, each second) |
|---|---|
| Loop in RAM | 155,648 |
| Loop in ROM | 155,648 |
| 16-bit copy | 283 KB |
| Block move | 382 KB |
| Multiply | 66,048 |
| Divide | 53,056 |
| DMA | 2,365,440 bytes |
| Loop with 8 HDMA channels | 140,800 |
| Mode 7 matrix changes | 61,860 |

The references are the SNES column of the table above. They come from the simulation, not from a SNES.
A change of a row, of its work, or of a reference gives a new version. Compare only scores of the same
version. A run of 170 pictures can differ from the table by about 1% (E).

### History of the score

| Date | Step | Version | SNES | Accelerated | Extended | Where |
|---|---|---|---|---|---|---|
| 2026-12-01 | first benchmark | 1 | 1000 | 2127 | 2483 | simulation, 30 pictures |
| 2026-12-02 | after F7 mappers/SRAM and F6 APU | 1 | 1010 | 2135 | 2491 | simulation, 170 pictures |
| 2026-12-03 | after sequential CPU prefetch (F8) | 1 | 1010 | 2135 | 2485 | simulation, 170 pictures |
