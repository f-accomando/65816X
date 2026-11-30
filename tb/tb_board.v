// tb_board.v - the picture of the board top (rtl/board/ulx3s_top.v), from the pixel stream of the
// system to the pins, with the models of tb/ecp5_models.v. The bench gives each dot of the console
// a colour and a brightness that tell its place. It reads the symbols from the pins, decodes them,
// and finds the place of each pixel from the control symbols. It checks 80 lines of the picture of
// the first frame in which the video output follows the console, and the LEDs of the video output.
`timescale 1ns/1ps
module tb_board;
  reg clk = 1'b0;
  always #20 clk = ~clk;                   // 25 MHz

  reg button = 1'b0;
  wire [7:0] led;
  wire [3:0] pins;
  wire gpio0;
  `include "board_sdram.vh"
  ulx3s_top board (`BOARD_PINS, .clk_25mhz(clk), .btn1(button), .led(led), .gpdi_dp(pins),
                   .wifi_gpio0(gpio0), .ftdi_txd(1'b1), .ftdi_rxd());
  initial board_start;

  // the pictures of the test: the place of a dot gives its colour, its line the brightness
  function [14:0] colour;
    input integer line, column, half;
    begin
      colour = (line * 131 + column * 7 + half * 16411 + 1234) & 32767;
    end
  endfunction
  function [3:0] bright;
    input integer line;
    begin
      bright = 1 + line % 15;
    end
  endfunction
  reg [14:0] even = 15'd0, odd = 15'd0;
  reg [3:0] light = 4'd0;
  always @(board.pix_x or board.pix_y) begin
    even = colour(board.pix_y, board.pix_x, 0);
    odd = colour(board.pix_y, board.pix_x, 1);
    light = bright(board.pix_y);
  end
  initial begin
    force board.pix_even = even;
    force board.pix_odd = odd;
    force board.bright = light;
  end

  function [7:0] level;
    input integer c, n;
    begin
      level = (c * n * 255 + 232) / 465;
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

  reg [9:0] got0 = 10'd0, got1 = 10'd0, got2 = 10'd0, got3 = 10'd0;
  integer aligned = 0, place = 0, fails = 0;
  // the position in the output, from the symbols: x counts the pixels of a line, y the lines of the
  // picture since the vertical sync
  integer x = 0, y = -1, blank = 0, since_hsync = -1, line_length = 0, picture = 0, frames = 0;
  integer checked = 0, syncs = 0, synced = 0;
  reg is_control, hs, vs, hs_before = 1'b1, vs_before = 1'b1;
  integer row, column;
  reg [14:0] want;

  task check;
    input ok;
    input [255:0] what;
    input integer value;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: %0s (%0d) at %0t", what, value, $time);
      end
    end
  endtask

  task word;
    begin
      is_control = (got0 === 10'b1101010100) || (got0 === 10'b0010101011) ||
                   (got0 === 10'b0101010100) || (got0 === 10'b1010101011);
      if (since_hsync >= 0) since_hsync = since_hsync + 1;
      if (is_control) begin
        hs = (got0 === 10'b0010101011) || (got0 === 10'b1010101011);
        vs = (got0 === 10'b0101010100) || (got0 === 10'b1010101011);
        if (hs_before && !hs) begin
          if (board.u_video.vid_locked && picture > 0 && since_hsync >= 0)
            check(since_hsync == 794, "clocks of a line on the pins", since_hsync);
          since_hsync = 0;
          syncs = syncs + 1;
        end
        if (vs_before && !vs) begin
          y = -1;
          synced = board.u_video.vid_locked;     // the next picture counts from this sync
        end
        hs_before = hs;
        vs_before = vs;
        if (blank == 0 && x > 0) check(x == 640, "pixels of a line on the pins", x);
        blank = blank + 1;
        x = 0;
      end else begin
        if (x == 0) begin
          y = (y < 0 && blank > 2000) ? 0 : (y < 0 ? -1 : y + 1);
          if (y == 0 && synced) frames = frames + 1;
        end
        blank = 0;
        // lines 16 to 95 hold the first 40 lines of the console
        if (synced && frames >= 1 && y >= 16 && y < 96) begin
          row = y - 16;
          column = x - 64;
          want = (column >= 0 && column < 512) ? colour(row / 2, column / 2, column % 2) : 15'd0;
          if (column < 0 || column >= 512) check(decode(got2) === 8'd0 && decode(got1) === 8'd0
                                                 && decode(got0) === 8'd0, "black beside the picture", x);
          else begin
            check(decode(got2) === level(want[4:0], bright(row / 2)), "red on the pins", y * 1000 + x);
            check(decode(got1) === level(want[9:5], bright(row / 2)), "green on the pins", y * 1000 + x);
            check(decode(got0) === level(want[14:10], bright(row / 2)), "blue on the pins", y * 1000 + x);
          end
          checked = checked + 1;
          picture = 1;
        end
        x = x + 1;
      end
    end
  endtask

  task sample;
    begin
      got0 = {pins[0], got0[9:1]};
      got1 = {pins[1], got1[9:1]};
      got2 = {pins[2], got2[9:1]};
      got3 = {pins[3], got3[9:1]};
      if (board.pll_locked) begin
        if (!aligned) begin
          if (got3 === 10'b0000011111) begin
            aligned = 1;
            word;
          end
        end else begin
          place = place + 1;
          if (place == 10) begin
            place = 0;
            check(got3 === 10'b0000011111, "the clock lane", got3);
            word;
          end
        end
      end
    end
  endtask
  always @(posedge board.clk_tmds) begin #2 sample; end
  always @(negedge board.clk_tmds) begin #2 sample; end

  initial begin
    wait (checked >= 80 * 640);
    check(led[5:3] === 3'b001, "the LEDs of the video output", led[5:3]);
    check(led[2:0] === 3'b110, "the LEDs of the memory test: over, passed, 32 MB", led[2:0]);
    check(syncs > 80, "horizontal syncs", syncs);
    if (fails != 0) begin
      $display("video test: FAIL, board (%0d)", fails);
      $fatal(1);
    end
    $display("video test: PASS, board: %0d pixels on the pins", checked);
    $finish;
  end
  initial begin
    #100000000;                            // 100 ms: 6 frames
    $display("video test: FAIL, board: %0d pixels, locked %b, frames %0d", checked,
             board.u_video.vid_locked, frames);
    $fatal(1);
  end
endmodule
