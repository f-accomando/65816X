// ulx3s_top.v - the system on the ULX3S board with the LFE5U-85F (phases F1b and P14). The system
// runs on the 25 MHz oscillator, and the cartridge is the ROM in block memory (rom.hex). The
// picture goes to the HDMI connector as DVI signals of 640 x 480 (rtl/video/). It has no memory of
// the board (phase F4) and no controllers.
//   btn1     reset while it is pressed
//   led 7    an unknown instruction
//   led 6    the vertical blank
//   led 5    a line of the picture was shown before the console drew it
//   led 4    the console wrote into a line that the screen showed
//   led 3    the video output follows the frames of the console
//   led 2    the clocks of the video output run (PLL locked)
//   led 1-0  a mix of the processor registers, so that synthesis keeps them
// Not run on a board.
module ulx3s_top (
  input clk_25mhz,
  input btn1,
  output [7:0] led,
  output [3:0] gpdi_dp,         // blue, green, red, clock; the other wire of each pair follows
  output wifi_gpio0
);
  // high: the second processor of the board does not take the board over
  assign wifi_gpio0 = 1'b1;

  // the reset lasts 128 clocks after the start and after the button
  reg [1:0] button = 2'b00;
  reg [7:0] count = 8'd0;
  always @(posedge clk_25mhz) begin
    button <= {button[0], btn1};
    if (button[1]) count <= 8'd0;
    else if (!count[7]) count <= count + 8'd1;
  end
  wire rst = !count[7];

  wire [15:0] pc, a, x, y;
  wire vblank, illegal, pix_valid, pix_hires;
  wire [8:0] pix_x, pix_y;
  wire [14:0] pix_even, pix_odd;
  wire [3:0] bright;
  wire frame_start, field, interlace, overscan;
  // the master clock of the console, 21.47727 MHz: 25 MHz * 3689767234 / 2^32. The processor,
  // the DMA, and the HDMA count it too.
  wire mce;
  mclk_nco u_nco (.clk(clk_25mhz), .rst(rst), .step(32'd3689767234), .mce(mce));

  snes_plus_top u_system (
    .clk(clk_25mhz), .rst(rst), .mce(mce), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y), .dbg_vblank(vblank),
    .dbg_illegal(illegal), .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_even(pix_even),
    .pix_odd(pix_odd), .pix_hires(pix_hires), .bright(bright), .vid_frame_start(frame_start),
    .vid_field(field), .vid_interlace(interlace), .vid_overscan(overscan)
  );

  // ---- the video output, with its own clocks
  wire clk_tmds, clk_pix, pll_locked;
  pll_video u_pll (.clk_25mhz(clk_25mhz), .clk_tmds(clk_tmds), .clk_pix(clk_pix), .locked(pll_locked));
  // the video output stays in reset until the PLL is locked
  reg [2:0] video_reset = 3'b111;
  always @(posedge clk_pix) video_reset <= {video_reset[1:0], rst || !pll_locked};
  wire vrst = video_reset[2];

  wire vid_de, vid_hsync, vid_vsync, vid_locked, lost, late;
  wire [14:0] vid_colour;
  wire [3:0] vid_bright;
  vid_top u_video (
    .clk(clk_25mhz), .rst(rst), .pix_valid(pix_valid), .pix_x(pix_x[7:0]), .pix_y(pix_y[7:0]),
    .pix_even(pix_even), .pix_odd(pix_odd), .bright(bright), .frame_start(frame_start), .field(field),
    .interlace(interlace), .overscan(overscan), .lost(lost), .vclk(clk_pix), .vrst(vrst), .pal(1'b0),
    .vid_de(vid_de), .vid_hsync(vid_hsync), .vid_vsync(vid_vsync), .vid_colour(vid_colour),
    .vid_bright(vid_bright), .vid_locked(vid_locked), .late(late)
  );

  wire [9:0] tmds_red, tmds_green, tmds_blue;
  vid_dvi u_dvi (.clk(clk_pix), .rst(vrst), .de(vid_de), .hsync(vid_hsync), .vsync(vid_vsync),
                 .colour(vid_colour), .bright(vid_bright), .red(tmds_red), .green(tmds_green),
                 .blue(tmds_blue));
  hdmi_phy_ecp5 u_phy (.clk_pix(clk_pix), .clk_tmds(clk_tmds), .red(tmds_red), .green(tmds_green),
                       .blue(tmds_blue), .pins(gpdi_dp));

  // two stages, so that the mix is not the longest path of the design
  wire [15:0] words = pc ^ a ^ x ^ y;
  reg [3:0] nibble;
  reg [1:0] mix;
  always @(posedge clk_25mhz) begin
    nibble <= words[3:0] ^ words[7:4] ^ words[11:8] ^ words[15:12];
    mix <= nibble[1:0] ^ nibble[3:2] ^ {1'b0, pix_hires};
  end
  assign led = {illegal, vblank, late, lost, vid_locked, pll_locked, mix};
endmodule
