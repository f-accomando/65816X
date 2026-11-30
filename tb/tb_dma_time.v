// tb_dma_time.v - the stops of the processor for the DMA (sim/dma_time.py starts it). The cartridge
// reads rom.hex from the working folder. For each stop, the log gets one line: the pulses of mce
// since reset modulo 8 at its start, its pulses, the address, vda, vpa, MEMSEL, and the speed of the
// cycle that waited, the bytes and the channels of the transfer, and the processor cycles from the end of the
// write of $420B to the stop. The program writes $A5 to $0100 at its end.
// Then the master clocks of a refresh while the DMA works, and the master clocks from the start of
// the stop to the last one of a refresh (0 without a refresh).
// +out=<log>, +speed=<file> (tb/speed_monitor.vh), +pattern=1 for a pulse of mce in each second clk
// or less often, at random.
`timescale 1ns/1ps
module tb_dma_time;
  reg clk = 1'b0;
  reg rst = 1'b1;
  wire [15:0] pc, a, x, y;
  wire vb, illegal;
  reg mce = 1'b1;
  integer pattern, seed = 8;
  always @(negedge clk) mce <= (pattern == 0) || (($unsigned($random(seed)) % 4) != 0 && !mce)
                               || (!mce && ($unsigned($random(seed)) % 2) == 0);

`ifdef SDRAM
  `include "sdram_sim.vh"
`endif
  snes_plus_top dut (
`ifdef SDRAM
    `SDRAM_PINS,
`endif
    .clk(clk), .rst(rst), .mce(mce), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y),
                     .dbg_vblank(vb), .dbg_illegal(illegal));
  always #5 clk = ~clk;

`include "speed_monitor.vh"

  integer log, i, cycles = 0, since = 0, after = 0, clocks = 0, bytes = 0, start = 0;
  reg stopped = 1'b0, armed = 1'b0;
  reg [7:0] channels = 8'h00;
  integer ref_busy = 0, ref_end = 0;
  reg [8*512-1:0] out_file;

  // a stop: the core is in phase 0, and it starts with the DMA. A refresh can lengthen it
  wire held = !dut.u_cpu.u_core.u_seq.ph && (dut.u_cpu.dma_stop || (stopped && dut.u_cpu.halt));

  function [3:0] ones;
    input [7:0] value;
    integer k;
    begin
      ones = 0;
      for (k = 0; k < 8; k = k + 1) ones = ones + value[k];
    end
  endfunction

  always @(posedge clk) begin
    if (!rst) begin
      cycles <= cycles + 1;
      // the cycles that end after the write of $420B, up to the stop
      if (dut.bus_wr && !speed_transfer && dut.bus_addr[22] == 1'b0 && dut.bus_addr[15:0] == 16'h420B) begin
        armed = 1'b1;
        after = 0;
      end
      if (armed && !held && dut.u_cpu.c_cyc_end) after = after + 1;
      if (held) begin
        if (!stopped) begin
          stopped = 1'b1;
          start = since % 8;
          clocks = 0;
          bytes = 0;
          channels = 8'h00;
          ref_busy = 0;
          ref_end = 0;
        end
        if (dut.mce) clocks = clocks + 1;
        if (dut.mce && dut.u_cpu.ref_hold) begin
          ref_end = clocks;
          if (dut.u_cpu.dma_stop && dut.u_cpu.dstate != 3'd7) ref_busy = ref_busy + 1;
        end
        if (dut.u_cpu.dma_active && dut.bus_wr) begin
          bytes = bytes + 1;
          channels[dut.u_cpu.dch] = 1'b1;
        end
      end else if (stopped) begin
        // this clk starts the cycle that waited
        stopped = 1'b0;
        armed = 1'b0;
        $fwrite(log, "%0d %0d %h %0d %0d %0d %0d %0d %0d %0d %0d %0d\n", start, clocks, dut.u_cpu.c_addr,
                dut.u_cpu.c_vda, dut.u_cpu.c_vpa, speed_memsel, speed_fast, bytes, ones(channels), after,
                ref_busy, ref_end);
      end
      if (dut.mce) since = since + 1;
      if (illegal === 1'b1) begin
        $display("FAIL: unknown instruction at pc = %h", pc);
        $fatal(1);
      end
    end
  end

  initial begin
    if (!$value$plusargs("out=%s", out_file)) out_file = "dma.log";
    if (!$value$plusargs("pattern=%d", pattern)) pattern = 0;
    log = $fopen(out_file, "w");
    for (i = 0; i < 512; i = i + 1) dut.u_wram.mem[i] = 8'h00;
    repeat (4) @(posedge clk);
`ifdef SDRAM
    sdram_start;
`endif
    rst = 1'b0;
    while (cycles < 4000000 && dut.u_wram.mem[17'h100] !== 8'hA5) @(posedge clk);
    $fclose(log);
    if (dut.u_wram.mem[17'h100] !== 8'hA5) begin
      $display("FAIL: the program did not end, pc = %h", pc);
      $fatal(1);
    end
    $display("end after %0d clocks", cycles);
    $finish(0);
  end
endmodule
