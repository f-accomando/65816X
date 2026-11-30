# Real memory: plan of phase F4

Status: steps S1 to S9 done; the tests on the board (B1 to B4) are open. Date: 2026-11-30. Phase F4 puts the cartridge ROM into the SDRAM of the
ULX3S. It adds the memory port `mp_*`, an SDRAM controller, an arbiter, a loader, and a boot ROM.
The plan follows the form of [snes-timing.md](snes-timing.md). Open work: [system.md](../progress/system.md).

All numbers of LUT, MHz, and clocks without the word "measured" are **estimates**.

## 1. Facts

| Short name | Source |
|---|---|
| U | ULX3S README: <https://github.com/emard/ulx3s> |
| M | ULX3S manual: <https://github.com/emard/ulx3s/blob/master/doc/MANUAL.md> |
| L | ULX3S pin file: <https://github.com/emard/ulx3s/blob/master/doc/constraints/ulx3s_v20.lpf> |
| I | ISSI IS42S16160J data sheet, rev. C3 (copy): <https://community.nxp.com/pwmxy87654/attachments/pwmxy87654/imxrt/7518/1/42-45S83200J-16160J.pdf> |
| N | user notes about the ULX3S SDRAM: <https://scrapbox.io/htkymtks/ULX3S%E3%81%AESDRAM%E3%83%A2%E3%82%B8%E3%83%A5%E3%83%BC%E3%83%AB%E3%81%AE%E9%81%95%E3%81%84> |

| Fact | Value | Sources |
|---|---|---|
| SDRAM bus | 16 bit, one chip | U |
| SDRAM size | 8, 16, 32, or 64 MB, by board | U. The 85F size: none |
| Chips on boards | MT48LC16M16A2TG-6A, AS4C32M16SB-7TCN, IS42S16160G-7TL, M12L2561616A-6TG2T | M, N (partly) |
| 32 MB chip (16M x 16) | 4 banks, 8192 rows (A0-A12), 512 columns (A0-A8) | I |
| 64 MB chip (32M x 16) | 4 banks, 8192 rows, 1024 columns | none read; an estimate from the chip name |
| Start sequence | stable clock, wait 100 us, PRECHARGE ALL, 2 AUTO REFRESH or more, LOAD MODE REGISTER | I only |
| Refresh | 8192 rows; 8192 AUTO REFRESH in 64 ms | I for the rows; the 64 ms: none read (estimate) |
| Pins | `sdram_clk` F19, `cke` F20, `csn` P20, `wen` T20, `rasn` R20, `casn` T19, `a[12:0]`, `ba[1:0]`, `dqm[1:0]`, `d[15:0]` | L only |
| USB serial | FT231X, "3 Mbit"; FPGA pins `ftdi_txd` M1 (in), `ftdi_rxd` L4 (out) | U, L |
| SD card | all pins go to the FPGA and to the ESP32: `sd_clk` H2, `sd_cmd` J1, `sd_d[3:0]` K2 K1 H1 J3 | M, L |

The timing table of source I did not convert to text. Thus these values are **estimates** of a
PC133-class chip:

- tRCD and tRP: 20 ns or less.
- tRC and tRFC: 70 ns or less.
- tAC: 7 ns or less. tOH: 2.5 ns or more.
- CAS latency 2: allowed at a clock period of 10 ns or more.

Before you close step S3, read these values from the data sheet of the board chip.
The design of section 2 keeps its timing with larger values. They are tRCD and tRP up to 40 ns, tRC
and tRFC up to 80 ns, and tAC up to 10 ns.

No source read here says whether the chips accept a burst of 9 refresh commands in each line.

## 2. Architecture

```
 c816 + DMA + HDMA (s_cpu_5a22) --early request--+
 host port (UART) ------------------------------+--> mp_arb --> sdram_ctrl --> pins (sdram_phy)
 memory test (sdram_bist) ----------------------+        ^ refresh window of the 5A22
```

### 2.1 Clock

The controller runs on `clk_sys`, the 25 MHz of the board. The SDRAM clock is `clk_sys` inverted,
from one `ODDRX1F`. Thus the SDRAM samples each command 20 ns after the FPGA sends it. There is no
second clock and no clock crossing. Peak bandwidth: 50 MB/s.

### 2.2 The port `mp_*`

All signals are in `clk_sys`. Each client has one port. The arbiter has one port to the controller.

| Signal | Dir. | Bits | Meaning |
|---|---|---|---|
| `mp_req` | in | 1 | a request in this clock |
| `mp_rdy` | out | 1 | the port takes a request at the end of this clock; from a register |
| `mp_ack` | out | 1 | `mp_req & mp_rdy`: the request is taken |
| `mp_we` | in | 1 | 1 = write |
| `mp_addr` | in | 25 | word address (64 MB) |
| `mp_len` | in | 4 | words minus 1 (1 to 16 words); a burst stays in one aligned block of 16 words |
| `mp_be` | in | 2 | byte enables of a write (DQM) |
| `mp_wdata` | in | 16 | first word, with `mp_req` |
| `mp_wnext` | out | 1 | the port takes the next word of a write burst at the end of this clock |
| `mp_rvalid` | out | 1 | one read word in this clock, in order |
| `mp_rdata` | out | 16 | the read word, with `mp_rvalid` |

Rules:
- Hold `mp_req` and its fields until `mp_ack`.
- Drive the fields of a client from registers. Only client 0 (the 5A22) drives them from logic in
  phase 0 of a processor cycle.
- The step S1 changes the list of [ppu-plan.md](ppu-plan.md), section 2.3: it adds `mp_rdy`,
  `mp_be`, and `mp_wnext`.

Timing with an idle controller: a request taken at the end of clock c gives the first `mp_rvalid` in
clock c+4 (the read latency, 4). The next words follow, one in each clock. A 1-word read keeps `mp_rdy` at 0 for 3 clocks.
A 1-word write keeps it at 0 for 3 clocks. Then the next ACTIVE comes late enough for the 2 clocks
that the chip takes after the data, and for the precharge. The model of
step S2 checks this rule.

### 2.3 Worst case of a ROM read in SNES mode

The shortest cycle is a fast ROM read: 6 master clocks. With the NCO at 25 MHz, a window of 6 clocks
can hold 6 pulses of `mce`. Thus the cycle can end after 6 clocks (0 to 5). The core takes `din_q`
at the end of clock 5. Thus `din_q` must load at the end of clock 4.

| Time (ns) | Event |
|---|---|
| 0-40 | clock 0, phase 0: address and `rd`; the controller is idle (see rules below) |
| 40 | ACTIVE leaves the command register (taken at the end of clock 0) |
| 60 | the SDRAM samples ACTIVE |
| 80 | READ with auto precharge leaves the register |
| 100 | the SDRAM samples READ; tRCD = 40 ns |
| 147 | data valid at the pins (140 + tAC), until 182 (180 + tOH), CAS latency 2 |
| 160 | the read register of the controller takes the data (end of clock 3); `mp_rvalid` in clock 4 |
| 200 | `din_q` loads (end of clock 4); the core takes it at 240, the end of clock 5 |

The margin is 13 ns at the pins (data valid at 147, sample at 160 minus pad and setup delays) and 0
clocks. CAS latency 3 moves the data to 187 and breaks the contract. Thus the mode register sets
CAS latency 2.

The contract holds only with these rules. A bench monitor checks each one.
- In SNES mode, only client 0 uses the SDRAM. The host port and the memory test work only while the
  system is in reset.
- In SNES mode, the controller refreshes only in the refresh stop of the 5A22 (40 master clocks, 46
  clocks or more). It does up to 9 refreshes there: 18 clocks with tRFC <= 80 ns. Nine in each
  line give 9,063 refreshes in 64 ms (NTSC) and 8,985 (PAL). Outside SNES mode, a counter asks one
  refresh each 7.8 us.
- Each access ends in 4 clocks. The next access of the 5A22 comes 6 clocks or more later: the next
  cycle, or a DMA slot of 8 master clocks.

A WRAM read takes 8 master clocks (9 clocks or more). A read of `$2180` takes 6. Thus the contract
also holds for the WRAM in the SDRAM. A DMA reads in the first clock of a slot. It writes in the last
master clock, 9 clocks or more later. The byte arrives in clock 4.

### 2.4 Changes in the 5A22 and the top

- `rtl/cart_map.v` replaces `cart_rom.v`. It decodes the LoROM area, masks the address with the ROM
  size, and gives the request of client 0 in phase 0.
- `din_q` loads with `rd_q` for the block RAM devices, and with `mp_rvalid` for the SDRAM.
- The DMA and the HDMA take their byte with `mp_rvalid` (today: one clock after the read).
- `s5a22_bus.v`: `bus_wait` stays 1 while a read waits for `mp_rvalid`, or while a request waits for
  `mp_rdy`. A register `pend` keeps a request that the port did not take.
- `s_cpu_5a22.v` gives the refresh window (`ref_hold`) to the controller.

### 2.5 Accelerated mode

`bus_wait` is allowed. Without a buffer, a ROM read takes 6 clocks instead of 3: `mp_rvalid` in
clock 4, the core in clock 5. A write takes 3 clocks if the port is ready. A refresh can add 2
clocks. The loop of `tb/tb_speed.v` gave 11,912 passes in one picture before the memory port, and
7,445 with it (measured). Step S8 adds a read buffer of 8 words. With it, a word of the buffer takes
3 clocks and a miss takes 7. The loop gives 11,911 passes (measured in the simulation).

### 2.6 The arbiter in F4

`mp_arb.v` has 3 clients: 0 the 5A22, 1 the host port, 2 the memory test. Priority: 0, 1, 2. While
the system runs in SNES mode, the arbiter gives the port only to client 0. The select is a register.
Thus the path from the processor address to the command register has one more LUT at most. Step X1
of the PPU plan adds clients with deadlines; in SNES mode it keeps this rule.

### 2.7 Map of the SDRAM (bytes)

| Address | Content |
|---|---|
| 0 - 8 MB | cartridge ROM (LoROM up to 4 MB in F4; 8 MB for F7) |
| 8 MB - 8 MB + 128 KB | WRAM, if it moves (section 3) |
| 9 MB - 9.5 MB | save RAM (F7) |
| 16 MB - 32 MB | PPU+ (F9) |

Word address to pins, 32 MB chip: column = bits 8-0, bank = bits 10-9, row = bits 23-11. The 64 MB
chip uses 10 column bits. A burst of 16 words stays in one row.

### 2.8 Frequency margin

Today `make pnr` gives 26.38 MHz (measured), 5% over the floor. F4 changes these paths:
- The processor address goes to the command and address registers of the controller, not to 32
  blocks of ROM. The logic depth stays about the same. The fan-out gets smaller.
- `bus_wait` gets one more input from a register.
- `din_q` gets a select from a register.
- The pads of the SDRAM are at the bottom edge. The tool places the command registers near the core.
  The path from register to pad has 20 ns. nextpnr does not time it.

Estimate: the frequency moves by 1 to 2 MHz in either direction. If it falls below 25 MHz, use the
fallback of section 3, row "controller clock".

## 3. Choices

| Choice | Alternatives | Recommendation |
|---|---|---|
| Controller clock | (a) `clk_sys` 25 MHz, one clock; (b) 100 MHz from a PLL that also makes `clk_sys`, crossing at a fixed ratio; (c) 100 MHz with synchronizers | **(a)** now. (c) adds 3-4 clocks and breaks the contract. (b) needs a phase setting of the SDRAM clock that only a board can find. F9 needs (b) for its bandwidth; the port `mp_*` does not change |
| Fallback if pnr < 25 MHz | register the request (+1 clock, contract broken); (b); a path from the read register to the core | **(b)** |
| WRAM | move to the SDRAM now; keep it in block RAM | **Keep it now.** F4 frees 32 blocks (ROM out, boot ROM in: 134 to 104, estimate). The move doubles the cycles of the stack in accelerated mode. Move it when the budget passes 90% (F6 or F9) |
| Loader | (a) host port over the USB serial; (b) boot ROM that reads the SD card; (c) SPI host port for a Pi or the ESP32 | **(a) first**: it needs only the USB cable, and the board test needs it. Then (b) for a machine without a computer. (c) reuses the commands of (a) with another link |
| Serial speed | 1 Mbaud (25 clocks a bit, exact); 3 Mbaud (8.33 clocks a bit) | **1 Mbaud**: 1 MB in about 10 s |
| Board memory test | host port only; a hardware test at start with LED results | **Hardware test** (`sdram_bist.v`): the owner sees pass, fail, and the size on the LEDs, without a computer |
| Boot ROM | 4 KB in block RAM over bank `$00` `$F000-$FFFF` after power-up; off with `$5F04` bit 0 | **Yes**, 2 blocks. The host port turns it off before it starts a ROM |
| Write bursts | burst length 1 in the mode register, one command for each word; full-page burst | **Length 1**: a READ or WRITE in each clock gives the same rate |

## 4. Questions of the owner

The owner asked to take the recommended answer. Change an answer here before the step that uses it.

| Question | Answer in use | If the answer differs |
|---|---|---|
| HANDOFF 7: standalone machine or ARM in control? | standalone; a host port for development | ARM in control: S6 gets an SPI link, S7 drops |
| HANDOFF 8: which board and how much SDRAM? | ULX3S 3.x, LFE5U-85F, 32 MB; S5 reports the size on the LEDs | 64 MB: one more column bit, already planned. 16 MB or less: the PPU+ area moves |
| Link of the host port | USB serial at 1 Mbaud | SPI from a Pi: S6 changes its link module only |
| Loader without a computer (SD card) in F4? | yes, step S7, after S6 | no: S7 moves to F8 with the monitor |
| Move the WRAM now (PPU plan Q10)? | not now; Q10 stays the plan for F6 or F9 | yes: step S9 joins F4, and accelerated mode gets slower |
| Slower ROM reads in accelerated mode until S8? | accepted | no: S8 goes before S4 |
| Host port access while the processor runs? | no: only in reset | yes: it is allowed only outside SNES mode |
| Keep a bitstream with the ROM in block RAM for the monitor test of P14? | yes: the owner can build the commit of P14 on `main` at any time ([system.md](../progress/system.md)); F4 goes on in `main` | the latest design must show it: S5 keeps the block RAM ROM as a build option |

## 5. Steps

Each step is one branch with a green CI. Each one adds at least two faults that its tests must find.
CI: all 20 jobs exist. Put each new target into an existing job: `unit` or `video`.

| Step | Content and files | Done when | Faults its tests must find | Needs |
|---|---|---|---|---|
| S1 | the port and a stand-in: `rtl/cart_map.v`, `rtl/mp_bram.v` (block RAM behind `mp_*`, latency from an input), changes of 2.4 in `s_cpu_5a22.v`, `s5a22_bus.v`, `s5a22_hdma.v`, `snes_plus_top.v`; `rtl/files.f` | all tests pass with latency 4 in SNES mode with the same counts; `tb/speed_monitor.vh` sees no longer cycle; with latency 5, the monitor fails | `din_q` loads with `rd_q` for the SDRAM; the DMA takes its byte one clock early; `bus_wait` ignores `pend` in accelerated mode | none |
| S2 | own SDRAM model `tb/sdram_model.v`: commands, banks, CAS latency, DQM, start sequence, timing checks, the rows that each refresh covers; `tb/tb_sdram_model.v` | directed sequences: each wrong one gives its error, each right one none | a model that accepts READ before tRCD; a model that misses a row without refresh for 64 ms | none |
| S3 | `rtl/sdram_ctrl.v` (one clock, in `rtl/files.f`): start sequence, reads, writes, bursts, refresh by counter and in the window; `tb/tb_sdram.v`; target `make sdram` in job `unit` | 200,000 random requests (1,000,000 with `SDRAM_OPS`) equal a reference array; no timing error of the model | tRP one clock short; a refresh lost; auto precharge bit at 0; DQM bits swapped | S2 |
| S4 | the system with the controller: `rtl/mp_arb.v`, the refresh window, SDRAM pins on `snes_plus_top.v`; `make iverilog`, `make demo`, `make dma`, and `make ppu-sys` run with the model; `make test` keeps `mp_bram.v` | all these targets pass; the monitor sees no longer cycle in SNES mode; each refresh falls inside a window | a refresh outside the window; the host port gets the port while the system runs; CAS latency 3 in the mode register | S1, S3 |
| S5 | board: `rtl/board/sdram_phy_ecp5.v` (clock out, data pins), `rtl/board/ulx3s_top.v`, `syn/ulx3s.lpf` (pins of source L), `rtl/sdram_bist.v` with LED results and size test | `make pnr` passes at 25 MHz or more; the board bench shows the test result and the size with the model at 32 and 64 MB | a test that always passes; a wrong size with 64 MB | S4 |
| S6 | host port: `rtl/uart_rx.v`, `rtl/uart_tx.v`, `rtl/host_port.v` (write, read, reset, boot ROM off, ROM size); `sim/host_load.py`; a bench with a serial model | the bench sends the demo ROM over the serial line, starts it, and the picture equals `make demo` | the last byte of a block lost; the two bytes of a word swapped; the reset not released | S4 |
| S7 | boot ROM and SD card: `rtl/boot_rom.v`, `$5F04`, an SPI master register, `tests/boot.asm`; own SD card model `tb/sd_model.v`; an image script | the bench boots the demo ROM from a card image and shows its picture | the boot ROM stays on after `$5F04`; a sector offset off by one | S6 |
| S8 | read buffer of 8 words for accelerated mode, off in SNES mode: `rtl/cart_map.v` | the loop of `tb/tb_speed.v` gives 90% or more of 11,912 (estimate); SNES mode counts do not change | a stale buffer after a host write; the buffer on in SNES mode | S4 |
| S9 | documents: [ARCHITECTURE.md](../ARCHITECTURE.md), [VERIFICATION.md](../VERIFICATION.md), [ROADMAP.md](../ROADMAP.md), section 2.3 of [ppu-plan.md](ppu-plan.md), [HANDOFF.md](../../HANDOFF.md) questions 7 and 8 | the documents name each new target and file | none (documents only) | S1-S8 |

Side by side: S1 and S2. Then S3 beside the rest of S1. S6 and S8 can run side by side after S4.
S5 can run beside S6.

The step "WRAM in the SDRAM" is not in F4 (section 3). When the owner asks for it, it moves the WRAM
to 8 MB of the SDRAM and gives `$2180` its own address counter.

### Steps on the board (only the owner)

| Step | Action | Result to report | Needs |
|---|---|---|---|
| B1 | load the bitstream of S5 | the LEDs of the memory test: pass or fail, and the size | S5 |
| B2 | if B1 fails, load the variant with the SDRAM clock not inverted | the LEDs | S5 |
| B3 | send the demo ROM with `sim/host_load.py` | the picture on the monitor | S6, P14 |
| B4 | boot from an SD card | the picture | S7 |

### Done

- **S1** (2026-11-30): `rtl/cart_map.v` and `rtl/mp_bram.v` replace `cart_rom.v`. The tests of the
  system found two points that section 2.4 did not give. In the clock of `mp_rvalid` only the byte of
  the memory goes on the read bus. The HDMA reads the next table entry in the clock of its count.
  One clock later, the byte of a slow memory can miss its slot. The speed test counts 5,256 passes
  in SNES mode, as before, and 7,445 in accelerated mode.
- **S2** (2026-11-30): `tb/sdram_model.v` and `tb/tb_sdram_model.v` (`make sdram`), 8 faults
  (`make sdram-mutation`). The model takes a burst of 1 word only. It holds the data of 2048 rows.
  It asks 2 clocks between a write and its auto precharge.

- **S3** (2026-11-30): `rtl/sdram_ctrl.v` and `tb/tb_sdram.v`, 10 faults. The controller waits
  2,600 clocks after reset, then sends PRECHARGE ALL, 8 refreshes, and the mode register. An access
  of `n` words keeps `mp_rdy` at 0 for `n + 2` clocks. No system uses the controller yet (S4).

- **S4** (2026-11-30): `rtl/sys_mem_sdram.v`, `rtl/mp_arb.v`, and the two builds of `sys_mem`.
  `make iverilog`, `dma`, `demo`, and `ppu-sys` run with the model: each processor cycle in SNES
  mode keeps its length. The SDRAM has its own reset, so that a host port can load it while the
  system is in reset. In accelerated mode a read of the cartridge takes 6 to 8 clocks. 4 faults of
  the arbiter and 3 of the system.

- **S5** (2026-11-30): `rtl/sdram_bist.v`, `rtl/board/sdram_phy_ecp5.v`, the board top, and the
  pins. The memory test is client 2 of the arbiter; the system starts when it is over. The ROM left
  the block memory: the board top takes 105 blocks. 4 faults of the memory test. Open: step B1.

- **S6** (2026-11-30): `rtl/uart_rx.v`, `uart_tx.v`, `host_port.v`, `sim/host_load.py`, and the ROM
  size in `cart_map.v`. The system now waits for the command `G`. The command that turns the boot ROM
  off comes with S7. `make host` sends the demo ROM over the serial line, and the picture of the
  board top equals the picture of `make demo`. 8 faults. Open: step B3.

- **S7** (2026-11-30): `rtl/boot_unit.v`, `boot_rom.v`, `spi_sd.v`, `tests/boot.asm`,
  `tb/sd_model.v`, `sim/card_image.py`, `sim/boot_run.py`. Three choices came with this step. The
  processor cannot write the cartridge area. Thus the boot unit has its own write port on client 1
  of the arbiter. It also copies 512 bytes without the processor. The card holds a raw image, with no
  file system. The program of 4 KB stays small, and a file system can come with the monitor (F8).
  Switch 1 of the board selects the start from the card, so that the start from a computer stays as
  it was. 13 faults. A start of 64 KB takes 1,894,094 clocks in the simulation. Open: step B4.

- **S8** (2026-11-30): a buffer of 8 words in `rtl/cart_map.v`, one for each value of the address
  bits 3 to 1. It looks one clock after the strobe. Thus the path of the processor
  address does not grow. A miss takes 7 clocks in place of 6. A word of the buffer takes 3. The loop of `tb/tb_speed.v`
  gives 11,911 passes in accelerated mode. 5 faults.

- **S9** (2026-11-30): the documents. Phase F4 is done in the simulation.

## 6. Risks

| Risk | Effect | Action |
|---|---|---|
| The SDRAM timing of the board chip differs from the estimates | wrong data on the board | read the data sheet before S3; the design has margin up to the values of section 1 |
| The clock-to-pad and pad-to-register delays are not timed by nextpnr | wrong data on the board, not in the CI | inverted SDRAM clock (20 ns of setup); test B1 and B2 |
| `make pnr` falls below 25 MHz | the board runs out of its limit | fallback (b) of section 3 |
| A refresh burst of 9 is outside the chip rules | lost data after hours | read the data sheet; if the chip forbids it, use (b): it can refresh between two accesses |
| Icarus tests with the model get slower | the CI run gets longer than 16 minutes | only 4 targets use the model; `make sdram` uses 200,000 requests |
| The 64 MB chip has another column count | half of the memory is visible | the memory test reports the size; S5 tests both |
| The SD card pins are shared with the ESP32 | the card does not answer | the ESP32 must leave the card pins free; the owner checks its firmware |
| Accelerated mode gets slower | lower speed-up until S8 | S8 |
