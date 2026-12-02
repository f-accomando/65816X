# Verification

## 1. Levels and commands

| Command | What it does | Needs |
|---|---|---|
| `make test` | full system with the Python simulator `sim/vsim.py` | Python 3 |
| `make mutation` | inserts faults in the RTL; fails if the test program on `tb_snes_plus` misses even one | iverilog |
| `make iverilog` | full system with Icarus Verilog, same values as `make test`, with the SDRAM and its model | iverilog |
| `make unit` | test for each module against a reference model (today: the video timing, the WRAM with 100,000 random cycles, the `WDM` unit with 20,000 operations, and the master clock enable, alone and in the board top) | iverilog |
| `make cpu-timing` | lengths of the processor cycles: `rtl/s5a22_bus.v` alone in each bank, region, and kind of cycle, in both speeds, with 3 patterns of `mce`; then the core with the unit on the vectors (`TIMING_CASES` for each opcode and mode), with both values of MEMSEL and in accelerated mode. `sim/snes_speed.py` checks each cycle | iverilog, Python 3 |
| `make cpu` | CPU only: one instruction for each vector, score in `build/cpu_score.txt`, pass list `tests/cpu_pass.txt`. It checks the cycle count and each bus cycle when the vectors give them. | iverilog |
| `make cpu-update` | same as above, and writes `tests/cpu_pass.txt` again | iverilog |
| `make synth` | ECP5 synthesis and budget check of the LFE5U-85F | yosys |
| `make ref-public SST=<folder>` | reference model against the public vectors | public vectors |
| `make cpu-public SST=<folder>` | CPU against the public vectors, score in `build/cpu_public_score.txt` | iverilog, public vectors |
| `make cpu-int` | interrupts: directed tests of the core (`tb/tb_cpu_int.v`), of the timer alone (`tb/tb_timer.v`), of the system NMI (`tb/tb_snes_nmi.v`), and of the timer IRQ (`tb/tb_snes_irq.v`) | iverilog |
| `make cpu-mutation` | inserts faults in the core, the interrupts, and the master clock enable; fails if the tests miss even one | iverilog |
| `make bus-mutation` | inserts faults in the bus unit; fails if `make cpu-timing` misses even one | iverilog |
| `make dma` | the stops of the processor for the DMA on the full system against `sim/dma_time.py`, with two patterns of `mce`, with the SDRAM; each refresh stop must hold 9 refreshes of the SDRAM | iverilog |
| `make dma-mutation` | inserts faults in the DMA times and the memory refresh; fails if `make dma` and the speed test miss even one | iverilog |
| `make ppu-unit` | video timing against a second description in `tb/tb_ppu_timing.v`: NTSC and PAL, interlace, overscan, 3 patterns of `mce`. Then 30,000 random register accesses against `sim/ppu_ref.py` (`sim/ppu_regs_run.py`, 3 fixed seeds). Part of `make unit` | iverilog |
| `make ppu` | scenes of `tests/ppu/` and background scenes of `sim/ppu_bgscenes.py` (made in `build/ppu/gen/`): the PPU against the reference model `sim/ppu_ref.py`, pixel by pixel, in parallel; pictures in `build/ppu/` | iverilog |
| `make ppu-update` | same as above, and writes the CRC lists of the scenes from the model | iverilog |
| `make ppu-mutation` | inserts faults in the PPU; fails if its benches miss even one | iverilog |
| `make synth-ppu` | synthesis of the PPU alone, for information; not part of `make check` | yosys |
| `make pnr` | synthesis of `rtl/board/ulx3s_top.v` and place and route for the ULX3S: resources, the highest frequency of each clock, and the slowest path; fails if the bit clock does not reach 125 MHz, or another clock 25 MHz | yosys, nextpnr-ecp5 |
| `make ppu-sys` | `tests/ppu_demo.asm` on the full system (DMA, mode 1, sprites, windows, HDMA): the picture equals `sim/ppu_ref.py` fed with the recorded writes; picture in `build/ppu-sys/` | iverilog |
| `make hdma` | the examples of `sim/hdma_ref.py`, and programs on the full system: each HDMA write (value, place, and master clock), the time of each work, and the registers equal the model; one picture equals `sim/ppu_ref.py` | iverilog |
| `make hdma-mutation` | inserts faults in the HDMA; the programs run without the picture part (`tb/ppu_stub.v`) and must fail. `HDMA_SHARD=<k>/<n>` runs one part | iverilog |
| `make demo` | the rules of the ROM loader, and a ROM of the project on the full system: each pixel equals the expected picture; picture in `build/demo/` | iverilog |
| `make demo-mutation` | inserts faults in the cartridge and in the DMA; fails if the demo misses one | iverilog |
| `make video` | the video output (`sim/video_run.py`). The picture behind the video timing of the SNES, with two clocks (`tb/tb_video.v`): NTSC, interlace, overscan, PAL, and PAL with the two settings, each pixel from the fourth picture, the sync signals, the lengths, and the lock; 2 more modes must set a flag. The DVI code against `sim/tmds_ref.py` (100,000 symbols), each colour at each brightness, the PLL and the pins, and 80 lines of the picture on the pins of the board top with the full system | iverilog |
| `make video-mutation` | inserts faults in the video output; fails if `make video` misses even one | iverilog |
| `make host` | the host port: its commands and random blocks with the SDRAM and its model (`tb/tb_host.v`, uneven serial edges); the program of the computer against a board written in Python (`sim/host_load_test.py`); the demo ROM from the serial line to the picture of the board top (`tb/tb_load.v`, `sim/load_run.py`) | iverilog, Python 3 |
| `make host-mutation` | inserts faults in the serial parts and the host port; fails if `tb/tb_host.v` misses even one | iverilog |
| `make boot` | the start from an SD card (`tb/tb_boot.v`, `sim/boot_run.py`): the board top with the card model `tb/sd_model.v` loads the demo ROM; the memory equals the image, and the picture equals the expected one; without a card the screen is red, with a wrong image yellow | iverilog |
| `make boot-mutation` | faults in the boot unit, the link to the card, and the program of the boot ROM: `make boot` must find each one | iverilog |
| `make cart` | the cartridge behind the memory port (`tb/tb_cart.v`): 40,000 random reads, mostly near the one before, while the memory takes requests at random and changes its latency from 3 to 7; in accelerated mode against a copy of the read buffer; resets that change the memory | iverilog |
| `make cart-mutation` | inserts faults in the port; fails if `make cart` misses even one | iverilog |
| `make sdram` | the model of the SDRAM (`tb/sdram_model.v`) against directed sequences (`tb/tb_sdram_model.v`): good ones give no error and the data; each wrong one gives its rule. Then the controller with the model (`tb/tb_sdram.v`): random requests of 1 to 16 words with byte masks, 200,000 for 32 MB (`SDRAM_OPS=<n>`) and 40,000 for 64 MB; each word, its clock, the pins, and the refreshes, free and in the windows of SNES mode. Then the arbiter (`tb/tb_mp_arb.v`) and the memory test of the board (`tb/tb_bist.v`): chips of 32 and 64 MB, and a chip with a changed bit | iverilog |
| `make sdram-mutation` | inserts faults in the model of the SDRAM, the controller, the arbiter, and the system with the SDRAM; fails if their tests miss even one | iverilog |
| `make bench-rom` | writes the benchmark ROM (`sim/bench_rom.py`, `tests/bench.asm`) to `build/bench/bench.sfc`, for the board or an emulator | Python 3 |
| `make bench` | the benchmark ROM on the full system with short measurements (`sim/bench_run.py`, `tb/tb_bench.v`), with the timed rows in 3 parts: the SNES column against the lengths of the cycles, some rows with the extensions hidden, the sprite limits, and the score against a second computation in Python | iverilog |
| `make bench-measure` | the benchmark with measurements of 30 pictures, one run for each row: values and scores in `build/bench/results.txt`; it takes more than 1 hour on 8 processors; not part of `make check` | iverilog |
| `make bench-mutation` | inserts faults in the program of the benchmark; fails if `make bench` misses even one | iverilog |
| `make run ROM=<file>` | one picture of a small LoROM in `build/run/`, for information; not part of `make check` | iverilog |
| `make manual-check` | the manual matches its sources (see `manuals/README.md`) | Python 3 |
| `make tables` | writes the generated tables of the new CPU core, and the boot ROM | Python 3 |
| `make tables-check` | the generated tables match `rtl/cpu/c816_tables.txt`, and `rtl/boot_rom.v` matches `tests/boot.asm` | Python 3 |
| `make check` | `tables-check`, `test`, `mutation`, `iverilog`, `unit`, `cpu`, `cpu-timing`, `bus-mutation`, `dma`, `dma-mutation`, `cpu-int`, `cpu-mutation`, `ppu`, `ppu-mutation`, `hdma`, `hdma-mutation`, `video`, `video-mutation`, `sdram`, `sdram-mutation`, `cart`, `cart-mutation`, `host`, `host-mutation`, `boot`, `boot-mutation`, `bench`, `bench-mutation`, `ppu-sys`, `demo`, `demo-mutation`, `synth`, `pnr`, `manual-check` | iverilog, yosys, nextpnr-ecp5 |

A bench of the system takes the SDRAM pins and the model from `tb/sdram_sim.vh`. A bench of the
board top takes them from `tb/board_sdram.vh`.

`tb/sdram_sim.vh` fails on a refresh outside the refresh stop in SNES mode. It accepts a refresh that
the controller sends in the last clock of the accelerated mode. That refresh appears on the pins one
clock after the change of the mode.

Keep `sim/vsim.py` while the RTL needs no parameters, `generate`, or `function`.
Do not shape the RTL for the mini simulator: the design would get worse.

### Tests in parallel

`make mutation`, `make cpu-mutation`, `make ppu-mutation`, and `make ppu` start several tests at the same time.
The default is one test for each processor. `SIM_JOBS=<n>` sets another number.
The result lines keep the order of the lists.

- Each fault of the CPU, the PPU, and the demo has its own folder, `build/mut/<cpu|ppu|demo>/<number>/`. The system faults stay in memory.
- The tests without a fault must pass before a runner prints a result.

### Order of the PPU fault tests

`make ppu-mutation` runs one test of one fault in each process. A test is one scene, the bench
`tb_ppu_timing`, or the random register accesses.

1. First, it runs all the tests without a fault.
2. Then each free process takes the next test of the open fault that has the fewest tests in progress.
3. When one test of a fault fails, the fault is found. No more tests start for it.
4. When few faults are open, their tests run in parallel.

The tests that probably find a fault come first. The bench comes first for a fault of the timing. The
register accesses come first for a fault of the registers or of the memories. For the other faults, the
scenes come first. The line of a found fault names the test that found it. A fault is missed only when
all its tests pass.

The directed scenes come before the random ones. The table `PPU_FIRST_SCENES` of
`sim/mutation_check.py` gives the scenes that start each of these two groups:

| Module of the fault | First scenes, the most probable first |
|---|---|
| `ppu_bgfetch` | the backgrounds: `m0` to `m6`, `mx`, and `mos`; in the random group, also `bg` and `bg5` |
| `ppu_bgpix` | `mos`, then the backgrounds |
| `ppu_mosaic` | `mos` |
| `ppu_m7` | `m7` |
| `ppu_prio` | `obj_prio`, `backdrop_bright`, `m7`, the backgrounds, the sprites, the backdrop |
| `ppu_obj`, `ppu_oam` | `obj_basic`, `backdrop_bright`, `obj_limit32`, `obj_limit34`, `obj_midwrite`, the other sprite and backdrop scenes |
| `ppu_win`, `ppu_winsel` | `win`, `cw`, `math` |
| `ppu_blend` | `math`, `cw`, `win` |
| `ppu_math` | `math`, `cw`, `backdrop`, `m5`, `m6` |

A family is the name before the first `_`, for example one video mode. The runner takes one scene of
each family in turn. All the other scenes follow. A module that is not in the table has no preference.
Therefore the table changes only the time to find a fault.

Words in the text of a fault put families before those of its module (`PPU_FIRST_BY_TEXT`): `mode 7`
gives `m7`; `mosaic` and `block` give `mos`; `interlace`, `pseudo`, and `$2133` give `il`, `objil`,
`pseudo`, and `ov`.

Rule: when you add a module or a family of scenes, add it to `PPU_FIRST_SCENES` and to this table.

`make video-mutation` runs the modes of one fault in turn, and stops at the first one that fails. The
table `VIDEO_FIRST_MODE` gives the first mode of each fault. When you add a video fault, add its mode.

### Parts of the PPU scenes and fault tests

`make ppu PPU_SHARD=<k>/<n>` runs each `n`-th scene, from the `k`-th. The `n` parts together are the
full list.

`make ppu-mutation PPU_SHARD=<k>/<n>` runs the part `k` of `n`. The part holds each `n`-th fault and
each `n`-th test without a fault, from the `k`-th. The `n` parts together are the full lists. The
result is good only if all the parts pass. Without `PPU_SHARD`, as in `make check`, the command runs
the full lists.

### CI jobs

The CI (`.github/workflows/ci.yml`) runs the same targets on each pull request and on each push to `main` and `claude/**`.
Its jobs run at the same time.

| Job | Targets | Artifacts |
|---|---|---|
| `system` | `tables-check`, `test`, `mutation`, `iverilog`, `demo`, `demo-mutation`, `ppu-sys`, `manual-check`, `synth` | `demo-picture`, `system-picture`, `manual`, `sintesi` |
| `mem` | `cart`, `cart-mutation`, `sdram`, `sdram-mutation` | none |
| `cpu` | `cpu`, `cpu-int`, `dma`, `dma-mutation` | `pagella-cpu` |
| `cpu-mut-core` | `sim/mutation_check.py --cpu` | none |
| `cpu-mut-sys` | `sim/mutation_check.py --irq`, `--nco` | none |
| `video` | `video`, `pnr` | `place-and-route` |
| `video-mut` | `video-mutation` | none |
| `unit` | `unit`, `cpu-timing`, `bus-mutation`, `hdma` | none |
| `hdma-mut` | `hdma-mutation` | none |
| `host` | `host`, `host-mutation` | none |
| `boot` | `boot`, `boot-mutation` | none |
| `bench` | `bench` | `benchmark` |
| `bench-mutation` | `bench-mutation` | none |
| `ppu` (2 jobs) | `ppu`, one part in each job | `ppu-pictures-0` to `ppu-pictures-1` |
| `ppu-mutation` (5 jobs) | `ppu-mutation`, one part in each job | none |

Put each target of `check` in exactly one job. The job `ppu-mutation` is a matrix: the number and the
count of its jobs give `PPU_SHARD`. To change the number of parts, change only the list `part`.
All jobs are in one run: `gh run watch <run id> --exit-status` waits for all of them.

## 2. Single sources

- `rtl/files.f`: list of the RTL sources. The Makefile, `sim/run_tests.py`, and `sim/mutation_check.py` read it.
  In the comments of this file, write no word that ends in `.v` (the Makefile filters with `%.v`).
- `tests/<program>.expect`: expected values. `sim/run_tests.py` and `sim/gen_tb.py` read it.
- `sim/ppu_scenes.py`: writes the scenes of `tests/ppu/` (fixed seed). A scene gives the register writes
  and their places. `tests/ppu/<name>.expect` holds one CRC32 for each line of the model picture.
- `sim/cpu_ref.py`: reference model of the CPU. `sim/cpu_vectors.py` makes the vectors from it
  (fixed seed). `tests/cpu_pass.txt`: opcodes and modes that must continue to pass.
- New check: add one line to the `.expect` file. New mutant: add one line to `MUTANTS`, `CPU_MUTANTS`, `PPU_MUTANTS`, or `DEMO_MUTANTS` in `sim/mutation_check.py`.

### Public vectors

Source: [SingleStepTests/65816](https://github.com/SingleStepTests/65816), MIT license, commit `307c63f`.
Each opcode has 10,000 vectors for native mode and 10,000 for emulation mode (`MVN` and `MVP` have 200). Keep the files outside
the repository, in `<folder>/v1/`. The 512 files of all opcodes take 2.6 GB.
`sim/cpu_sst.py` converts them. `SST_FLAGS` accepts `--limit N`, `--d0`, `--page1`, and `--bus`.
`--bus` adds the bus cycles of each vector, for a check cycle by cycle.
Only the adapter file `tb/cpu_adapt_c816.vh` reads the internal registers of the core.
The CI does not run these commands, because it does not have the files.

In emulation mode, the vectors start with any value in the high byte of S. The real chip holds it at 01,
and the expected results follow the chip. `--page1` changes the start value, for diagnosis only.

## 3. Rule for each change

Give each new function a check and at least one mutant. Run the targets that the change affects.
Before you close a task, get a green CI. The CI runs all the targets of `make check`.
Update the documents in `docs/`.

Trap: with `iverilog -g2012`, the word `ref` is reserved. Do not use it as an instance name.

## 4. Synthesis budget

`syn/budget.py` reads `build/stat.json` and compares it with the LFE5U-85F:

- equivalent LUT4: `LUT4 + 2 x CCU2C + 2 x TRELLIS_DPR16X4` (estimate before placement);
- `DP16KD` BRAM blocks and `MULT18X18D` multipliers;
- error above 256 `TRELLIS_DPR16X4`: a large memory went into logic instead of BRAM.

Check the device numbers in the script against the Lattice datasheet.

## 5. Results measured on 2026-11-30

In WSL (Ubuntu 26.04), with Icarus Verilog 12.0 and Yosys 0.52. After step S1 of phase F3, all
targets of the table ran again, except `mutation`, `demo-mutation`, `ppu-mutation`, `synth-ppu`,
`hdma-mutation`, and `pnr`. The CI runs these (run 46342336907, and the run of `main`).
Older results are in the git history of this file.

| Check | Result |
|---|---|
| `make test` | 106/106, and each processor cycle has its length; the program ends after 6,081 clocks (96 s) |
| `make mutation` | 25 of 25 faults found, with Icarus Verilog (9 s) |
| `make iverilog` | 106/106; 0 of 1,161 processor cycles with a wrong length |
| `make unit` | 0 differences: 28,123 accesses to the WRAM port and 20,000 operations of the `WDM` unit; the video timing passes; the PPU registers: 0 differences in 30,000 accesses; the master clock enable passes: 17,182 pulses in 20,000 clocks of the board |
| `make cpu` | 256 of 256 opcodes; 102,400 of 102,400 vectors |
| `make cpu-int` | the core test, the timer test (100 runs), the NMI test, and the timer IRQ test pass; `WDM MUL` 2 cycles, `WDM DIV` 11 cycles; the first NMI handler ends after 307,330 clocks; the speed test counts 5,256 passes in SNES mode and 11,911 in accelerated mode, with the read buffer (7,445 without it), 487 memory refreshes in 487 lines in SNES mode and none in 523 lines in accelerated mode, and 0 of 298,841 cycles have a wrong length |
| `make cpu-mutation` | 69 of 69 faults found: 33 of the core, 28 of the interrupts of the system, 8 of the master clock enable |
| `make ppu` | 373 scenes (5 of the backdrop; backgrounds: 22 directed and 70 random; sprites: 20 directed and 30 random; windows and colour math: 17 directed and 60 random; mosaic: 10 directed and 20 random; mode 7: 21 directed and 50 random; screen settings: 18 directed and 30 random), 0 differences of pixels and sprite flags; 2 scenes also with 2 other patterns of `mce` |
| `make cpu-timing` | 0 wrong lengths: 245,760 cycles of the bus unit alone, and 154,845 cycles of the core on 10,240 vectors in 3 modes |
| `make bus-mutation` | 16 of 16 faults found |
| `make dma` | 60 stops equal the model, with both patterns of `mce` (24 s) |
| `make dma-mutation` | 20 of 20 faults found, with the refresh and the memory port (273 s) |
| `make ppu-mutation` | 115 faults; the CI finds all of them (run 46342336907) |
| `make demo` | the loader rules pass; 0 pixel differences; picture 1 after 664,269 clocks |
| `make demo-mutation` | 3 of 3 faults found |
| `make synth-ppu` | PPU alone: 8523 equivalent LUT4 (Yosys 0.33; 9875 before `ppu_bgpix` cleanup), 36 `DP16KD`, 2 multipliers |
| `make bench` (2026-12-01) | the short benchmark passes: 32 sprites and 34 tiles in a line, scores 1010, 2135, and 2491 (1,112 s on 4 processors) |
| `make bench-mutation` (2026-12-01) | 12 of 12 faults found (1,630 s on 4 processors, with other simulations at the same time) |
| `make cart` | 40,000 reads of the ROM (4,222 from the buffer) and 9,611 other reads pass (9 s) |
| `make cart-mutation` | 12 of 12 faults found (77 s) |
| `make boot` | 129 sectors in 1,894,094 clocks, the memory equals the image, the picture is right; red and yellow screens as expected (199 s) |
| `make boot-mutation` | 13 of 13 faults found (286 s) |
| `make host` | the three parts pass; the demo ROM goes over the serial line in 3,919 bytes and gives its picture (145 s) |
| `make host-mutation` | 10 of 10 faults found (435 s) |
| `make sdram` | 29 checks of the model pass; the controller passes 200,000 requests for 32 MB and 40,000 for 64 MB (45 s) |
| `make sdram-mutation` | all faults found: 8 of the model, 10 of the controller, 4 of the arbiter, 4 of the memory test, 3 of the system with the SDRAM (214 s) |
| `make video` | 11 modes pass; the 5 picture modes check 921,600 to 1,228,800 pixels each; 100,000 DVI symbols, 524,284 pixels at all brightnesses, 4,989 symbols on the pins, and 51,200 pixels on the pins of the board top (229 s) |
| `make video-mutation` | 27 of 27 faults found (635 s) |
| `make ppu-sys` | one picture of the full system, 0 pixel differences; 33,824 bytes of DMA; about 40 s |
| `make pnr` | 2026-12-02 (nextpnr 0.6, yosys 0.33): the system 27.23 MHz, the pixel clock 66.13 MHz, the bit clock 256.87 MHz. 17,908 of 83,640 `TRELLIS_COMB` (21%), 3,726 flip-flops, 107 `DP16KD`, 3 multipliers |
| `make hdma` | 26 examples of the reference model pass; 12 programs on the system give equal HDMA writes, times, and registers, and one gives the same picture |
| `make hdma-mutation` | 31 of 31 faults found (461 s) |
| `$div` and `$mod` cells before mapping | none |
| equivalent LUT4 (`make synth`) | 13946 (17% of the 85F, Yosys 0.33) |
| `DP16KD` | 129 (62% of the 85F); the decode table is in logic since step P14 |
| `MULT18X18D` | 3 |
| `TRELLIS_FF` | 3002 |
| `TRELLIS_DPR16X4` | 83 |

### Duration of the fault tests

Measured on one computer with 8 processors (4 cores), with no other test at the same time.
"Before" means the runners that took one fault at a time.

| Command | Before | Faults in parallel |
|---|---|---|
| `make mutation` | 351 s | 149 s |
| `make cpu-mutation` | 175 s | 81 s |
| `make ppu-mutation` | 704 s | 483 s |

These times are from before step P5. The bench `tb_ppu_timing` is the longest single test: 3 to 5 minutes
alone, 434 s beside 7 other tests.

### Duration of `make ppu-mutation` after step P5

Step P5 added 40 scenes and 9 faults. The runner then gave one process to each fault. The scenes of the
modes 2 to 6 came after 57 other scenes. Eight faults of these modes took 1247 to 1412 s each, and they
ran their scenes one at a time. With the new order, a directed scene of the mode finds six of them.
A random scene, soon after the directed scenes, finds the other two.

| Command, on the same computer | Before the new order | After |
|---|---|---|
| `make ppu-mutation`, 8 processors | 2006 s | 1197 s |
| `make ppu-mutation PPU_SHARD=1/3`, 4 processors | no parts | 408 s |
| `make ppu-mutation PPU_SHARD=2/3`, 4 processors | no parts | 244 s |
| `make ppu-mutation PPU_SHARD=3/3`, 4 processors | no parts | 328 s |
| `make ppu`, 4 processors | not changed | 308 s |

Measured on 2026-11-28 and 2026-11-29, with no other test at the same time. `taskset -c 0-3` limits the
runner to 4 processors, as on GitHub. Part 1 holds the bench without a fault.

### Public vectors

All vectors, with the cycle and bus checks.

| Run | Result |
|---|---|
| `make ref-public` (reference model, after step C5) | 0 of 5,080,400 vectors differ, cycles included |
| `make cpu-public SST_FLAGS="--bus"` (after step S1 of phase F3) | **256 of 256 opcodes**; 5,080,400 of 5,080,400 vectors; 0 cycle differences |

The public vectors also ran with the bus unit (step S3 of phase F3). First
`make cpu-public SST_FLAGS="--bus --limit 100"`, then `make cpu-timing TIMING_VEC=build/sst_vectors.txt`.
All 51,200 vectors pass with both values of MEMSEL. No cycle of 3,313,240 has a wrong length (359 s).

The comparisons found three errors during the development. All are fixed.

- Reference model: the high byte of S in emulation mode.
- Reference model: a read of the second byte of `WDM`.
- Core: a second IRQ right after the entry of the first one.

### CI on GitHub

Before the parallel jobs, one job took 17 minutes (run 46172598056). The longest steps were
`ppu-mutation` (6 min 15 s), `mutation` (4 min 7 s), `unit` (2 min 7 s), and `cpu-mutation` (1 min 47 s).
With the parallel jobs, a run takes 5 min 22 s (run 46189606461) and 5 min 19 s (run 46190108908),
before step P5. The time of each job in these two runs:

| Job | Seconds |
|---|---|
| `ppu-mutation` | 317 and 316 |
| `system` | 216 and 174 |
| `unit` | 182 and 189 |
| `ppu` | 122 and 157 |
| `cpu` | 129 and 101 |

Step P5 added 40 scenes and 9 faults. A run then takes 23 min (runs 46193751427 and 46195754700).
The job `ppu-mutation` takes 1391 and 1375 seconds. The other jobs take at most 246 seconds.

Step P6 added 50 scenes and 18 faults, and used 5 parts. Two runs of 2026-11-29 took 10 min 7 s
(run 46215988740) and 11 min 45 s (run 46216807577). The time of the longest jobs:

| Job | Seconds |
|---|---|
| `ppu-mutation`, 5 parts | 346 to 602, and 594 to 702 |
| `ppu` | 432 and 420 |
| `system` | 262 and 342 |

Rule: if a job of `ppu-mutation` takes more than 6 min, add parts. Step P7 added 76 scenes and 18
faults, and raised the number of parts to 12. A run then took 19 min 8 s (run 46229145330). One job
took 1143 s: no directed scene found the fault "mode 4 ignores bit 15 of the offset". The directed
scenes with an offset table did not set `$2109`, so the PPU did not read their table. They set it now,
and two of them find the fault. The scenes of `ppu` now have 2 parts, and the faults 15 parts.

Step P8 added 30 scenes and 11 faults. The PPU alone went from 4050 to 4952 equivalent LUT4. The
changed modules grow by less than 100 LUT4 when each one is synthesized alone. The rest comes from
the mapping of the whole unit; the cause is not known.

With 2 and 15 parts, three runs of 2026-11-29 gave these times. Two of them are of the same commit.
The time of one job changes much from run to run.

| Job | 46231009624 | 46235584317 | 46236428135 |
|---|---|---|---|
| whole run | 17 min 39 s | 11 min 13 s | 17 min 22 s |
| `ppu-mutation`, 15 jobs, seconds | 154 to 1054 | 155 to 669 | 148 to 1038 |
| `ppu`, 2 jobs, seconds | 364 and 355 | 553 and 353 | 368 and 479 |
| `system`, seconds | 332 | 337 | 364 |
| `unit`, seconds | 176 | 242 | 240 |
| `cpu`, seconds | 139 | 174 | 134 |

Then the PPU fault tests got the order by module of section 1. One run of `main` with this order and
253 scenes took 9 min 15 s (run 46257756007). The 15 jobs of `ppu-mutation` took 131 to 464 s.
The 2 jobs of `ppu` took 551 and 425 s.

Step P9 added 70 scenes and 14 faults. The workflow now has 4 jobs
of `ppu` and 13 of `ppu-mutation`. Two runs of step P9 then took 16 min 9 s (run 46259621926) and
14 min 28 s (run 46261019361). The longest job of `ppu-mutation` took 964 and 863 s. Faults of mode 7
and of the mosaic in `ppu_top` had no first scenes. Since step P10, the words of a fault also choose
its first scenes (`PPU_FIRST_BY_TEXT`).

The run after step P12 (run 46318958931) took 12 min 53 s. The job `unit`, with the HDMA targets,
took 768 s. The job `system` took 566 s and `cpu` 526 s. The jobs of `ppu-mutation` took 251 to
572 s, and the jobs of `ppu` 292 to 438 s.

The trial run of step S1 of phase F3 (run 46342336907) took 15 min 52 s. The job `cpu` took 949 s,
`system` 604 s, and `unit` 536 s. The jobs of `ppu-mutation` took 264 to 788 s, and the jobs of `ppu`
297 to 535 s. The run of `main` after step S2 (run 46349451589) took 20 min 44 s; the job `cpu` took
1239 s, of which `cpu-mutation` took 898 s.

### Order by module, measured on single faults

Each row runs one fault with the runner, 4 processes on the processors 0 to 3 (`taskset -c 0-3`). It
stops at the first test that fails. "Tests" counts the tests that started. Measured on 2026-11-29 in
WSL. Other test runs used the same computer at the same time, so the seconds are higher than on a free
computer. Compare the tests first.

| Fault | Module | Tests, before and after | Seconds, before and after |
|---|---|---|---|
| layer 3 priority bit of mode 1 ignored | `ppu_prio` | 57 and 9 | 661 and 110 |
| 33 sprites on a line | `ppu_obj` | 51 and 6 | 421 and 44 |
| black screen ignored by the tile fetch | `ppu_obj` | 54 and 23 | 938 and 526 |
| sprite order reversed | `ppu_obj` | 14 and 4 | 107 and 87 |
| the left pixel adds the wrong main pixel | `ppu_math` | 49 and 18 | 743 and 470 |
| half with an empty sub screen | `ppu_math` | 38 and 14 | 483 and 130 |
| an empty window 2 holds pixels | `ppu_win` | 37 and 12 | 279 and 147 |
| gap between the two tile tables ignored | `ppu_obj` | not measured and 22 | not measured and 283 |
| time flag at 34 tile lines | `ppu_obj` | not measured and 19 | not measured and 159 |
| 35 tile lines on a line | `ppu_obj` | not measured and 8 | not measured and 83 |
| tile fetch reads during a write | `ppu_obj` | not measured and 10 | not measured and 73 |
| backdrop taken from CGRAM word 1 | `ppu_prio` | not measured and 4 | not measured and 20 |

The first 7 faults have both values. Together they need 300 tests before and 86 after, in 3632 and
1513 seconds. The load of the computer was from 4 to 15 and changed between the two runs of a fault.

For the other faults, only one finding scene is known: the scene of the log of run 46236428135. For
the 58 faults that a scene found, the sum of the positions of these scenes goes from 1138 to 480. This
sum is computed from the two orders. No test measured it. The CI log gives the first test that failed,
so another scene can find a fault earlier.

The CI runs on `ubuntu-24.04` with Icarus Verilog 12.0 and Yosys 0.33. The simulation and CPU
results are equal to the local results. The synthesis counts differ: after step C6, Yosys 0.33
counts 7277 equivalent LUT4 against 5411 for Yosys 0.52. Before step C6, with combinational
dividers, the counts were 13307 and 5876. The cause of the difference is not investigated.
Quote each LUT count with the yosys version.

### Slowest path (2026-11-30, after step S7 of phase F4)

The slowest path takes 39.5 ns: 12.7 ns of logic and 26.8 ns of routing (run 46500681829). It starts
at the mode register of `rtl/ext_regs.v`. It goes through the processor core, with the address unit
and the ALU, and ends at the flags. After step S1 it took 36.3 ns. The frequency of each step is in
[PERFORMANCE.md](PERFORMANCE.md), section 6.

The system reaches 25.30 MHz: 1% above the 25 MHz that `make pnr` asks. A change of the design moves
the result by some MHz, also when it does not touch this path. Thus the next change of the logic can
make `make pnr` fail. Cut the path before it.

## 6. Not verified

- Interrupt timing against a real chip, the reset sequence, and `ABORT`.
- `make pnr` on the computer of the owner (nextpnr is not installed there).
- The pin file of the board on a board.
- The partial values of the 5A22 multiplier and divider against a real chip.
- The rule that the HDMA does not take the bus between the read and the write of a DMA byte. With
  the positions of the HDMA of today, no test can reach that case.
- Operation on a real board.
- The host port on a board, and `sim/host_load.py` with a real serial port.
- The SDRAM on the board: the clock through `ODDRX1F`, the data pins, the pin file, and the memory
  test. The benches of the board use the model and a short test.
- The model of the SDRAM against a real chip. Its times are estimates
  ([design/memory.md](design/memory.md), section 1).
- The video output on a monitor, and the picture of the board on a screen.
- The values of the PLL, the cell `ODDRX1F`, and the pins of the connector on a board. The
  simulation uses models of the two cells (`tb/ecp5_models.v`).
- The synchronizers and the Gray code between the two clocks of the video output. The simulation has
  no delays: it cannot find a missing register between the clocks.
- No picture was compared with a real console. Three pictures of one game were compared with one
  emulator ([design/ppu-plan.md](design/ppu-plan.md), section 1.5, step P9).
