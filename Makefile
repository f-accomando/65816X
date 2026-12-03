# 65816X - comandi principali
PY ?= python3
IVERILOG ?= iverilog
VVP ?= vvp
YOSYS ?= yosys

RTL := $(filter %.v,$(shell cat rtl/files.f))
# the system with the SDRAM and its model: rtl/sdram.f takes the place of the block memory
SDRAM_RTL := $(filter-out rtl/sys_mem_bram.v,$(RTL)) $(filter %.v,$(shell cat rtl/sdram.f)) tb/sdram_model.v

.PHONY: test mutation cpu-mutation cpu-int rom iverilog unit ppu-unit ppu ppu-update ppu-mutation hdma hdma-mutation ppu-sys pnr synth-ppu demo demo-mutation run cpu cpu-run cpu-timing bus-mutation dma dma-mutation video video-mutation sdram sdram-mutation cart cart-mutation host host-mutation boot boot-mutation bench-rom bench bench-measure bench-mutation cpu-update cpu-public ref-public tables tables-check synth manual manual-check check clean

# Collaudo con il mini simulatore Python (nessuna dipendenza esterna)
test:
	$(PY) sim/run_tests.py

# Verifica che il collaudo scopra guasti introdotti di proposito nell'RTL
mutation: rom.hex build/checks.vh
	$(PY) sim/mutation_check.py

# Interrupts: reset, NMI, IRQ, BRK, RTI, WAI, STP in the core, and the NMI of the system
# (directed tests; the public vectors do not cover the interrupt inputs)
cpu-int: rom.hex
	mkdir -p build
	$(IVERILOG) -g2012 -s tb_cpu_int -o build/tb_cpu_int.vvp $(RTL) tb/tb_cpu_int.v
	$(VVP) -n build/tb_cpu_int.vvp
	$(IVERILOG) -g2012 -s tb_timer -o build/tb_timer.vvp rtl/s5a22_timer.v tb/tb_timer.v
	$(VVP) -n build/tb_timer.vvp
	$(PY) sim/asm.py tests/nmi_program.asm build/nmi.hex
	$(IVERILOG) -g2012 -s tb_snes_nmi -o build/tb_snes_nmi.vvp $(RTL) tb/tb_snes_nmi.v
	$(VVP) -n build/tb_snes_nmi.vvp
	$(PY) sim/asm.py tests/irq_program.asm build/irq.hex
	$(IVERILOG) -g2012 -s tb_snes_irq -o build/tb_snes_irq.vvp $(RTL) tb/tb_snes_irq.v
	$(VVP) -n build/tb_snes_irq.vvp
	$(PY) sim/asm.py tests/speed_program.asm build/speed.hex
	$(IVERILOG) -g2012 -I tb -s tb_speed -o build/tb_speed.vvp $(RTL) tb/tb_speed.v
	$(VVP) -n build/tb_speed.vvp +speed=build/speed_modes.txt
	$(PY) sim/snes_speed.py build/speed_modes.txt

# Faults in the new core: the CPU test bench must find each one (needs iverilog)
cpu-mutation: rom.hex
	mkdir -p build
	$(PY) sim/asm.py tests/nmi_program.asm build/nmi.hex
	$(PY) sim/asm.py tests/irq_program.asm build/irq.hex
	$(PY) sim/mutation_check.py --cpu
	$(PY) sim/mutation_check.py --irq
	$(PY) sim/mutation_check.py --nco

# Assembla il programma di collaudo in rom.hex (letto da cart_rom.v con $$readmemh)
rom: rom.hex
rom.hex: tests/test_program.asm sim/asm.py
	$(PY) sim/asm.py tests/test_program.asm rom.hex

build/checks.vh: tests/test_program.expect tests/test_program.asm sim/gen_tb.py sim/run_tests.py
	$(PY) sim/gen_tb.py build/checks.vh

# Simulazione con Icarus Verilog: stessi controlli di "make test"
iverilog: rom.hex build/checks.vh
	$(IVERILOG) -g2012 -DSDRAM -I build -I tb -s tb_snes_plus -o build/sim.vvp $(SDRAM_RTL) tb/tb_snes_plus.v
	$(VVP) -n build/sim.vvp +speed=build/speed_system.txt
	$(PY) sim/snes_speed.py build/speed_system.txt --sdram

# Test per modulo con Icarus Verilog (confronto con i modelli di riferimento in tb/)
unit: ppu-unit rom.hex
	mkdir -p build
	$(IVERILOG) -g2012 -o build/tb_wram.vvp rtl/wram.v tb/wram_ref.v tb/tb_wram.v
	$(VVP) -n build/tb_wram.vvp
	$(IVERILOG) -g2012 -s tb_c816_ext -o build/tb_c816_ext.vvp rtl/cpu/c816_ext.v tb/tb_c816_ext.v
	$(VVP) -n build/tb_c816_ext.vvp
	$(IVERILOG) -g2012 -I tb -s tb_nco -o build/tb_nco.vvp $(BOARD_RTL) tb/ecp5_models.v tb/sdram_model.v tb/tb_nco.v
	$(VVP) -n build/tb_nco.vvp
	$(IVERILOG) -g2012 -s tb_spc700 -o build/tb_spc700.vvp rtl/apu/spc700_ipl.v rtl/apu/spc700.v rtl/apu/sdsp.v rtl/apu/apu_top.v tb/tb_spc700.v
	$(VVP) -n build/tb_spc700.vvp
	$(IVERILOG) -g2012 -s tb_audio_dac -o build/tb_audio_dac.vvp rtl/board/audio_dac.v tb/tb_audio_dac.v
	$(VVP) -n build/tb_audio_dac.vvp
	$(IVERILOG) -g2012 -s tb_ppup -o build/tb_ppup.vvp rtl/ppup/ppup_fifo.v rtl/ppup/ppup_regs.v rtl/ppup/ppup_scanout.v rtl/ppup/adma.v rtl/ppup/ppup_shade.v rtl/ppup/ppup_band.v rtl/ppup/ppup_raster.v rtl/ppup/ppup_vertex.v rtl/ppup/ppup_top.v tb/tb_ppup.v
	$(VVP) -n build/tb_ppup.vvp
	$(IVERILOG) -g2012 -s tb_dual -o build/tb_dual.vvp rtl/cpu/c816_decode.v rtl/cpu/c816_ucode.v rtl/cpu/c816_seq.v rtl/cpu/c816_regs.v rtl/cpu/c816_alu.v rtl/cpu/c816_addr.v rtl/cpu/c816_ext.v rtl/cpu/c816_core.v rtl/dual_core.v rtl/icache.v rtl/apu/spc700_ipl.v rtl/apu/spc700.v rtl/apu/sdsp.v rtl/apu/apu_top.v tb/tb_dual.v
	$(VVP) -n build/tb_dual.vvp
	$(PY) sim/test_asm.py

# Unit tests of the PPU (needs iverilog): the timing against the description in its bench, and
# random register accesses against the reference model
ppu-unit:
	mkdir -p build
	$(IVERILOG) -g2012 -s tb_ppu_timing -o build/tb_ppu_timing.vvp rtl/ppu/ppu_timing.v tb/tb_ppu_timing.v
	$(VVP) -n build/tb_ppu_timing.vvp
	$(PY) sim/ppu_regs_run.py

# PPU_SHARD=<k>/<n> runs only the part k of n of "ppu" and of "ppu-mutation". The CI runs all the
# parts, each in its own job.
PPU_SHARD ?=

# Scenes of the PPU: the RTL against the reference model, pictures in build/ppu (needs iverilog)
ppu:
	$(PY) sim/ppu_run.py $(if $(PPU_SHARD),--shard $(PPU_SHARD))

# writes the CRC lists of the scenes from the model: check the difference before you keep it
ppu-update:
	$(PY) sim/ppu_run.py --update

# One picture of the full system, with DMA and HDMA, against sim/ppu_ref.py (needs iverilog).
ppu-sys: rom.hex
	$(PY) sim/ppu_sys.py

# HDMA on the full system against sim/hdma_ref.py (needs iverilog).
hdma: rom.hex
	$(PY) sim/hdma_ref_test.py
	$(PY) sim/hdma_run.py

hdma-mutation: rom.hex
	$(PY) sim/mutation_check.py --hdma $(if $(HDMA_SHARD),--shard $(HDMA_SHARD))

# Faults in the PPU: its benches must find each one (needs iverilog).
ppu-mutation:
	$(PY) sim/mutation_check.py --ppu $(if $(PPU_SHARD),--shard $(PPU_SHARD))

# The demo ROM on the full system: the picture must equal the expected one (needs iverilog)
demo:
	$(PY) sim/demo_check.py

# Faults that the demo must find
demo-mutation:
	$(PY) sim/mutation_check.py --demo

# Run a small LoROM (up to 64 KB) on the full system and draw one picture (needs iverilog)
FRAMES ?= 3
run:
	@test -n "$(ROM)" || { echo "use: make run ROM=<file.sfc> [FRAMES=<n>]"; exit 2; }
	$(PY) sim/snes_run.py "$(ROM)" --frames $(FRAMES)

# Banco di prova della sola CPU: pagella in build/cpu_score.txt (vedi docs/VERIFICATION.md)
build/cpu_vectors.txt: sim/cpu_vectors.py sim/cpu_ref.py
	$(PY) sim/cpu_vectors.py $@

CPU_VVP := build/tb_cpu.vvp
CPU_PASS := tests/cpu_pass.txt
CPU_RES := build/cpu_results.txt
CPU_SCORE := build/cpu_score.txt

$(CPU_VVP): $(RTL) rtl/files.f tb/tb_cpu.v tb/cpu_adapt_c816.vh
	mkdir -p build
	$(IVERILOG) -g2012 -s tb_cpu -I tb -o $@ $(RTL) tb/tb_cpu.v

cpu-run: build/cpu_vectors.txt $(CPU_VVP)
	$(VVP) -n $(CPU_VVP) +vec=build/cpu_vectors.txt +out=$(CPU_RES)

cpu: cpu-run
	$(PY) sim/cpu_score.py $(CPU_RES) $(CPU_SCORE) --passlist $(CPU_PASS)

# riscrive l'elenco di cio' che passa: guardare la differenza prima di tenerla
cpu-update: cpu-run
	$(PY) sim/cpu_score.py $(CPU_RES) $(CPU_SCORE) --passlist $(CPU_PASS) --update

# Lengths of the processor cycles (phase F3): the bus unit alone in each region, then the core with
# the bus unit on the vectors. sim/snes_speed.py checks each cycle. TIMING_CASES = vectors for each
# opcode and mode; TIMING_VEC = another vector file, for example the public ones of "cpu-public"
TIMING_CASES ?= 20
TIMING_VEC ?= build/cpu_timing_vectors.txt

build/cpu_timing_vectors.txt: sim/cpu_vectors.py sim/cpu_ref.py
	$(PY) sim/cpu_vectors.py $@ $(TIMING_CASES)

cpu-timing: build/cpu_timing_vectors.txt
	mkdir -p build
	$(IVERILOG) -g2012 -s tb_bus_speed -o build/tb_bus_speed.vvp rtl/s5a22_bus.v tb/tb_bus_speed.v
	$(VVP) -n build/tb_bus_speed.vvp +log=build/bus_speed.txt
	$(PY) sim/snes_speed.py build/bus_speed.txt --regions
	$(IVERILOG) -g2012 -s tb_cpu -DBUS_UNIT -I tb -o build/tb_cpu_timing.vvp $(RTL) tb/tb_cpu.v
	$(VVP) -n build/tb_cpu_timing.vvp +vec=$(TIMING_VEC) +out=build/timing0.txt +speed=build/speed0.txt +memsel=0
	$(VVP) -n build/tb_cpu_timing.vvp +vec=$(TIMING_VEC) +out=build/timing1.txt +speed=build/speed1.txt +memsel=1
	$(VVP) -n build/tb_cpu_timing.vvp +vec=$(TIMING_VEC) +out=build/timing2.txt +speed=build/speed2.txt +fast=1
	$(PY) sim/cpu_score.py build/timing2.txt build/timing_score.txt --passlist $(CPU_PASS)
	$(PY) sim/cpu_score.py build/timing0.txt build/timing_score.txt --passlist $(CPU_PASS)
	$(PY) sim/cpu_score.py build/timing1.txt build/timing_score.txt --passlist $(CPU_PASS)
	cat build/speed0.txt build/speed1.txt build/speed2.txt > build/speed.txt
	$(PY) sim/snes_speed.py build/speed.txt --regions

# Times of the DMA on the full system (needs iverilog)
dma: rom.hex
	$(PY) sim/dma_time.py

# The SDRAM: the model of the chip against directed sequences, then the controller with the model,
# for 32 MB (SDRAM_OPS=<n> requests, 200,000 without it) and 64 MB, the arbiter, and the memory test
# of the board (needs iverilog)
sdram:
	mkdir -p build
	$(IVERILOG) -g2012 -s tb_sdram_model -o build/tb_sdram_model.vvp tb/sdram_model.v tb/tb_sdram_model.v
	$(VVP) -n build/tb_sdram_model.vvp
	$(IVERILOG) -g2012 -s tb_sdram -o build/tb_sdram.vvp rtl/sdram_ctrl.v tb/sdram_model.v tb/tb_sdram.v
	$(VVP) -n build/tb_sdram.vvp $(if $(SDRAM_OPS),+ops=$(SDRAM_OPS))
	$(IVERILOG) -g2012 -DSDRAM64 -s tb_sdram -o build/tb_sdram64.vvp rtl/sdram_ctrl.v tb/sdram_model.v tb/tb_sdram.v
	$(VVP) -n build/tb_sdram64.vvp +ops=40000
	$(IVERILOG) -g2012 -s tb_mp_arb -o build/tb_mp_arb.vvp rtl/mp_arb.v tb/tb_mp_arb.v
	$(VVP) -n build/tb_mp_arb.vvp
	$(IVERILOG) -g2012 -s tb_bist -o build/tb_bist.vvp rtl/sdram_bist.v rtl/mp_arb.v rtl/sdram_ctrl.v tb/sdram_model.v tb/tb_bist.v
	$(VVP) -n build/tb_bist.vvp

# Faults in the model of the SDRAM, in its controller, and in the arbiter: "make sdram" must find
# each one. Then faults of the system with the SDRAM: the DMA test must find each one
sdram-mutation: rom.hex
	$(PY) sim/mutation_check.py --sdram

# The cartridge behind the memory port, with a memory of changing latency (needs iverilog)
cart: rom.hex
	mkdir -p build
	$(IVERILOG) -g2012 -s tb_cart -o build/tb_cart.vvp rtl/cart_map.v rtl/mp_bram.v tb/tb_cart.v
	$(VVP) -n build/tb_cart.vvp

# Faults in the cartridge port: "make cart" must find each one
cart-mutation: rom.hex
	$(PY) sim/mutation_check.py --cart

apu-mutation:
	$(PY) sim/mutation_check.py --apu

# The host port of a computer: the serial protocol with the SDRAM, the program of the computer, and
# the demo ROM from the serial line to the picture of the board (needs iverilog)
host:
	mkdir -p build
	$(IVERILOG) -g2012 -s tb_host -o build/tb_host.vvp rtl/uart_rx.v rtl/uart_tx.v rtl/host_port.v rtl/mp_arb.v rtl/sdram_ctrl.v tb/sdram_model.v tb/tb_host.v
	$(VVP) -n build/tb_host.vvp
	$(PY) sim/host_load_test.py
	$(PY) sim/load_run.py

# Faults in the host port: its test must find each one
host-mutation:
	$(PY) sim/mutation_check.py --host

# The start from an SD card: the boot ROM of the board loads the demo ROM from a card model and
# shows its picture; without a card or an image it shows a colour (needs iverilog)
boot:
	$(PY) sim/boot_run.py

# Faults in the boot ROM, its registers, and the link to the card: "make boot" must find each one
boot-mutation:
	$(PY) sim/mutation_check.py --boot

# The benchmark of one minute (tests/bench.asm). bench-rom makes the ROM for a board or an
# emulator. bench runs it in the simulation with short measurements (needs iverilog).
bench-rom:
	$(PY) sim/bench_rom.py

bench: bench-rom
	$(PY) sim/bench_run.py

# The long measurements of each row and the scores, in build/bench/results.txt. More than 1 hour.
bench-measure:
	$(PY) sim/bench_run.py --measure

# Faults in the program of the benchmark: "make bench" must find each one
bench-mutation:
	$(PY) sim/mutation_check.py --bench

# The video output: the picture behind the timing of the SNES, the DVI signals, and the pins of the
# board top (needs iverilog)
video: rom.hex
	$(PY) sim/video_run.py

# Faults in the video output: "make video" must find each one
video-mutation: rom.hex
	$(PY) sim/mutation_check.py --video

# Faults in the DMA times: "make dma" must find each one
dma-mutation: rom.hex
	$(PY) sim/mutation_check.py --dma

# Faults in the bus unit: the test of the cycle lengths must find each one (needs iverilog)
bus-mutation:
	$(PY) sim/mutation_check.py --bus

# Vettori pubblici SingleStepTests/65816, tenuti fuori dal repository (vedi docs/VERIFICATION.md)
# SST = cartella che contiene v1/; SST_FLAGS: --limit N, --d0, --page1, --bus
SST ?=
SST_FLAGS ?=

cpu-public: $(CPU_VVP)
	@test -n "$(SST)" || { echo "manca SST=<cartella dei vettori>"; exit 1; }
	$(PY) -I sim/cpu_sst.py convert "$(SST)" build/sst_vectors.txt $(SST_FLAGS)
	$(VVP) -n $(CPU_VVP) +vec=build/sst_vectors.txt +out=build/sst_results.txt
	$(PY) sim/cpu_score.py build/sst_results.txt build/cpu_public_score.txt --report-only

ref-public:
	@test -n "$(SST)" || { echo "manca SST=<cartella dei vettori>"; exit 1; }
	$(PY) -I sim/cpu_sst.py check-ref "$(SST)" $(SST_FLAGS)

# Decode and sequence tables of the new CPU core: rtl/cpu/c816_tables.txt is the only source
tables:
	$(PY) sim/gen_c816_tables.py
	$(PY) sim/gen_boot_rom.py

tables-check:
	$(PY) sim/gen_c816_tables.py --check
	$(PY) sim/gen_boot_rom.py --check

# Sintesi ECP5 con yosys: conteggio reale delle celle e controllo del budget
synth: rom.hex
	mkdir -p build
	$(YOSYS) -q -l build/synth.log -p "read_verilog $(RTL); synth_ecp5 -top snes_plus_top; tee -q -o build/stat.json stat -json"
	$(PY) syn/budget.py build/stat.json

# Place and route for the ULX3S (needs yosys and nextpnr-ecp5): resources and highest frequency.
NEXTPNR ?= nextpnr-ecp5
BOARD := $(filter %.v,$(shell cat rtl/board.f))
# the board has the SDRAM: its memory takes the place of the block memory of rtl/files.f
BOARD_RTL := $(filter-out tb/sdram_model.v,$(SDRAM_RTL)) $(BOARD)

pnr: rom.hex
	mkdir -p build
	$(YOSYS) -q -l build/synth_board.log -p "read_verilog $(BOARD_RTL); synth_ecp5 -top ulx3s_top -json build/ulx3s.json"
	$(NEXTPNR) --85k --package CABGA381 --speed 6 --json build/ulx3s.json --lpf syn/ulx3s.lpf --textcfg build/ulx3s.config --freq 25 --timing-allow-fail -q --log build/pnr.log
	$(PY) syn/pnr_report.py build/pnr.log

# Resources of the PPU alone (information for each step of docs/design/ppu-plan.md)
synth-ppu:
	mkdir -p build
	$(YOSYS) -q -l build/synth_ppu.log -p "read_verilog $(filter rtl/ppu/%,$(RTL)); synth_ecp5 -top ppu_top; tee -q -o build/stat_ppu.json stat -json"
	$(PY) syn/budget.py build/stat_ppu.json

# The manual in manuals/pdf (needs reportlab). manual-check fails if its sources changed.
manual:
	$(PY) manuals/tools/manuals.py build

manual-check:
	$(PY) manuals/tools/manuals.py check

# Tutto quello che esegue la CI. The CI runs these targets in parallel jobs (.github/workflows/ci.yml).
# The test runners start one test for each processor; SIM_JOBS=<n> sets another number.
check: tables-check test mutation iverilog unit apu-mutation cpu cpu-timing bus-mutation dma dma-mutation video video-mutation sdram sdram-mutation cart cart-mutation host host-mutation boot boot-mutation bench bench-mutation cpu-int cpu-mutation ppu ppu-mutation hdma hdma-mutation ppu-sys demo demo-mutation synth pnr manual-check

clean:
	rm -rf build rom.hex
