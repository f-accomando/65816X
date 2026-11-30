// tb_phy.v - the clocks and the pins of the video output: rtl/board/pll_video.v and
// rtl/board/hdmi_phy_ecp5.v with the models of tb/ecp5_models.v. New random symbols come in each
// pixel clock. The bench samples each pin in both halves of the bit clock. The clock lane must show
// 5 ones and 5 zeros without an end, and the other lanes each symbol, in order, bit 0 first.
`timescale 1ns/1ps
module tb_phy;
  localparam COUNT = 5000;
  reg clk = 1'b0;
  always #20 clk = ~clk;                   // 25 MHz

  wire clk_tmds, clk_pix, locked;
  pll_video u_pll (.clk_25mhz(clk), .clk_tmds(clk_tmds), .clk_pix(clk_pix), .locked(locked));

  reg [9:0] red = 10'd0, green = 10'd0, blue = 10'd0;
  wire [3:0] pins;
  hdmi_phy_ecp5 dut (.clk_pix(clk_pix), .clk_tmds(clk_tmds), .red(red), .green(green), .blue(blue),
                     .pins(pins));

  reg [29:0] sent [0:COUNT - 1];
  integer n = 0, seed = 5, fails = 0;
  always @(posedge clk_pix) begin
    if (locked && n < COUNT) begin
      red <= $random(seed); green <= $random(seed); blue <= $random(seed);
      n <= n + 1;
    end
  end
  // the symbols that the phy takes: those before each edge
  integer taken = 0;
  always @(posedge clk_pix) begin
    if (locked && n >= 1 && taken < COUNT - 1) begin
      sent[taken] = {red, green, blue};
      taken = taken + 1;
    end
  end

  // each pin in each half of the bit clock: shift registers, the first bit ends in bit 0
  reg [9:0] got0 = 10'd0, got1 = 10'd0, got2 = 10'd0, got3 = 10'd0;
  integer aligned = 0, place = 0, found = -1, words = 0;
  task sample;
    begin
      got0 = {pins[0], got0[9:1]};
      got1 = {pins[1], got1[9:1]};
      got2 = {pins[2], got2[9:1]};
      got3 = {pins[3], got3[9:1]};
      if (locked && n > 10 && taken < COUNT - 1) begin
        if (!aligned) begin
          if (got3 === 10'b0000011111) begin           // the first whole word of the clock lane
            aligned = 1;
            word;
          end
        end else begin
          place = place + 1;
          if (place == 10) begin
            place = 0;
            word;
          end
        end
      end
    end
  endtask

  task word;
    integer k;
    begin
      if (got3 !== 10'b0000011111) fail("the clock lane", got3);
      if (found < 0) begin
        for (k = 0; k < taken; k = k + 1)
          if (sent[k] === {got2, got1, got0}) found = k;
        if (found < 0) fail("a first symbol that was never sent", got0);
      end else begin
        found = found + 1;
        if (sent[found] !== {got2, got1, got0}) fail("a symbol", found);
      end
      words = words + 1;
    end
  endtask

  task fail;
    input [319:0] what;
    input integer value;
    begin
      fails = fails + 1;
      if (fails < 10) $display("FAIL: %0s (%0d) at %0t", what, value, $time);
    end
  endtask

  always @(posedge clk_tmds) begin #2 sample; end
  always @(negedge clk_tmds) begin #2 sample; end

  initial begin
    wait (taken == COUNT - 1);
    if (words < COUNT - 40) fail("symbols received", words);
    if (fails != 0) begin
      $display("video test: FAIL, pins (%0d)", fails);
      $fatal(1);
    end
    $display("video test: PASS, pins: %0d symbols on 3 lanes, in order", words);
    $finish;
  end
  initial begin
    #(COUNT * 40 + 100000);
    $display("video test: FAIL, pins: no end");
    $fatal(1);
  end
endmodule
