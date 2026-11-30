# SNES timing: plan of phase F3

Status: phase F3 done. Date: 2026-11-30. A second, stronger model wrote the first version of this
plan from the code and from public documents. Phase F3 gives the processor the speed of the original,
adds an accelerated mode, and raises the frequency of the chip. Open work: [system.md](../progress/system.md).

## 1. Facts

| Short name | Source |
|---|---|
| A | <https://wiki.superfamicom.org/timing> |
| B | <https://snes.nesdev.org/wiki/Timing> |
| C | <https://wiki.superfamicom.org/memory-mapping> |
| D | <https://snes.nesdev.org/wiki/MMIO_registers> and <https://snes.nesdev.org/wiki/DMA_registers> |
| F | <https://problemkaputt.de/fullsnes.htm>, read only in parts |

"Master clocks" means periods of 21.47727 MHz (NTSC) or 21.28137 MHz (PAL).

| Fact | Value | Sources |
|---|---|---|
| Cycle without a memory access | 6 master clocks | A, B |
| Banks `$00-$3F`, `$80-$BF`: `$0000-$1FFF` | 8 | B, C |
| The same banks: `$2000-$3FFF` and `$4200-$5FFF` | 6 | B, C, D |
| The same banks: `$4000-$41FF` | 12 | A, C |
| The same banks: `$6000-$7FFF` | 8 | C only |
| Banks `$00-$3F` `$8000-$FFFF`, and banks `$40-$7F` | 8 | C, F |
| Banks `$80-$BF` `$8000-$FFFF`, and banks `$C0-$FF` | 6 with MEMSEL 1, else 8 | B, C, D, F |
| MEMSEL | bit 0 of `$420D`, 0 after reset | D, F. C says bit 1 |
| Memory refresh | the processor stops 40 master clocks in each line, near clock 536 | A, B |
| Exact place of the refresh | 538 in the first frame, then the multiple of 8 nearest 536 | A only |
| DMA | 8 master clocks for each byte | A, B, F |
| DMA, extra | 8 for each channel, 8 for the whole transfer, and the alignment to 8 | A only |
| HDMA, start of a frame | 18, and 8 or 24 for each direct or indirect channel | A only |
| HDMA, each line | 18, 8 for each active channel, 16 for each new address, 8 for each byte | A only |

No source gave these points: the place of the read and write strobes inside a cycle, and whether the
refresh stops a DMA.

## 2. Choices

| Choice | Decision |
|---|---|
| Master clock | an enable `mce` from a phase accumulator (`rtl/mclk_nco.v`), at any system clock |
| Who counts the master clocks | a bus unit in the 5A22, `rtl/s5a22_bus.v`. The line length 1364 is not a multiple of 8, so the picture counter cannot align a DMA |
| Long cycles | the bus unit holds `bus_wait` of the core until the master clocks of the address passed. The core does not change |
| DMA and HDMA | slots of 8 master clocks, in all modes |
| Refresh | in SNES mode only, at the next cycle boundary |
| Accelerated mode | `$2100-$21FF` and `$4000-$43FF` keep their length; the rest takes 3 clocks |
| Old tests | they run in SNES mode, with larger limits. A step changes an expected number only with its reason |

## 3. Questions of the owner

The owner asked to take the recommended answer (2026-11-29). Change an answer here before the step
that uses it.

| Question | Answer in use |
|---|---|
| Does "`bus_wait` = 0 in SNES mode" mean that no memory adds time to the 6, 8, or 12 clocks? | yes; a monitor of a bench checks it |
| Master clock on the board | the accumulator on the 25 MHz oscillator now; a PLL after the CI gives more than 30 MHz |
| Accelerated mode and `$5F02` | the choice of section 2; `$5F02` = 0 is the shortest cycle, other values wait for F8 |
| Refresh outside SNES mode | none |
| DMA speed in accelerated mode | 8 master clocks for each byte |
| Slower system tests in the CI | accepted; divide the long jobs |
| MEMSEL | bit 0 |

## 4. Steps

Each step is one branch with a green CI. Each one adds at least two faults that its tests must find.

| Step | Content | Done when |
|---|---|---|
| S1 | cut the false part of the slowest path: the written byte of the core from its registers, and the video memory address from `$2116-$2117` one clock later | all tests give the same results; `make pnr` gives a higher frequency |
| S2 | `mclk_nco.v`, the input `mce` of the system, the board top | the benches with `mce` 1 are equal; a bench counts the pulses for 25 MHz |
| S3 | `s5a22_bus.v` with the table of lengths, in its own bench; `sim/snes_speed.py` | each cycle of the processor vectors has the length of the table |
| S4 | the lengths on the system, `$420D`, the read data in a register, the DMA byte in a register | each cycle of the system programs has its length |
| S5 | accelerated mode | a loop is shorter with `$5F01` = 1; accesses to the video and I/O chips are not |
| S6 | DMA times | the processor stops for the time of the facts, from each start position |
| S7 | HDMA times | each write equals the model in value and master clock |
| S8 | refresh | one stop of 40 master clocks in each line |
| S9 | cut the path of the written byte; raise the floor of `syn/pnr_report.py`; documents | the CI passes with the new floor |

S3 can run beside S2. S6 to S8 need S4.

S4 gives a DMA byte 3 clocks: the byte stays in a register between its read and its write. The
benches check each processor cycle (`tb/speed_monitor.vh`). S4 also corrected the long jump of
`sim/asm.py`, which lost the bank. It moved `make mutation` to Icarus Verilog: on the Python
simulator it took 26 minutes.

S5: the extended mode is accelerated too. A cycle without a memory access takes 3 clocks also at an
address of the video and I/O chips. `$5F02` has no effect yet. `tb/tb_speed.v` counts 5,414 passes of
a loop in one picture in SNES mode, and 11,912 in accelerated mode.

S6: the processor stops after the cycle that follows the write of `$420B`. At the end, the stop
becomes a whole number of the cycle that waits, with 1 master clock at least. In accelerated mode the
processor goes on after the last byte. A channel that the HDMA takes ends; the next channel then
takes its 8 master clocks.

S7: a channel without a transfer takes no slot in the part of the transfers. The last active channel
that reads an end entry takes 8 master clocks for the one byte of its address, not 16 (a choice).
`sim/hdma_ref.py` gives the time of each work and of each write; the circuit equals it.

S8: the refresh stops the DMA because a slot ends only after it. A refresh lasts 40 master clocks, 5
slots, so the count of a slot does not need to stop. `tb/tb_speed.v` counts one stop in each line in
SNES mode and none in accelerated mode, and `tb/speed_monitor.vh` checks the length of each one. The
loop of the speed test now counts 5,256 passes in SNES mode, and 11,912 in accelerated mode. Since
step S1 of phase F4, a read of the cartridge takes 6 clocks in accelerated mode, and the loop counts
7,445 passes there. Since step S8 of that phase, a read buffer gives 3 clocks to a word that it
holds, and 7 clocks to another. The loop then counts 11,911 passes ([memory.md](memory.md)).

S9: the written byte of the processor goes through a register, so the write reaches the devices in
the second clock of its cycle. The floor of `syn/pnr_report.py` is 25 MHz. The roadmap asks two things
of phase F3. The cycle counts equal the vectors. No memory adds time to the 6, 8, or 12 master clocks
of a cycle: there is no slow memory yet.

S3 moved `$420D` to S4, where the system uses it. The counter of the master clocks since reset comes
with S6. A write without VDA and VPA takes 6 master clocks, as a cycle without a memory access; no
source gave this point.

## 5. Frequency

| Step | Frequency (`make pnr`) | Slowest path |
|---|---|---|
| before S1 | 20.84 MHz, 48.0 ns | work RAM, processor, address of the video memory |
| S1 | 24.64 MHz, 40.6 ns | ROM, processor, flags |
| S2 | 24.56 MHz | the same kind of path |
| S4 | 24.69 MHz, 40.5 ns | decode table, arithmetic of the written byte, work RAM |
| S5 | 24.98 MHz, 40.0 ns | the same kind of path |
| S6 | 23.97 MHz | the same kind of path |
| S7 | 24.41 MHz, 41.0 ns | decode table, arithmetic of the written byte, a register of the video part |
| S8 | not recorded | |
| S9 | 25.91 MHz, 38.6 ns | decode table, address unit, flags |
| P14 of the PPU plan, first run | 22.90 MHz, 43.7 ns | decode table, address unit, flags |
| P14, decode table in logic | 26.38 MHz, 37.9 ns | mode of the extensions, address unit, flags |
| S1 of phase F4 | 27.52 MHz, 36.3 ns | instruction register, processor, flags |

The first path was false: the processor never writes in the clock in which it takes a read byte. The
tool cannot know that, so S1 cut the path in the circuit. The board gives 25 MHz. The next cut is the
read data register of S4. The sources of the results are in [VERIFICATION.md](../VERIFICATION.md),
section 5.
