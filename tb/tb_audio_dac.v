// tb_audio_dac.v - unit test for rtl/board/audio_dac.v (phase F6).
// Verifies that the average of the 4-bit sigma-delta DAC tracks DC samples:
//   -32768 -> ~0, 0 -> ~8, +32767 -> ~15.
`timescale 1ns/1ps
module tb_audio_dac;
  reg clk = 1'b0;
  always #20 clk = ~clk;

  reg rst = 1'b1;
  reg [15:0] sample = 16'd0;
  wire [3:0] dac;
  audio_dac dut (.clk(clk), .rst(rst), .sample(sample), .dac(dac));

  integer i, sum, fails = 0;

  task check_dc;
    input [15:0] val;
    input integer lo;
    input integer hi;
    begin
      sample = val;
      repeat (64) @(posedge clk);
      sum = 0;
      for (i = 0; i < 1024; i = i + 1) begin
        @(posedge clk);
        sum = sum + dac;
      end
      if (sum < lo || sum > hi) begin
        $display("FAIL: sample=$%04h sum=%0d (want %0d..%0d)", val, sum, lo, hi);
        fails = fails + 1;
      end
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    rst = 1'b0;
    check_dc(16'h8000, 0, 100);          // min negative -> ~0
    check_dc(16'h0000, 8100, 8300);      // zero -> ~8 * 1024 = 8192
    check_dc(16'h0800, 8650, 8750);      // +1/16 -> 8.5 * 1024 = 8704 (tests sigma-delta error)
    check_dc(16'h7FFF, 15250, 15400);    // max positive -> ~15 * 1024 = 15360
    if (fails != 0) begin
      $display("audio DAC test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("audio DAC test: PASS");
    $finish;
  end
endmodule
