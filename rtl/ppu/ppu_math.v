// ppu_math.v - the end of the pixel path, in the PPU2. Today: the colours of the two screens, the
// forced blank, and the brightness. Colour math comes with step P7.
// The unit samples the registers and the layers in the first clk of each visible dot (dot_en). The
// colour memory gets the number of the main screen in that clk and the number of the sub screen in
// the next one; the pixel follows 3 clk after dot_en. Thus a register write during a dot acts from
// the next dot.
// In the 512 modes the left pixel of a pair is the sub screen and the right one the main screen.
// Visible: lines 1 to 224 (239 with overscan), dots 22 to 277.
module ppu_math (
  input clk,
  input rst,
  input dot_en,                  // first clk of a new dot
  input [8:0] hdot,
  input [8:0] vcnt,
  input overscan,
  input [7:0] inidisp,           // $2100: bit 7 forced blank, bits 3-0 brightness
  input hires,                   // modes 5 and 6
  input [2:0] main_layer,
  input [2:0] sub_layer,
  input main_direct,
  input [14:0] main_dcolour,
  input sub_direct,
  input [14:0] sub_dcolour,
  input [14:0] colour_in,        // the colour memory, one clk after its number
  output reg pix_valid,          // one clk pulse for each visible dot
  output reg [8:0] pix_x,        // 0 to 255
  output reg [8:0] pix_y,        // 0 to 238
  output reg [14:0] pix_even,    // colour before the brightness: blue, green, red
  output reg [14:0] pix_odd,     // the same as pix_even in the 256-wide modes
  output reg pix_hires,
  output reg [3:0] bright,       // the video output scales the colour by this value
  output reg [2:0] dbg_layer,    // for the tests: layer of the main screen; 7 forced blank
  output reg [2:0] dbg_sub       // the same for the sub screen
);
  wire [8:0] vlast = overscan ? 9'd239 : 9'd224;
  wire visible = (vcnt >= 9'd1) && (vcnt <= vlast) && (hdot >= 9'd22) && (hdot <= 9'd277);

  reg first, second;             // the colour memory answers for the main, then for the sub screen
  reg [8:0] s_x, s_y;
  reg [7:0] s_inidisp;
  reg [2:0] s_main, s_sub;
  reg s_hires, s_main_direct, s_sub_direct;
  reg [14:0] s_main_dcolour, s_sub_dcolour, main_colour;

  wire [14:0] sub_colour = s_sub_direct ? s_sub_dcolour : colour_in;
  wire blank = s_inidisp[7];

  always @(posedge clk) begin
    first <= 1'b0;
    second <= 1'b0;
    pix_valid <= 1'b0;
    if (rst) begin
      s_x <= 9'd0; s_y <= 9'd0; s_inidisp <= 8'h80; s_main <= 3'd0; s_sub <= 3'd0;
      s_hires <= 1'b0; s_main_direct <= 1'b0; s_sub_direct <= 1'b0;
      pix_x <= 9'd0; pix_y <= 9'd0; pix_even <= 15'd0; pix_odd <= 15'd0; pix_hires <= 1'b0;
      bright <= 4'd0; dbg_layer <= 3'd0; dbg_sub <= 3'd0;
    end else begin
      if (dot_en && visible) begin
        first <= 1'b1;
        s_x <= hdot - 9'd22;
        s_y <= vcnt - 9'd1;
        s_inidisp <= inidisp;
        s_hires <= hires;
        s_main <= main_layer;
        s_sub <= sub_layer;
        s_main_direct <= main_direct;
        s_main_dcolour <= main_dcolour;
        s_sub_direct <= sub_direct;
        s_sub_dcolour <= sub_dcolour;
      end
      if (first) begin
        second <= 1'b1;
        main_colour <= s_main_direct ? s_main_dcolour : colour_in;
      end
      if (second) begin
        pix_valid <= 1'b1;
        pix_x <= s_x;
        pix_y <= s_y;
        pix_even <= blank ? 15'd0 : (s_hires ? sub_colour : main_colour);
        pix_odd <= blank ? 15'd0 : main_colour;
        pix_hires <= s_hires;
        bright <= s_inidisp[3:0];
        dbg_layer <= blank ? 3'd7 : s_main;
        dbg_sub <= blank ? 3'd7 : s_sub;
      end
    end
  end
endmodule
