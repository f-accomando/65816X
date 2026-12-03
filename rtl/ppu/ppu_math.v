// ppu_math.v - the end of the pixel path, in the PPU2: the colours of the two screens, the colour
// window, the colour math, the forced blank, and the brightness.
// The unit samples the registers and the layers in the first clk of each visible dot (dot_en). The
// colour memory gets the number of the main screen in that clk and the number of the sub screen in
// the next one. The math takes one more clk: the pixel follows 4 clk after dot_en. Thus a register
// write during a dot acts from the next dot.
// Colour math, on each of the three parts of 5 bits:
//   base      the main screen colour, or black where the colour window clips ($2130 bits 7-6)
//   math      where $2131 selects the layer of the main screen, and $2130 bits 5-4 do not prevent it.
//             Sprites take part with the colour groups 4 to 7 only.
//   operand   the fixed colour ($2132), or with $2130 bit 1 the sub screen colour. A sub screen
//             without a layer shows the fixed colour.
//   half      $2131 bit 6, but not for a clipped pixel, and not for a sub screen without a layer
//   result    base + operand or base - operand, halved, then kept from 0 to 31
// In the 512 modes the left pixel of a pair is the sub screen and the right one the main screen.
// The left pixel takes the choices of the main pixel before it: clip, math, half. Without a layer
// it shows colour 0 of the colour memory, not the fixed colour. With $2130 bit 1 it adds the main
// colour before it, also when the colour window clipped that pixel. The first pixel of a line has
// no math.
// Visible: lines 1 to 224 (239 with overscan), dots 22 to 277.
// Sources and open points: docs/design/ppu-plan.md, section 1.5.
module ppu_math (
  input clk,
  input rst,
  input dot_en,                  // first clk of a new dot
  input [8:0] hdot,
  input [8:0] vcnt,
  input overscan,
  input [7:0] inidisp,           // $2100: bit 7 forced blank, bits 3-0 brightness
  input hires,                   // modes 5 and 6
  input [7:0] cgwsel,            // $2130
  input [7:0] cgadsub,           // $2131
  input [14:0] fixed_colour,     // $2132: blue, green, red
  input colour_window,           // the pixel is inside the colour window
  input [2:0] main_layer,
  input main_obj_high,           // the main pixel has a colour of the sprite groups 4 to 7
  input [2:0] sub_layer,
  input main_direct,
  input [14:0] main_dcolour,
  input sub_direct,
  input [14:0] sub_dcolour,
  input [14:0] colour_in,        // the colour memory, one clk after its number
  input in3d_en,                 // PPU+ 3D layer enable (mode 2 only)
  input [1:0] in3d_prio,         // 0=backdrop, 1=mid, 2=front, 3=top
  input [15:0] in3d_pix,         // {cov, B[4:0], G[4:0], R[4:0]}
  output reg pix_valid,          // one clk pulse for each visible dot
  output reg [8:0] pix_x,        // 0 to 255
  output reg [8:0] pix_y,        // 0 to 238
  output reg [14:0] pix_even,    // colour before the brightness: blue, green, red
  output reg [14:0] pix_odd,     // the same as pix_even in the 256-wide modes
  output reg pix_hires,
  output reg [3:0] bright,       // the video output scales the colour by this value
  output reg [3:0] dbg_layer,    // for the tests: layer of the main screen, 7 forced blank; bit 3: math
  output reg [2:0] dbg_sub       // layer of the sub screen
);
  wire [8:0] vlast = overscan ? 9'd239 : 9'd224;
  wire visible = (vcnt >= 9'd1) && (vcnt <= vlast) && (hdot >= 9'd22) && (hdot <= 9'd277);

  // ---- the choices of the dot ----
  reg first, second, third;      // main colour, then sub colour, then the math
  reg [8:0] s_x, s_y;
  reg [7:0] s_inidisp;
  reg [2:0] s_main, s_sub;
  reg s_hires, s_main_direct, s_sub_direct, s_window, s_obj_high;
  reg [14:0] s_main_dcolour, s_sub_dcolour, s_fixed;
  reg [7:0] s_cgwsel, s_cgadsub;
  reg [14:0] main_colour, sub_colour;
  reg s_in3d_hit;
  reg [14:0] s_in3d_col;

  // ---- the math ----
  // the codes of $2130: 0 nowhere, 1 outside the colour window, 2 inside, 3 everywhere
  wire clip = (s_cgwsel[7] && s_window) || (s_cgwsel[6] && !s_window);
  wire prevent = (s_cgwsel[5] && s_window) || (s_cgwsel[4] && !s_window);
  wire layer_on = (s_main == 3'd0) ? s_cgadsub[5] : (s_main == 3'd1) ? s_cgadsub[0] :
                  (s_main == 3'd2) ? s_cgadsub[1] : (s_main == 3'd3) ? s_cgadsub[2] :
                  (s_main == 3'd4) ? s_cgadsub[3] : (s_cgadsub[4] && s_obj_high);
  wire acts = layer_on && !prevent;
  wire sub_empty = (s_sub == 3'd0);
  wire [14:0] under = sub_empty ? s_fixed : sub_colour;
  wire [14:0] base = clip ? 15'd0 : main_colour;
  wire [14:0] operand = s_cgwsel[1] ? under : s_fixed;
  wire half = s_cgadsub[6] && !clip && !(s_cgwsel[1] && sub_empty);

  // the choices of the main pixel before this one, for the left pixel of the 512 modes
  reg prev_acts, prev_half, prev_clip;
  reg [14:0] prev_main;
  wire at_edge = (s_x == 9'd0);
  wire left_acts = prev_acts && !at_edge;
  // an empty sub screen gives colour 0 here: its number in the colour memory is 0
  wire [14:0] left_base = (prev_clip && !at_edge) ? 15'd0 : sub_colour;
  wire [14:0] left_operand = s_cgwsel[1] ? prev_main : s_fixed;

  wire [14:0] main_sum, left_sum;
  ppu_blend u_main (.a(base), .b(operand), .subtract(s_cgadsub[7]), .half(half), .out(main_sum));
  ppu_blend u_left (.a(left_base), .b(left_operand), .subtract(s_cgadsub[7]), .half(prev_half),
                    .out(left_sum));
  wire [14:0] right_pixel = acts ? main_sum : base;
  wire [14:0] left_pixel = left_acts ? left_sum : left_base;
  wire blank = s_inidisp[7];

  always @(posedge clk) begin
    first <= 1'b0;
    second <= 1'b0;
    third <= 1'b0;
    pix_valid <= 1'b0;
    if (rst) begin
      s_x <= 9'd0; s_y <= 9'd0; s_inidisp <= 8'h80; s_main <= 3'd0; s_sub <= 3'd0;
      s_hires <= 1'b0; s_main_direct <= 1'b0; s_sub_direct <= 1'b0; s_window <= 1'b0;
      s_obj_high <= 1'b0; s_cgwsel <= 8'd0; s_cgadsub <= 8'd0; s_fixed <= 15'd0;
      s_in3d_hit <= 1'b0; s_in3d_col <= 15'd0;
      prev_acts <= 1'b0; prev_half <= 1'b0; prev_clip <= 1'b0; prev_main <= 15'd0;
      pix_x <= 9'd0; pix_y <= 9'd0; pix_even <= 15'd0; pix_odd <= 15'd0; pix_hires <= 1'b0;
      bright <= 4'd0; dbg_layer <= 4'd0; dbg_sub <= 3'd0;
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
        s_window <= colour_window;
        s_obj_high <= main_obj_high;
        s_cgwsel <= cgwsel;
        s_cgadsub <= cgadsub;
        s_fixed <= fixed_colour;
        s_in3d_hit <= in3d_en && in3d_pix[15] &&
                      ((in3d_prio == 2'd3) ||
                       (in3d_prio == 2'd2 && main_layer != 3'd4) ||
                       (in3d_prio == 2'd1 && main_layer != 3'd4 && main_layer != 3'd1) ||
                       (in3d_prio == 2'd0 && main_layer == 3'd5));
        s_in3d_col <= in3d_pix[14:0];
      end
      if (first) begin
        second <= 1'b1;
        main_colour <= s_in3d_hit ? s_in3d_col : (s_main_direct ? s_main_dcolour : colour_in);
      end
      if (second) begin
        third <= 1'b1;
        sub_colour <= s_sub_direct ? s_sub_dcolour : colour_in;
      end
      if (third) begin
        prev_acts <= acts;
        prev_half <= half;
        prev_clip <= clip;
        prev_main <= main_colour;
        pix_valid <= 1'b1;
        pix_x <= s_x;
        pix_y <= s_y;
        pix_even <= blank ? 15'd0 : (s_hires ? left_pixel : right_pixel);
        pix_odd <= blank ? 15'd0 : right_pixel;
        pix_hires <= s_hires;
        bright <= s_inidisp[3:0];
        dbg_layer <= blank ? 4'd7 : {acts, s_main};
        dbg_sub <= blank ? 3'd7 : s_sub;
      end
    end
  end
endmodule
