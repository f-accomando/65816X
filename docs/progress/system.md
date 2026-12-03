# System

All parts except the core: 5A22, memory, PPU, APU, cartridge, extensions, boards, verification.
The phases are in [ROADMAP.md](../ROADMAP.md). The open questions are in [HANDOFF.md](../../HANDOFF.md), section 9.

## Open work

- **CI duration**: the target is a run of 8 minutes or less. Rebalanced `.github/workflows/ci.yml`
  to 20 concurrent jobs (from 22), upgraded `checkout` and `upload-artifact` to `v7` (Node.js 24),
  and added a compile cache to `sim/bench_run.py`. Measured wall-clock time on run `47002026913`:
  30.5 min (dominated by `video, sdram, place and route` and mutation jobs).
- **Synthesis**: find why Yosys 0.33 (CI) counts many more equivalent LUT4 than Yosys 0.52
  (7277 against 5411 after step C6)
  (see [VERIFICATION.md](../VERIFICATION.md), section 5).
- **PPU logic**: tying `hires` to `0` on BG3/BG4 and replacing 64/32-bit barrel shifters in
  `ppu_bgpix.v` with direct byte-bit indexing reduced `ppu_top` from 9,875 to 8,523 equivalent
  LUT4 in Yosys 0.33 (-1,352 LUT4; 7,397 with `-noflatten`). Flattening in Yosys 0.33 still
  expands muxes compared to `-noflatten` ([VERIFICATION.md](../VERIFICATION.md), section 5).
- **Assembler**: `sim/asm.py` knows all 65C816 instructions and addressing modes (direct page,
  indirect, indirect long, stack relative, 16-bit relative `BRL`/`PER`, `PEA`/`PEI`, `TSB`/`TRB`,
  `COP`, `BRK`, and long forms), verified by `sim/test_asm.py` in `make unit`.
- **Test programs**: ran `CPUADC.sfc` and `BANKLoROMSlowROM.sfc` from `PeterLemon/SNES` (outside
  the repository) with `make run`; both reach the end of the test without error. The loader
  (`sim/snes_run.py`) accepts LoROM files of up to 64 KB.
- **Interrupts**: check on a chip the position of the IRQ and the dot 153 exception. Check there
  also a read of `$4210` in the clock of the NMI flag
  ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **SNES timing**: check on a chip the points with one source or none
  ([snes-timing.md](../design/snes-timing.md), section 1). They are the refresh and its effect on a
  DMA, the times of the DMA, and the write in emulation mode. `$5F02` adds `speed` extra FPGA clocks
  to each accelerated cycle (`0` = fastest 3 clocks).
- **Video output**: the owner loads the design and looks at a monitor (last part of P14). Check there
  the totals of 794 x 524, the PLL values, and the brightness. The crossings between the clocks have
  no timing constraint: check them in the report of nextpnr and on the board.
- **Frequency**: the system reaches 27.23 MHz (9% above the clock of the board). Registering
  `enhanced` and `accelerated` in `ext_regs.v`, latching `ext_on_q` in `c816_core.v`, and
  simplifying BCD carry and `V` in `c816_alu.v` cut the `mode` path. The slowest path now starts
  at `ir` and goes through `c816_alu.v` to `p` ([VERIFICATION.md](../VERIFICATION.md), section 5).
- **Benchmark on real machines**: the owner runs the ROM (`make bench-rom`) on the board and, if
  possible, on a SNES. Compare the SNES columns. Correct the references of the score if they differ,
  and give the score a new version ([PERFORMANCE.md](../PERFORMANCE.md), section 7).
- **Benchmark, enhanced video**: add rows when the enhanced video exists. A new row of the score gives
  a new version.
- **Monitor test of P14**: build commit `1196666` of `main`. It has the ROM in block memory.
- **Memory test on the board** (step B1 of [memory.md](../design/memory.md)): the owner loads the
  latest board top and reads the LEDs 2 to 0.
- **ROM over USB on the board** (step B3): the owner runs `sim/host_load.py` with a ROM of the
  project and looks at the monitor.
- **Start from an SD card on the board** (step B4): the owner puts a project ROM on a card
  (`sim/card_image.py`). Then the owner sets switch 1 to on and looks at the monitor.
- **Board**: write the steps to load the design (`ecppack`, `openFPGALoader` or `fujprog`). The tools
  are not part of the project yet.
- **PPU**: the owner answered Q1 of the PPU plan. Q2-Q10 are open.
- **HDMA**: check on a chip the times of step S7 of [snes-timing.md](../design/snes-timing.md) and
  the rules with one source ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **Mode 7**: find on a chip the field with `$211A` bit 7 clear, and the product during the picture
  ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **Colour math**: in the 512 modes, check two pixels on a chip. They are the right pixel over an
  empty sub screen and the first left pixel of a line
  ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **Mosaic**: find what a change of `$2106` during the picture does to the blocks. The sources
  differ ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **Sprite rotation**: the design takes the first sprite from `$2102`. Find the rule of the real chip,
  which uses its internal address ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **Screen settings**: check the choices of step P10 on a chip
  ([ppu-plan.md](../design/ppu-plan.md), section 1.5). Test a change of `$2133` inside a frame.
- **High resolution**: check on a chip the screen of the left pixel, its math, and the first left
  pixel of a line ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **Offset per tile**: check that the bits 13 and 14 of an entry also count in mode 4.
- **Backgrounds**: model a change of the background registers inside a line (step P16).
- **Brightness**: find the formula of the output for each value. Today the pictures use N / 15.
- **Video timing**: check the long dots, the NMI position, and the field value after reset. Use a
  chip or a third document.
- **Certus-N2 CT20**: before phase F9, check again the tools, the board, the price, and the data sheet
  ([VARIANTS.md](../VARIANTS.md)).
- **Cartridge mappers and SRAM**: `rtl/cart_map.v`, `rtl/cart_sram.v`, `rtl/host_port.v`,
  `rtl/boot_unit.v`, and the loaders support LoROM (up to 4 MB), HiROM (up to 4 MB), ExHiROM
  (up to 8 MB), and 32 KB of cartridge SRAM. `rtl/s_cpu_5a22.v` blocks DMA WRAM <-> `$2180` writes.
  Phase F7 is done in simulation (`CPUADC.sfc` and `BANKLoROMSlowROM.sfc` run cleanly).
- **APU (phase F6)**: `rtl/apu/spc700.v`, `rtl/apu/spc700_ipl.v`, `rtl/apu/sdsp.v`, and
  `rtl/apu/apu_top.v` replace `rtl/apu_stub.v` in `rtl/snes_plus_top.v` (4-tap interpolation,
  15-bit noise, 8-tap FIR echo in ARAM, and 4-bit sigma-delta DAC `rtl/board/audio_dac.v` on
  ULX3S `audio_l`/`audio_r` pins; `make test`, `make unit`, `make apu-mutation`). SPC700 public
  vectors and board audio check remain open.
- **PPU+ (phase F9)**: `rtl/ppup/` implements `$5F40-$5F7F` registers (`ppup_regs.v`), 512-word
  command FIFO (`ppup_fifo.v`), scan-out (`ppup_scanout.v`), compositor insertion (`ppu_math.v`),
  advanced DMA (`adma.v`), toon/fog shader (`ppup_shade.v`), 256x16 band buffer with Z/outline/WB
  (`ppup_band.v`), quad blitter + triangle rasterizer (`ppup_raster.v`), and 3x4 vertex transform
  (`ppup_vertex.v`); verified by `tb/tb_ppup.v` in `make unit`.
- **Dual-core, I-cache, and 16-voice audio (phase F10)**: `rtl/dual_core.v` (`$5F80-$5F9F`,
  second `c816_core`, 4 KB local BRAM, 32-bit mailboxes, 8 test-and-set semaphores), `rtl/icache.v`
  (2 KB direct-mapped cache), and `rtl/apu/apu_top.v` (`$5FA0-$5FA3`, second `sdsp` instance +
  44.1 kHz rate); verified by `tb/tb_dual.v` in `make unit`.
- Later phases: see the roadmap.

## Rules (do not break)

- After each step with a green CI, add its row to [PERFORMANCE.md](../PERFORMANCE.md), section 6.
  Compare the result with the targets of section 5.
- Ask the user before you change a user decision (HANDOFF, section 3).
- List the RTL sources only in `rtl/files.f`.
- Put the code that belongs to one FPGA family in `rtl/board/`. Write the rest of `rtl/` as plain
  Verilog, so that it can move to another FPGA.
- Count the video time with the enable `mce`. The master clock is never a clock net.
- Write `sim/ppu_ref.py` from the documented behavior, without looking at the Verilog.
- Change the CRC lists of `tests/ppu/` only with `make ppu-update`. Then check the difference.
- Keep the memory blocks of the PPU with one write port and two read ports. Do not read in the clock
  of a write: then the synthesis needs no copy.
- Give each large memory one address, with a registered read. Otherwise it does not go into BRAM.
- Give each new function a check and at least one mutant.
- Compute each quotient and remainder of `rtl/` in steps. A `/` or `%` operator makes large and
  slow logic.
- Keep the manual true: `make manual-check` must pass (see `manuals/README.md`).
