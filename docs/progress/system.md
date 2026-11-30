# System

All parts except the core: 5A22, memory, PPU, APU, cartridge, extensions, boards, verification.
The phases are in [ROADMAP.md](../ROADMAP.md). The open questions are in [HANDOFF.md](../../HANDOFF.md), section 9.

## Open work

- **CI duration**: the target is a run of 8 minutes or less. The run of `main` after step P13 took
  about 16 minutes (run 46388241277). The longest jobs were `cpu` (955 s), a job of `ppu-mutation`
  (802 s), and `unit` (761 s). After step S5 of phase F4 the job of the video output took 1,221 s
  (run 46448543334). The run has 20 jobs, the limit of GitHub. Move work from the long jobs to shorter
  jobs.
- **CI**: GitHub warns that `actions/checkout@v4` and `actions/upload-artifact@v4` use Node.js 20,
  which is deprecated. Move to versions that use Node.js 24.
- **Synthesis**: find why Yosys 0.33 (CI) counts many more equivalent LUT4 than Yosys 0.52
  (7277 against 5411 after step C6)
  (see [VERIFICATION.md](../VERIFICATION.md), section 5).
- **PPU logic**: step P8 added about 900 equivalent LUT4 to the PPU alone, far more than its modules
  alone. Find the cause ([VERIFICATION.md](../VERIFICATION.md), section 5).
- **Assembler**: `sim/asm.py` knows only part of the instructions and addressing modes of the core.
- **Test programs**: try free test ROMs with `make run` (ask the owner before a download). Record
  what stops each one. The loader accepts only LoROM files of up to 64 KB.
- **Interrupts**: add the exception of the timer at dot 153. Check on a chip the position of the
  IRQ. Check there also a read of `$4210` in the clock of the NMI flag
  ([ppu-plan.md](../design/ppu-plan.md), section 1.5).
- **SNES timing**: check on a chip the points with one source or none
  ([snes-timing.md](../design/snes-timing.md), section 1). They are the refresh and its effect on a
  DMA, the times of the DMA, and the write in emulation mode. `$5F02` has no effect yet (F8).
- **Video output**: the owner loads the design and looks at a monitor (last part of P14). Check there
  the totals of 794 x 524, the PLL values, and the brightness. The crossings between the clocks have
  no timing constraint: check them in the report of nextpnr and on the board.
- **Frequency**: the system reaches 27.52 MHz, 10% above the clock of the board. The slowest path
  goes through the address unit of the processor ([VERIFICATION.md](../VERIFICATION.md), section 5).
  Cut it before large additions.
- **Real memory (F4)**: the plan is in [memory.md](../design/memory.md). Steps S1 to S8 are done in
  the simulation. Next step: S9 (the documents).
- **Benchmark of one minute** (after F4, the owner, 2026-11-30): one ROM of the project that starts by
  itself, with no controller. It reads `$5F00` to find the 65816X. On a SNES or an emulator it skips
  the enhanced tests.
  - It measures loops in RAM and ROM, and 16-bit copies.
    It measures multiply and divide (5A22 and `WDM`), bytes
    of DMA in each picture, HDMA, the sprite limits, and Mode 7.
  - It shows a table on the screen: SNES mode, accelerated mode, and "not supported" for a missing
    part. Add the enhanced video when it exists.
  - Run the full minute on the board or on an emulator. The simulation runs a short form.
  - Write the results in [PERFORMANCE.md](../PERFORMANCE.md), section 7.
  - Today's reference: the loop of `tb/tb_speed.v` gives 5,256 passes in SNES mode and 11,911 in
    accelerated mode in one picture.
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
