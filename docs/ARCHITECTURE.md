# Architecture

## Block diagram

```
                 +-------------------------------+
                 |  s_cpu_5a22                   |
                 |  +-------------+  +---------+ |
                 |  | c816_core   |  |DMA, HDMA| |   one 8-bit bus
                 |  +-------------+  +---------+ |   addr[23:0], rd, wr, wdata[7:0]
                 |  regs $42xx/$43xx, mul/div    |--------+--------+--------+--------+
                 +-------------------------------+        |        |        |        |
                                                       cart_map  wram   ppu_top  apu_stub ext_regs  boot_unit
                                                           | memory port mp_*                          | SD card
                                                       sys_mem (block memory, or the SDRAM)
```

Each peripheral has two outputs: `hit` (the address is its own) and `rdata` (registered data).
The top registers `hit` at each clock edge and uses these bits to select the read data.
Thus the data of a read is available in the cycle after the address, as in a synchronous BRAM.
The cartridge is different: it is behind the memory port (section "Memory port").

## Bus protocol

- One CPU cycle is 2 FPGA clocks or more (section "Cycle lengths"). In phase 0, `addr` is valid and
  `rd` or `wr` pulses for one clock.
- Read: `din` is valid in phase 1, and the core captures it at the end of phase 1.
- Write: `wdata` is valid with `wr`. Phase 1 follows, without a strobe.
- Internal cycles drive `addr` without a strobe.
- Read side effects (for example `$4210`, the VMADD increment) occur only in the clock with `rd`.
- The DMA takes the bus from the CPU. The CPU stops after the cycle that follows the write of
  `$420B` (`halt`), also inside an instruction. It continues after the DMA (section "DMA times").
- HDMA takes the bus in the same way, at line 0 and after the picture of each line. It goes before
  the DMA. A DMA pauses between two bytes.
- `bus_wait` stretches phase 1.

## Memory port

The cartridge answers through the port `mp_*` ([design/memory.md](design/memory.md), section 2.2).
`cart_map.v` sends a request for the word of the byte in the clock of the strobe. `mp_bram.v`, 64 KB
of block memory, answers 4 clocks later, as the SDRAM controller does.

- `pending` is 1 from the next clock until the clock in which the byte arrives (`valid`).
- The 5A22 holds `bus_wait` while `pending` is 1. The processor takes the byte with `valid`.
- The DMA waits in its read step for the byte. The HDMA waits in its take states. Its read of a new
  table entry starts in the clock of the count, so that the byte arrives in the same slot.
- In the clock of `valid`, only the byte of the cartridge is on the read bus.
- A request that the memory does not take waits in `cart_map.v`.
- In SNES mode, each cycle keeps its length: the byte arrives before the shortest cycle ends.
- In accelerated mode, `cart_map.v` keeps the last words in a buffer of 8 places, chosen by the
  address bits 3 to 1. It looks there one clock after the strobe. A word of the buffer gives `valid`
  in that clock: the read takes 3 clocks. Else the request goes out then: the read takes 7 clocks.
- The SNES mode does not use the buffer. The reset of the system empties it.
- While the boot ROM is on, `cart_map.v` takes no read (section "Boot ROM and SD card").

### Behind the port: sys_mem

The module `sys_mem` has two files with the same ports. A build takes one of the two.

| File | Memory | Used by |
|---|---|---|
| `rtl/sys_mem_bram.v` (in `rtl/files.f`) | `mp_bram.v`, 64 KB of block memory | `make test` and fault tests |
| `rtl/sys_mem_sdram.v` (in `rtl/sdram.f`) | `mp_arb.v` and `sdram_ctrl.v`, an SDRAM outside | the board; `make iverilog`, `make dma`, `make demo`, `make ppu-sys`, `make host`, and `make boot`, with the model `tb/sdram_model.v` |

- `sdram_ctrl.v` runs on the system clock. A 1-word read answers 4 clocks after the request.
- The SDRAM has its own reset, `mem_rst`. Its start takes about 105 us. Keep the system in reset
  until `mem_ready`.
- In SNES mode the controller refreshes only in the refresh stop of the processor, 9 times in each
  one. Else it refreshes each 7.8 us. Such a refresh can add 2 clocks to a read in accelerated mode.
- The HDMA never meets the refresh stop: its work of a line ends long before it.
- `mp_arb.v` gives the port to the processor, then client 1, then the memory test. Client 1 is the
  host port, or the write port of the boot unit while the boot ROM is in use. While the system runs
  in SNES mode, only the processor gets the port.
- `cart_map.v` takes the size of the ROM (32 KB to 8 MB) and the map (`0` LoROM, `1` HiROM,
  `2` ExHiROM): the ROM repeats above its size. A build with block memory has 64 KB LoROM.

## Host port

`rtl/host_port.v` loads a cartridge from a computer over the serial line: 1,000,000 baud, 8 bits, no
parity (`uart_rx.v`, `uart_tx.v`). It is in `sys_mem_sdram.v`. The system stands in reset until the
computer starts it. `sim/host_load.py` is the program of the computer. With the input `autoboot`, the
system runs from the start, with the boot ROM, until the first `S` or `G` of the computer.

| Command | Bytes after it | Answer |
|---|---|---|
| `I` | none | `K`, a status byte, the version 1 |
| `S` | none | `K`: the system stops |
| `G` | none | `K`: the system starts |
| `M` | bits 3:0 = size (32 KB shifted by 0 to 8), bits 5:4 = map (`0` LoROM, `1` HiROM, `2` ExHiROM) | `K` |
| `W` | address (3 bytes), count - 1, the bytes | `K` after the last byte |
| `R` | address (3 bytes), count - 1 | the bytes |

- The status byte. Bit 0: the memory test is over. Bit 1: it passed. Bit 2: the chip holds 64 MB. Bit 3:
  the system runs.
- `W` and `R` give `E` while the system runs. Another command gives `?`.
- A command that waits a third of a second for a byte ends.

## Boot ROM and SD card

`rtl/boot_unit.v` starts the machine without a computer. It is on when `autoboot` is 1 and no
command of the computer came.

- The boot ROM (`rtl/boot_rom.v`, 4 KB of block memory) takes the place of the cartridge at
  `$8000-$FFFF` of bank `$00`, repeated in each 4 KB. `sim/gen_boot_rom.py` makes the file from
  `tests/boot.asm`; `make tables-check` compares them.
- `rtl/spi_sd.v` is the link to the card in its SPI mode: 390 kHz for the start of the card, then
  12.5 MHz.
- A write port puts bytes into the cartridge memory through client 1 of the arbiter. While the boot
  ROM is on, the controller refreshes by itself.

| Register | Write | Read |
|---|---|---|
| `$5F04` | bit 0 = 1: the boot ROM goes off until the next reset | bit 0: 1 = off |
| `$5F05` | bits 3:0 = size (32 KB shifted by 0 to 8), bits 5:4 = map (`0` LoROM, `1` HiROM, `2` ExHiROM) | 0 |
| `$5F08` | send this byte to the card | the byte that the card sent |
| `$5F09` | bit 0: select the card. Bit 1: fast clock | bit 7: a transfer runs |
| `$5F10-$5F12` | the byte address in the cartridge memory | 0 |
| `$5F13` | write this byte, and add 1 to the address | 0 |
| `$5F14` | copy 512 bytes from the card to the memory | bit 7: the copy runs |

`$5F05` and `$5F10-$5F14` work only while the boot ROM is on. While a copy runs, a program does not
use `$5F08` and `$5F13`.

The program of the boot ROM:

1. Shows a blue screen and sets the accelerated mode.
2. Starts the card: CMD0, CMD8, ACMD41, CMD58. It takes SDHC and SDXC cards.
3. Reads sector 0: `65816X`, the version 1, and the size code of the ROM.
4. Reads the ROM from sector 1 on, with one copy (`$5F14`) for each sector.
5. Runs its last instructions in the WRAM: SNES mode, boot ROM off, emulation mode, and a jump
   through the reset vector of the ROM.

The screen stays red without a card that answers, yellow without an image, and magenta after a
sector that cannot be read. `sim/card_image.py` makes the image of a card from a ROM file.

## WRAM and BRAM

`wram.v` uses one address for reads and writes, with a registered read.
A read returns the data that was there before a write in the same cycle.
yosys maps this form to BRAM. Two reads from different addresses put the 128 KB into logic.
The reference model for `make unit` is `tb/wram_ref.v`.

## Memory map (banks `$00-$3F` and `$80-$BF`)

| Address | Content |
|---|---|
| `$0000-$1FFF` | mirror of the first 8 KB of the WRAM |
| `$2100-$213F` | PPU registers: writes `$2100-$2133`, reads `$2134-$213F` (see "PPU registers") |
| `$2140-$217F` | APU ports (mirrored every 4 bytes) |
| `$2180-$2183` | WRAM port (data and 17-bit address with auto-increment) |
| `$4200-$421F` | 5A22 registers: NMITIMEN, `$4201` WRIO, timer `$4207-$420A`, mul/div, `$420B` MDMAEN, `$4210-$4212` status |
| `$4300-$437F` | DMA and HDMA registers for each channel (`$43x0-$43xB`, `$43xF`) |
| `$5F00-$5FFF` | **SNES+ extensions**: `$5F00` ID (`$58`), `$5F01` mode (0 SNES, 1 accelerated, 2 extended), `$5F02` speed, `$5F03` version of the CPU extensions (`$03`), `$5F04-$5F14` boot unit (see "Boot ROM and SD card") |
| `$8000-$FFFF` | LoROM ROM |

Banks `$7E-$7F`: the full WRAM. Banks `$40-$7D` and `$C0-$FF`: ROM (only `$8000-$FFFF`).

## Core 65816X: what is implemented

The core is `c816_core` in `rtl/cpu/`. It runs one step for each cycle of the real chip
(design: [design/cpu-core.md](design/cpu-core.md)).

Registers: A, X, Y, S, D, PC, PBR, DBR, flags N V M X D I Z C and E. Reset enters emulation mode.
The core reads the reset vector from `$00FFFC`. The M and X flags set the width of A, X, and Y after `REP`/`SEP`.
In emulation mode, the high byte of S stays at 01.

| Group | Opcodes |
|---|---|
| Load, store, arithmetic, logic | `LDA`, `STA` (no immediate), `ADC`, `SBC` (binary and decimal), `CMP`, `AND`, `ORA`, `EOR` with all addressing modes: immediate, absolute, absolute,X, absolute,Y, long, long,X, direct page, direct page,X, (dp), (dp,X), (dp),Y, [dp], [dp],Y, sr,S, (sr,S),Y |
| Index and zero | `LDX`, `LDY`, `STX`, `STY`, `STZ`, `CPX`, `CPY` |
| Read-modify-write | `ASL`, `LSR`, `ROL`, `ROR`, `INC`, `DEC` (accumulator and memory), `TSB`, `TRB`, `BIT` |
| Increment of index | `INX/DEX/INY/DEY` |
| Transfers | `TAX TXA TAY TYA TXY TYX TSX TXS TCS TSC TCD TDC XBA` |
| Flags and mode | `CLC SEC SEI CLI CLV CLD SED XCE REP SEP` |
| Jumps | `BRA BRL BNE BEQ BCC BCS BPL BMI BVC BVS`, `JMP`, `JML`, `JSR`, `JSL`, `RTS`, `RTL` |
| Stack | `PHA PLA PHX PLX PHY PLY PHP PLP PHB PLB PHK PHD PLD PEA PEI PER` |
| Block move | `MVN`, `MVP` |
| Interrupts | `BRK`, `COP`, `RTI`, `WAI`, `STP` |
| Other | `NOP`, `WDM` |

All 256 opcodes run, with the cycle counts of the real chip.

### Interrupts

- NMI is taken on its rising edge. IRQ is taken while it is 1 and the I flag is 0.
- The core takes a request at the end of an instruction. The next opcode fetch becomes the first of
  the 8 cycles of the interrupt (7 in emulation mode).
- The first instruction of a handler always runs. `CLI`, `SEI`, and `PLP` act one instruction later.
- `WAI` waits for a request. With I = 1, an IRQ ends the wait without an interrupt. `STP` waits for reset.
- In the system, the vertical blank gives the NMI when `$4200` bit 7 is 1. The flag of `$4210`
  also clears at the end of the vertical blank. A read in the clock that sets the flag does not
  clear it.
- `s5a22_timer.v` gives the IRQ of `$4200` bits 5-4. It compares the master clock of the line. The
  flag comes 14 + 4 x HTIME clocks after the start of the line. With HTIME 0, and in mode 2, it
  comes 1374 clocks after the start of the line before. A read of `$4211` or a write that turns the
  timer off clears the flag.
- A DMA transfer does not write `$42xx` and `$43xx`, and its reads clear no flag.

### HDMA

- `s5a22_hdma.v` does the work of one channel at a time. The channel registers stay in
  `s_cpu_5a22.v`, one memory with one write port for each register.
- At master clock 24 of line 0, each enabled channel copies the table address and reads its first
  entry. At master clock 1112 of the lines 0 to the last one of the picture, all active channels
  send their bytes first. Then all count their lines and read new entries.
- The unit takes the bus after the processor cycle that runs. A channel that starts a transfer ends
  a DMA on the same channel.
- A work takes 18 master clocks, then slots of 8. One slot is for each byte of a transfer. One is
  for each channel that counts or reads its first entry. One is for each byte of a new address of an
  indirect table. A byte of a transfer is read at the start of its slot and written at its end. If
  the program turns all channels off before the unit takes the bus, there is no work.

### Enhanced extensions through `WDM #sub`

The 65816 reserves `WDM` for future use, so original games do not use it.
The extensions run only in **extended mode** (`$5F01 = 2`, input `ext_en` of the core) and in
**native mode** of the processor (`E = 0`). In emulation mode, `WDM` only skips two bytes.
With `$5F01 = 0` (SNES, the value after reset) or `1` (accelerated), `WDM` only skips two bytes.
This is the behavior of the real chip. The extensions assume 16-bit A and X.

| Sub-opcode | Name | Effect |
|---|---|---|
| `$01` | MUL | `Y:A = A * X` (16x16 unsigned) |
| `$02` | DIV | `A = A / X`, `Y = A % X`; with `X=0`: `A=$FFFF`, `Y=A`, V=1 |
| `$03` | MAC | `ACC32 += A * X` |
| `$04` | MACRD | `A = ACC[15:0]`, `Y = ACC[31:16]` |
| `$05` | MACCLR | `ACC32 = 0` |
| `$06` | MULS | `Y:A = A * X` (signed) |
| `$07` | DIVS | signed `A / X`, toward 0; `Y` = remainder; V=1 for `X=0` and for -32768 / -1 |
| `$08` | MACS | `ACC32 += A * X` (signed product) |
| `$09` | MACLD | `ACC32 = Y:A` |

`DIV` and `DIVS` take 11 CPU cycles, because a sequential divider gives one bit at each FPGA clock.
The other sub-opcodes take 2 cycles. The rules and the proposals for more operations are in
[design/cpu-extensions.md](design/cpu-extensions.md).

Planned and not yet done: DOT3, CROSS3, ROT, BLIT, FILL, 32-bit registers R0-R7.

## Multiply and divide of the 5A22

| Start | Operation | Time | Result |
|---|---|---|---|
| write `$4203` | `$4202` x `$4203`, 8 x 8 bits | 8 CPU cycles | product in `$4216-$4217` |
| write `$4206` | `$4204-$4205` / `$4206`, 16 / 8 bits | 16 CPU cycles | quotient in `$4214-$4215`, remainder in `$4216-$4217` |

The unit does one step at the end of each CPU cycle. A read that comes too soon gives the partial
value, as on the real chip. A division by 0 gives the quotient `$FFFF` and the dividend as remainder.

## Cycle lengths

`rtl/s5a22_bus.v` gives each processor cycle the length of the SNES: 6, 8, or 12 master clocks, from
the address and the kind of the cycle. It counts the pulses of `mce` from the first clock of the
cycle, and holds `bus_wait` of the core until the cycle has its length. Input `memsel` is bit 0 of
`$420D`: 1 gives 6 clocks to the upper ROM banks. A write without VDA and VPA, the modify cycle in
emulation mode, takes 6 clocks.

The system uses the unit. A write of the processor reaches the devices from a register, in the second
clock of its cycle. `$420D` (write only) holds MEMSEL in bit 0, and 0 after reset. The core
takes its read data from a register of the 5A22, loaded in the first clock of phase 1. The DMA keeps
each byte in a register between its read and its write. Thus no path goes from a memory to a device
in one clock. The times of the HDMA are in the section "HDMA".

In accelerated mode (`$5F01` = 1 or 2, output `accelerated` of `ext_regs.v`) a cycle takes 3 clocks,
whatever `mce` does. Only an access to `$2100-$21FF` or `$4000-$43FF` of banks `$00-$3F` and
`$80-$BF` keeps its length in master clocks. The unit takes the mode in phase 0. A read of the
cartridge takes 3 clocks when the read buffer holds its word, and 7 clocks else (section "Memory
port").

## Memory refresh

In SNES mode the processor stops for 40 master clocks in each line, at the first cycle boundary from
the place of the refresh. The place is master clock 538 of the line in the first frame, and then the
multiple of 8 since reset nearest 536. A DMA waits too: its slot ends only after the refresh. There
is no refresh in accelerated mode, as the memories of the FPGA need none.

## DMA times

The 5A22 counts the time of a DMA in master clocks. The processor stops after the cycle that follows
the write of `$420B`. Then the stop takes, in this order:

| Part | Master clocks |
|---|---|
| up to the next multiple of 8 since reset | 1 to 8 (2 to 8 after a processor cycle of the SNES) |
| the whole transfer | 8 |
| each channel | 8 |
| each byte | 8: the read in the first FPGA clock, the write in the last master clock |
| up to a whole number of the cycle that waits, counted from the stop | 1 to its length |
| each memory refresh | 40 |

In accelerated mode the last part is missing. `sim/dma_time.py` is the model of these times, and
`tb/tb_dma_time.v` measures them.

## Video timing

`rtl/ppu/ppu_timing.v` counts the master clocks of the video chips. The master clock is the enable
`mce`, not a clock net. `mce` is an input of `snes_plus_top`. The benches tie it to 1: in a
simulation, one FPGA clock is one master clock. On a board, `rtl/mclk_nco.v` makes the pulses with a
phase accumulator: frequency of the clock times `step` / 2^32. The time between two pulses changes by
one clock at most. The processor, the DMA, and the HDMA count `mce` too
([design/snes-timing.md](design/snes-timing.md)).

| Item | Value |
|---|---|
| Dot | 4 master clocks; dots 323 and 327 take 6 |
| Line | 340 dots, 1364 master clocks |
| Short line | NTSC, no interlace, field 1, line 240: no long dot, 1360 master clocks |
| Long line | PAL, interlace, field 1, line 311: 341 dots, 1368 master clocks |
| Frame | 262 lines (NTSC) or 312 (PAL); with interlace, field 0 has one line more |
| Field | changes in each frame, after dot 0 of line 0 |
| Vertical blank | from line 225 (240 with overscan) to the end of the frame |
| Horizontal blank | from dot 274 to the end of dot 0 |

The system uses NTSC. `$2133` selects interlace (bit 0), sprite interlace (bit 1), overscan (bit 2),
and pseudo high resolution (bit 3). The sources of the values are in [design/ppu-plan.md](design/ppu-plan.md), section 1.5.

## Video output

`rtl/video/` makes a 640 x 480 picture from the pixel stream of the PPU and codes it as DVI signals.
The board top sends them to the HDMI connector. The pixel clock is 25 MHz, and the bit clock
125 MHz. Nothing was tried on a monitor.

| Module | Function |
|---|---|
| `vid_linebuf.v` | a ring of 8 lines of 512 pixels in block memory, with one clock for each side; a word holds the brightness and the colour |
| `vid_timing.v` | the counters, the sync signals, and the lock to the frames of the SNES |
| `vid_top.v` | writes the two halves of each dot, reads the ring, and moves the signals between the clocks |
| `vid_level.v` | one colour of 5 bits at a brightness gives 8 bits: round(colour x brightness x 255 / 465), in 2 clocks |
| `tmds_enc.v` | the TMDS code of the DVI 1.0 specification for one lane, in 2 clocks |
| `vid_dvi.v` | the three symbols of a pixel; blue carries `hsync` and `vsync` outside the picture |
| `rtl/board/pll_video.v` | the PLL: 625 MHz, divided to 125 MHz and 25 MHz with edges at the same time |
| `rtl/board/hdmi_phy_ecp5.v` | 4 lanes of 10 bits for each pixel, 2 bits in each bit clock, with `ODDRX1F`; the fourth lane is the clock |

| Item | NTSC | PAL |
|---|---|---|
| Pixel clocks in a line | 794 | 801 |
| Lines in a frame | 524 | 624 |
| Frames in a second | 60.09 (SNES 60.10) | 50.02 |

- The picture of the SNES is 512 x 448, from column 64 and line 16. With overscan it is 512 x 478,
  from line 1. The output is black around it.
- With interlace the output frame has one line more. The picture of field 1 is one line lower.
- The first start of a SNES frame moves the output to the lock line: line 9, or the sixth line from
  the end with overscan. Then the output makes a frame one line longer or shorter, as necessary. A
  start 3 lines or more from the lock line moves the output immediately.
- `hsync` (clocks 656 to 751) and `vsync` (lines 490 and 491) are active low.
- These signals cross the two clocks: a frame toggle, the field, interlace, and overscan. A line
  number in Gray code goes in each direction. One bit says that the screen shows a line. Each signal
  passes two registers. The video standard `pal` is an input of the pixel side.
- The flag `late` sets when the screen starts a line that the SNES did not complete. The flag `lost`
  sets when the SNES writes into a line that the screen shows. Only a reset clears them.
- The brightness formula is a choice: no document gives it. `sim/ppu_cmp.py` uses the same one.
- The DVI symbols come 4 pixel clocks after the pixel. The serializer finds the pixel clock through
  a bit that changes each pixel clock, and two registers.

## PPU registers

`rtl/ppu/ppu_regs.v` holds all registers of `$2100-$213F`. Most of them get their effect with the later
steps of [design/ppu-plan.md](design/ppu-plan.md). A blank period is the forced blank or the vertical blank.

| Registers | Behaviour |
|---|---|
| `$2102-$2104`, `$2138` | sprite memory: 10-bit byte address; the low table takes words, the high table bytes; reload from `$2102/$2103` at the start of the vertical blank without forced blank |
| `$210D-$2114` | scroll values, 10 bits, with two shared latches; `$210D/$210E` also load the Mode 7 scroll |
| `$211B-$2120` | Mode 7 values, two writes each, with their own latch |
| `$2115-$2119`, `$2139-$213A` | video memory: step 1, 32, or 128, three address remaps, prefetch of reads; the buffer loads in the clock after a write of `$2116-$2117`; outside a blank period a write is lost and the buffer keeps its value |
| `$2121-$2122`, `$213B` | colour memory: two bytes for each word, one flip-flop for writes and reads |
| `$2134-$2136` | signed product of M7A (16 bits) and the last byte of `$211C` |
| `$2137`, `$213C-$213D` | latch of the dot and line counters; two reads for each counter |
| `$213E-$213F` | versions 1 and 3, field, latch flag, region; `$213F` resets the counter flip-flops |

The PPU keeps two data latches of its open bus. A read of some write-only addresses returns one of
them. Bit 7 of `$4201` lets the counters latch. The 5A22 holds this register, `$FF` after reset.

## Pixel path

The PPU draws the backgrounds of the modes 0 to 7 and the sprites, with the mosaic, the windows,
and the colour math.

- `ppu_bgfetch.v` reads the video memory for one layer at a time. A line is cut in slots of 8 dots, from
  dot 6. In slot p it reads tile column p of each layer: the map word, then 1 word for each pair of bit
  planes. In the modes 5 and 6 a column has two tiles. A layer takes at most 6 FPGA clocks.
- Offset per tile (modes 2, 4, and 6): before the layers of a column, the sequencer reads two words of
  the map of layer 3. They can replace the scroll of the layers 1 and 2 for that column. The first
  column of a line keeps the scroll of the layer.
- `ppu_bgpix.v` (one for each layer) keeps three tile columns. It applies the fine scroll and the
  horizontal mirror. In the modes 5 and 6 it gives two pixels for each dot. The left one goes to the
  sub screen, and the right one to the main screen.
- `ppu_mosaic.v` counts the blocks of `$2106`. Down: a layer with its bit set reads the first line
  of the block. The blocks start at line 1, and at the line of a new size or a first layer. Across:
  `ppu_bgpix.v` keeps the first pixel of the block, and shows it for the whole block. In the modes 5
  and 6 both screens get the left pixel of the block. The offset table does not change.
- `ppu_m7.v` draws mode 7. From dot 8 it computes the start of the line with one multiplier, in 9
  FPGA clocks. In each dot it reads the map and then the tile of one pixel. `ppu_top.v` gives the
  pixel to layer 1, and with `$2133` bit 6 to layer 2.
- `ppu_obj.v` chooses the sprites of screen line v + 1 on line v: dots 0 to 255, one sprite in 2
  dots, at most 32. From dot 278 it reads at most 34 tile lines, 4 FPGA clocks for each one. It
  writes them into a line buffer of 256 pixels. The last sprite of the list goes first.
- The pixel path reads one sprite pixel in each dot, and clears it.
- A render port of a memory does not read in the clock of a write. The sprite unit waits then.
- `ppu_prio.v` (one for the main screen, one for the sub screen) picks the front pixel. It gives a
  colour number, or a direct colour (modes 3 and 4, layer 1, `$2130` bit 0). Colour number 0 is
  transparent. Without a pixel, the screen shows the backdrop.
- The fetch reads the background registers while it works. A change inside the picture part of a line
  (dots 6 to 277) can act on a part of that line. The tests change them only outside these dots.
- `ppu_cgram.v` holds 256 colours of 15 bits. `$2121` sets the address. `$2122` takes the low byte,
  then the high byte. Then the address advances. Bit 15 is not stored.
- `ppu_math.v` gives one pixel for each visible dot: lines 1-224 (239 with overscan), dots 22-277.
- `$2100` bit 7 makes the picture black (forced blank). Bits 3-0 give the brightness.
- `ppu_win.v` tells for each pixel the layers that the two windows hide (`$212E`, `$212F`), and the
  colour window.
- `ppu_math.v` reads the colour of the main screen and then the colour of the sub screen. It clips,
  adds or subtracts, and halves (`$2130-$2132`, `ppu_blend.v`). The pixel leaves it 4 FPGA clocks
  after the start of the dot.
- In the modes 5 and 6 the stream carries two colours: `pix_even` (left, sub screen) and `pix_odd`
  (right, main screen), with `pix_hires` high. In the other modes the two colours are equal.
- A register write during a dot acts from the next dot.
- The pixel stream carries the colour before the brightness, and the brightness. The video output
  will scale the colour.
- `sim/ppu_cmp.py` scales a colour by N / 15 for the pictures. No document gives the formula.

## Board

`rtl/board/ulx3s_top.v` holds the system on the ULX3S. The system runs on the 25 MHz oscillator, and
its `mclk_nco` gives the video part 21.47727 MHz. The picture goes to the HDMI connector through
`rtl/video/` (see "Video output"). The cartridge is in the SDRAM (`sys_mem_sdram.v`), through
`rtl/board/sdram_phy_ecp5.v`. A computer loads it over the USB serial port (see "Host port"). The
board has no controllers. Nothing was tried on a board.

After the start, `rtl/sdram_bist.v` tests the SDRAM while the system is in reset:

1. It finds the size: a chip of 32 MB takes the words 0 and 512 for the same place.
2. It writes each word with a value from its address and reads all words. Then it does the same with
   the values inverted. A chip of 32 MB takes about 2 seconds (estimate).
3. Then the host port can load a ROM. The system starts with the command `G`. Until then the screen
   is black.

The reset button restarts the system only. The SDRAM keeps its refresh and its contents, and the
test does not run again.

With switch 1 on at the power-up, the system does not wait for the computer. It starts from the SD
card (section "Boot ROM and SD card"). The reset button then loads the card again. A computer can
still send `S`, load a ROM, and send `G`. The pins of the card also go to the second processor of
the board (ESP32): its program must leave them free.

| LED | Meaning |
|---|---|
| 7 | an unknown instruction |
| 6 | the vertical blank |
| 5 | a line of the picture was shown before the console drew it |
| 4 | the console wrote into a line that the screen showed |
| 3 | the video output follows the frames of the console |
| 2 | the test of the SDRAM is over |
| 1 | each word of the SDRAM came back |
| 0 | the SDRAM holds 64 MB, else 32 MB |

Synthesis of the board top (yosys 0.52): 12,519 equivalent LUT4, 3,723 flip-flops, 107 `DP16KD`,
3 multipliers, 5 `ODDRX1F`, and 1 `EHXPLLL`.

`rtl/board.f` lists the board sources, and `syn/ulx3s.lpf` gives the pins. `tb/ecp5_models.v` holds
models of `EHXPLLL` and `ODDRX1F` for the simulation.

## Run a ROM in the simulation

`make run ROM=<file>` runs a small program on the full system (`sim/snes_run.py`, Icarus Verilog).

- `sim/rom_load.py` makes `rom.hex` for `mp_bram.v`, or for the model of the SDRAM. It accepts a LoROM file of up to 64 KB.
  A file of 32 KB or less appears in both banks. A copier header of 512 bytes is removed.
- `tb/tb_snes_run.v` keeps one picture from the pixel stream of `ppu_top`. The stream is inside the
  system: no top level output has it yet. `FRAMES=<n>` selects the picture.
- `make demo` builds a ROM from `tests/demo.asm` and `sim/demo_rom.py`. The picture of the system
  must equal the picture that `sim/demo_rom.py` computes.
- A program does not go on if it waits for a part that does not exist: see "Known limits". Examples
  are the controller registers and the sound program.

## Known limits

- No `ABORT`.
- The real chip gives no timer IRQ at dot 153 of the short line and of the last line of a frame.
  The design gives it. `$4212` bit 0 (the controller read) is always 0.
- The bits of `$4210-$4212` that the real chip leaves open read as 0.
- Interrupt sampling and the wake up of `WAI` can differ from the real chip by a cycle.
- The cycle counts match the real chip for all opcodes. The place of the memory refresh comes from
  one source, and no source says whether it stops a DMA.
- The reset sequence (7 cycles) follows the data sheet and was not compared with a chip.
- The multiplier and the divider of the 5A22 stop while the DMA holds the CPU. Their partial
  values were not compared with the real chip.
- The times of the HDMA come from one source. The place of the 8 clocks for a transfer and for a
  channel inside a DMA is a choice: one source gives the total only.
- HDMA: some rules have one source, or the sources differ. The list is in
  [design/ppu-plan.md](design/ppu-plan.md), section 1.5.
- The cartridge is 64 KB LoROM in a build with block memory. With the SDRAM, it supports LoROM
  (up to 4 MB), HiROM (up to 4 MB), and ExHiROM (up to 8 MB) from the host port or an SD card.
  `cart_sram.v` provides 32 KB of cartridge save RAM (`$70-$7D`/`$F0-$FF` `$0000-$7FFF` in LoROM;
  `$20-$3F`/`$A0-$BF` `$6000-$7FFF` in HiROM/ExHiROM). It has no battery persistence and no extra chip.
- The start from an SD card knows no file system. It takes SDHC and SDXC cards only. It was tried
  with the model `tb/sd_model.v` only.
- The 5A22 has no automatic controller read (`$4218-$421F`).
- A DMA transfer between WRAM and `$2180` suppresses the write, as on the real SNES.
- `apu_top.v` implements the SPC700 CPU, 64 KB ARAM, 3 timers, 64-byte IPL ROM, 4 bidirectional
  ports (`$2140-$2143`), and 8-voice 32 kHz S-DSP. `rtl/board/audio_dac.v` drives the ULX3S 3.5mm
  stereo jack (`audio_l`, `audio_r`) with a 4-bit sigma-delta DAC (not tested on a board).
- No source gives the rows of each field in interlace. In modes 5 and 6, line v of field f shows
  row 2v + f. A sprite with interlace shows row 2r + f of its line r.
- Pseudo high resolution takes the left pixel from the sub screen. The sources differ.
- The test bench of the system keeps 224 lines of a picture.
- The priority rotation of the sprites takes the sprite from `$2102`. The real chip uses its
  internal address, which later writes can move.
- A black screen between dot 0 and dot 278 does not stop the sprite unit.
- In the modes 5 and 6, the sources differ about the screen that gives the left pixel. The design
  takes the sub screen.
- In the modes 5 and 6, a left pixel without a layer shows colour 0. The first left pixel of a
  line has no colour math. The right pixel adds the fixed colour for an empty sub screen. A source
  differs. None of this was checked on a chip.
- The sources differ about halving the backdrop of the main screen. The design halves it.
- The sources differ about a change of `$2106` during the picture. For a new size, or the mosaic
  of a first layer, the design starts new blocks at its line. One source ends the current block
  first.
- No source gives the mosaic with offset per tile, or a change of `$2106` inside a line.
- Mode 7: the sources differ about the field with `$211A` bit 7 clear. The design repeats it.
- No source says that colour 0 of the second layer of mode 7 is transparent.
- The product `$2134-$2136` does not change during the picture of mode 7.
- In mode 4, no source says clearly that the bits 13 and 14 of an offset entry count. The design
  uses them.
- The fetch of the backgrounds does not follow the access slots of the real chip.
- A colour memory write is accepted at any time. The real chip writes to another address in the
  active display.
- A sprite memory write in the active display is lost. The real chip writes to another address.
- A read of `$2137` and of most write-only addresses returns 0. The real chip returns the open bus
  of the processor.
- On the real chip, a change of `$2100` inside a line can lag or fade. The design does not do that.
- The NMI comes at the start of dot 0 of the first line of the vertical blank. One source puts it
  half a dot later.
- The two sources differ about the long dots of a line (section 1.5 of the PPU plan). No chip was
  measured.
- No chip was compared for the field value after reset.
- No chip was compared for a change of overscan or interlace inside a frame.
- With `mce` tied to 1, the CPU does about 3 times more cycles in a frame than the original (estimate).
