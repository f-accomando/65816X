// tb_tmds.v - the DVI code of one lane (rtl/video/tmds_enc.v) against sim/tmds_ref.py, which
// writes the vectors build/video/tmds.hex: 100,000 clocks of bytes and control bits, with the
// symbol and the counter of each one.
`timescale 1ns/1ps
module tb_tmds;
  localparam COUNT = 100000;
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg [25:0] vectors [0:COUNT - 1];

  reg rst = 1'b1, de = 1'b0, c0 = 1'b0, c1 = 1'b0;
  reg [7:0] d = 8'd0;
  wire [9:0] q;
  tmds_enc dut (.clk(clk), .rst(rst), .de(de), .c0(c0), .c1(c1), .d(d), .q(q));

  integer n, fails = 0, greatest = 0, away;
  initial begin
    $readmemh("build/video/tmds.hex", vectors);
    repeat (4) @(negedge clk);
    rst = 1'b0;
    for (n = 0; n < COUNT + 2; n = n + 1) begin
      if (n < COUNT) {de, c1, c0, d} = vectors[n][10:0];
      @(negedge clk);
      if (n >= 1 && n <= COUNT) begin          // the symbol of the clock before this input
        if (q !== vectors[n - 1][20:11] || dut.disparity !== vectors[n - 1][25:21]) begin
          fails = fails + 1;
          if (fails < 10)
            $display("FAIL: vector %0d: symbol %b, counter %0d; reference %b, %0d", n - 1, q,
                     $signed(dut.disparity), vectors[n - 1][20:11], $signed(vectors[n - 1][25:21]));
        end
        away = $signed(dut.disparity) < 0 ? -$signed(dut.disparity) : $signed(dut.disparity);
        if (away > greatest) greatest = away;
      end
    end
    if (fails != 0 || vectors[COUNT - 1] === 26'bx) begin
      $display("video test: FAIL, TMDS (%0d)", fails);
      $fatal(1);
    end
    $display("video test: PASS, TMDS: %0d symbols, counter at most %0d from 0", COUNT, greatest);
    $finish;
  end
endmodule
