// tb_nco.v - the enable of the master clock (rtl/mclk_nco.v).
// First part: the module alone, with several steps. In each clk, the number of pulses since reset
// must be the number of overflows of a sum of 64 bits. Second part: the board top gives the system
// 21.47727 pulses for each 25 clocks of its oscillator, the video counter follows them, and each
// processor cycle takes 6, 8, or 12 of them.
`timescale 1ns/1ps
module tb_nco;
  reg clk = 1'b0;
  always #5 clk = ~clk;
  integer fails = 0;

  task check;
    input ok;
    input [255:0] what;
    input [63:0] value;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: %0s (%0d)", what, value);
      end
    end
  endtask

  // ---- the module alone
  reg rst = 1'b1;
  reg [31:0] step = 32'd0;
  wire mce;
  mclk_nco dut (.clk(clk), .rst(rst), .step(step), .mce(mce));

  reg [63:0] total;                      // the sum of the steps since reset
  integer n, pulses, gap, longest, shortest;

  task run;
    input [31:0] value;
    input integer clocks;
    begin
      @(negedge clk) rst = 1'b1;
      step = value;
      repeat (3) @(negedge clk) check(mce === 1'b0, "a pulse during reset", value);
      rst = 1'b0;
      total = 0; pulses = 0; gap = 0; longest = 0; shortest = clocks;
      for (n = 0; n < clocks; n = n + 1) begin
        @(negedge clk);                  // one more edge of clk
        total = total + {32'd0, value};
        gap = gap + 1;
        if (mce === 1'b1) begin
          if (pulses > 0) begin
            if (gap > longest) longest = gap;
            if (gap < shortest) shortest = gap;
          end
          pulses = pulses + 1;
          gap = 0;
        end
        check({32'd0, pulses} === (total >> 32), "pulses since reset", n);
      end
      check(pulses < 2 || longest - shortest <= 1, "jitter above one clk", longest - shortest);
      $display("step %0d: %0d pulses in %0d clocks", value, pulses, clocks);
    end
  endtask

  // ---- the board top, with its own step
  reg button = 1'b0;
  wire [7:0] led;
  wire gpio0;
  wire [3:0] pins;                       // the picture: tb_board.v checks it
`define BOARD_FAST
  `include "board_sdram.vh"
  ulx3s_top board (`BOARD_PINS, .clk_25mhz(clk), .btn1(button), .led(led), .gpdi_dp(pins),
                   .wifi_gpio0(gpio0), .ftdi_txd(1'b1), .ftdi_rxd());
  integer board_pulses = 0, moves = 0, m, in_cycle = 0, cpu_cycles = 0;
  reg [10:0] was;                         // the counter one clk before
  real expected;

  initial begin
    run(32'd0, 100);
    run(32'h80000000, 100);              // one pulse in each 2 clocks
    run(32'h40000000, 100);              // one in each 4
    run(32'hFFFFFFFF, 1000);
    run(32'd3689767234, 50000);          // 21.47727 MHz from 25 MHz
    run(32'h12345678, 20000);

    // the board: its reset lasts 128 clocks, and it waits for the memory test
    board_start;
    repeat (200) @(negedge clk);
    was = board.u_system.hclk;
    for (m = 0; m < 20000; m = m + 1) begin
      @(negedge clk);
      if (board.u_system.mce === 1'b1) board_pulses = board_pulses + 1;
      if (board.u_system.hclk !== was) moves = moves + 1;
      was = board.u_system.hclk;
      // a processor cycle: from phase 0 without halt to cyc_end
      if (board.u_system.u_cpu.u_core.u_seq.ph === 1'b1 || board.u_system.u_cpu.halt === 1'b0) begin
        if (board.u_system.mce === 1'b1) in_cycle = in_cycle + 1;
        if (board.u_system.u_cpu.c_cyc_end === 1'b1) begin
          // the first cycle of this window can have started before it. A quick cycle of the
          // accelerated mode counts clocks, not pulses
          if (cpu_cycles > 0 && board.u_system.u_cpu.u_bus.quick === 1'b0)
            check(in_cycle == 6 || in_cycle == 8 || in_cycle == 12, "pulses of a processor cycle", in_cycle);
          cpu_cycles = cpu_cycles + 1;
          in_cycle = 0;
        end
      end
    end
    check(cpu_cycles > 1000, "processor cycles on the board", cpu_cycles);
    expected = 20000.0 * 21477272.0 / 25000000.0;
    check(board_pulses > expected - 2.0 && board_pulses < expected + 2.0, "pulses on the board",
          board_pulses);
    check(moves > expected - 3.0 && moves < expected + 3.0, "moves of the video counter", moves);
    $display("board: %0d pulses and %0d moves of the counter in 20000 clocks", board_pulses, moves);

    if (fails != 0) begin
      $display("NCO test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("NCO test: PASS");
    $finish;
  end
endmodule
