# Roadmap

Each phase depends on the previous one, unless the table says otherwise. To close a phase, verify its
criterion and get a green CI.

| Phase | Status | Content | Verifiable completion | Risks |
|---|---|---|---|---|
| F1b | Done | Minimal board top, ULX3S pin file, nextpnr in the CI for the 85k | placement report with maximum frequency | license of the imported pin file |
| F2 | Done | NMI/IRQ/BRK/COP interrupts, all opcodes, signal for an unimplemented opcode (`dbg_illegal`), subfolders in `rtl/` | CPU-only harness in iverilog: vectors for all 256 opcodes in native and emulation mode | license and download of the vectors (SingleStepTests) |
| F3 | Done | SNES timing: one clock with enable, 6/8/12 cycles, `bus_wait`, accelerated mode | cycle counts equal to the vectors; `bus_wait = 0` in SNES mode | reachable frequency |
| F4 | Done in sim (board open) | Real memory: `mp_*` port, SDRAM controller and arbiter, ROM from SD or UART, boot ROM | `make check` with an SDRAM model; memory test on the board | SDRAM timing, license of the model |
| F5 | Done in sim (monitor open) | PPU modes 0-7, OAM, CGRAM, HDMI output | simulation images equal to the expected images | LUT budget, VRAM bandwidth |
| F6 | Done in sim (board untested) | SPC700 and S-DSP (`rtl/apu/`: core, 64 KB ARAM, IPL ROM, 8-voice BRR/ADSR/4-tap/noise/echo S-DSP, 4-bit DAC on ULX3S jack) | SPC700 vectors; audio compared with the expected audio | boot handshake of the games |
| F7 | Done in sim | Compatibility: cycle-correct DMA and HDMA, LoROM/HiROM/ExHiROM mappers, 32 KB SRAM, DMA WRAM <-> `$2180` guard | public test ROMs with the expected result | edge cases (public test ROMs) |
| F8 | Done in sim | Extensions: `WDM` math (`MUL`/`DIV`/`MAC`/`R0-R7`/`DOT3`/`CROSS3`/`MUL32`/`DIV32`/`ADD32`/`SUB32`), `$5F02` speed divider, sequential ROM prefetch (`$5F01 = 2`), advanced DMA | one test and one mutant for each | hardware test on board |
| F9 | Done in sim | PPU+ toon 3D (`rtl/ppup/`: `$5F40-$5F7F`, FIFO, scan-out, compositor, ADMA, band Z/outline, toon shader, rasterizer, vertex 3x4) | `tb_ppup`, scenes, `make test`, `make iverilog` | SDRAM bandwidth on board |
| F10 | Done in sim | Second core (`rtl/dual_core.v`: `$5F80-$5F9F`, 4 KB RAM, mailboxes, 8 semaphores), 2 KB I-cache (`rtl/icache.v`), 16-voice 44.1 kHz audio (`$5FA0-$5FA3`) | `tb_dual`, `make unit`, `make test`, `make synth` | LUT/BRAM fit on 85F (CI) |

## Current order: CPU first

The CPU steps C1-C6 and C7a are done. They covered phase F1 (sequential dividers), phase F2, the
part of F3 about internal cycles, and the first signed extensions of F8. The rest of C7 waits for
the owner ([design/cpu-extensions.md](design/cpu-extensions.md)). Phases F1b and F3 are done
(2026-11-30): the SNES timing and the accelerated mode ([design/snes-timing.md](design/snes-timing.md)).
Phase F4 is done in the simulation (2026-11-30). The cartridge ROM is in the SDRAM. A host port and
a boot ROM load it, from a computer or from an SD card. A read buffer serves the accelerated mode
([design/memory.md](design/memory.md)). Its tests on the board are open (steps B1 to B4).
The system reaches 27.23 MHz on the chip, 9% above the clock of the board.
The video output of steps P13 and P14 of the PPU plan works in the simulation and passes place and
route. No monitor has shown it.

## Next steps

1. Owner decisions on the PPU plan. The owner approved the extensions R0-R7, DOT3, and CROSS3 (C7b)
   on 2026-11-30.
2. Load the design into the board and look at a monitor (the open part of step P14 of
   [design/ppu-plan.md](design/ppu-plan.md)). Do the memory tests of phase F4 (steps B1 to B4 of
   [design/memory.md](design/memory.md)). The owner does these tests.

Speed, resources, and their history are in [PERFORMANCE.md](PERFORMANCE.md).

## Host port

A host port in the FPGA loads ROMs, starts and stops the processor, and writes and reads the memory.
It follows the proposal for a standalone machine ([design/memory.md](design/memory.md), section 4,
question 7 of HANDOFF). Its link is the USB serial of the board. An SPI link for a Raspberry Pi
stays possible. Tell the project if you want the Raspberry in control instead.
