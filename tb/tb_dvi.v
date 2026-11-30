// tb_dvi.v - the symbols of the three colours (rtl/video/vid_dvi.v): each colour of 15 bits at each
// brightness, in lines with blanks and sync signals. The bench decodes each symbol. In the picture
// the byte of a lane must be round(colour * brightness * 255 / (31 * 15)). Outside it, the lane of
// blue must carry the control symbol of hsync and vsync, and the others that of 00.
`timescale 1ns/1ps
module tb_dvi;
  localparam LAST = 32768 * 16;            // pixels of the picture
  reg clk = 1'b0;
  always #20 clk = ~clk;

  reg rst = 1'b1, de = 1'b0, hsync = 1'b1, vsync = 1'b1;
  reg [14:0] colour = 15'd0;
  reg [3:0] bright = 4'd0;
  wire [9:0] red, green, blue;
  vid_dvi dut (.clk(clk), .rst(rst), .de(de), .hsync(hsync), .vsync(vsync), .colour(colour),
               .bright(bright), .red(red), .green(green), .blue(blue));

  function [9:0] control;
    input b1, b0;
    begin
      case ({b1, b0})
        2'b00: control = 10'b1101010100;
        2'b01: control = 10'b0010101011;
        2'b10: control = 10'b0101010100;
        default: control = 10'b1010101011;
      endcase
    end
  endfunction

  function [7:0] decode;
    input [9:0] s;
    reg [7:0] m;
    integer i;
    begin
      m = s[9] ? ~s[7:0] : s[7:0];
      decode[0] = m[0];
      for (i = 1; i < 8; i = i + 1) decode[i] = s[8] ? (m[i] ^ m[i - 1]) : ~(m[i] ^ m[i - 1]);
    end
  endfunction

  function [7:0] level;
    input integer c, n;
    begin
      level = (c * n * 255 + 232) / 465;
    end
  endfunction

  // the inputs of the last 4 clocks: {de, hsync, vsync, bright, colour}
  reg [21:0] sent [0:7];
  integer n = 0, pixel = 0, fails = 0, pixels = 0, controls = 0;
  reg [21:0] was;
  reg [9:0] want_red, want_green, want_blue;

  task check;
    input ok;
    input [255:0] what;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: %0s at clock %0d: %b %b %b", what, n, red, green, blue);
      end
    end
  endtask

  initial begin
    repeat (8) @(negedge clk);
    rst = 1'b0;
    while (pixel < LAST) begin
      de = (n % 800) < 700;
      hsync = !(n % 800 >= 720 && n % 800 < 780);
      vsync = !((n / 800) % 7 >= 5);
      if (de) begin
        colour = pixel[14:0];
        bright = pixel[18:15];
        pixel = pixel + 1;
      end else begin
        colour = n[14:0];                    // outside the picture the colour has no effect
        bright = n[3:0];
      end
      sent[n % 8] = {de, hsync, vsync, bright, colour};
      @(negedge clk);
      if (n >= 4) begin
        was = sent[(n - 3) % 8];
        if (was[21]) begin
          check(decode(red) === level(was[4:0], was[18:15]), "red");
          check(decode(green) === level(was[9:5], was[18:15]), "green");
          check(decode(blue) === level(was[14:10], was[18:15]), "blue");
          pixels = pixels + 1;
        end else begin
          check(red === control(1'b0, 1'b0) && green === control(1'b0, 1'b0), "a control symbol");
          check(blue === control(was[19], was[20]), "the sync signals on blue");
          controls = controls + 1;
        end
      end
      n = n + 1;
    end
    check(pixels > LAST - 10, "pixels checked");
    if (fails != 0) begin
      $display("video test: FAIL, DVI (%0d)", fails);
      $fatal(1);
    end
    $display("video test: PASS, DVI: %0d pixels and %0d control symbols", pixels, controls);
    $finish;
  end
endmodule
