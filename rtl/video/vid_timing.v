// vid_timing.v - the 640 x 480 timing of the video output, locked to the frames of the SNES (step
// P13, docs/design/ppu-plan.md, section 1.4). Pixel clock 25 MHz.
//   NTSC  794 clocks in a line, 524 lines: 60.09 Hz (SNES 60.10 Hz)
//   PAL   801 clocks in a line, 624 lines: 50.02 Hz
// With interlace the SNES fields have one line more and less in turn: the output has one line more.
// The SNES frame should start in line "lock_line" of the output: 9, and with the tall picture of
// overscan the sixth line from the end. The first start of a frame moves the output there at once.
// Then the output makes each frame one line longer or shorter, in the vertical blank, until the
// start falls in that line again. A start 3 lines or more from it moves the output at once.
// hsync and vsync are active low.
module vid_timing (
  input clk,                    // pixel clock
  input rst,
  input pal,
  input snes_frame,             // one clk pulse: a frame of the SNES started
  input tall,                   // 478 lines of picture instead of 448
  input interlace,
  output reg [9:0] h,           // place in the line, from 0
  output reg [9:0] v,           // line of the frame, from 0
  output de,                    // the pixel of h and v is in the 640 x 480 picture
  output hsync,
  output vsync,
  output reg locked             // a frame of the SNES started, and the output follows it
);
  wire [9:0] hlast = pal ? 10'd800 : 10'd793;
  reg [1:0] longer;             // 01 = this frame has one line more, 11 = one line less, 00 = none
  wire [9:0] vbase = (pal ? 10'd623 : 10'd523) + {9'd0, interlace};
  wire [9:0] vlast = (longer == 2'b01) ? (vbase + 10'd1) : (longer == 2'b11) ? (vbase - 10'd1) : vbase;

  wire [9:0] lock_line = tall ? (vbase - 10'd5) : 10'd9;

  assign de = (h < 10'd640) && (v < 10'd480);
  assign hsync = !((h >= 10'd656) && (h < 10'd752));
  assign vsync = !((v >= 10'd490) && (v < 10'd492));

  // the distance of this line from the lock line at a start of the SNES frame
  wire near_early = (v == lock_line - 10'd1) || (v == lock_line - 10'd2);
  wire near_late = (v == lock_line + 10'd1) || (v == lock_line + 10'd2);
  wire far = !(v == lock_line) && !near_early && !near_late;

  always @(posedge clk) begin
    if (rst) begin
      h <= 10'd0; v <= 10'd0; longer <= 2'b00; locked <= 1'b0;
    end else if (snes_frame && (!locked || far)) begin
      h <= 10'd0;
      v <= lock_line;
      longer <= 2'b00;
      locked <= 1'b1;
    end else begin
      // the SNES started before the lock line: the output is late, so this frame loses a line
      if (snes_frame) longer <= near_early ? 2'b11 : near_late ? 2'b01 : 2'b00;
      if (h >= hlast) begin
        h <= 10'd0;
        v <= (v >= vlast) ? 10'd0 : v + 10'd1;
      end else begin
        h <= h + 10'd1;
      end
    end
  end
endmodule
