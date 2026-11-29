// ppu_prio.v - the front pixel of one screen, in the PPU2: its colour number in the colour memory,
// or its direct colour. The backgrounds and the sprites.
// Front to back (S: a sprite of priority 0 to 3; H: priority bit 1 of the tile; L: 0):
//   mode 0:       S3 1H 2H S2 1L 2L S1 3H 4H S0 3L 4L
//   mode 1:       S3 1H 2H S2 1L 2L S1 3H S0 3L; with $2105 bit 3, 3H comes before S3
//   modes 2 to 5: S3 1H S2 2H S1 1L S0 2L
//   mode 6:       S3 1H S2 S1 1L S0
//   mode 7:       S3 S2 S1 1L S0
//   with $2133 bit 6: S3 S2 2H S1 1L S0 2L (EXTBG; layer 1 has no priority bit)
// Each place has a number: the lower number is in front. The sprites have the same numbers in all
// modes: 1, 4, 7, and 10.
// Colour numbers: 8 planes: the number itself. 4 planes: palette x 16 + number. 2 planes: palette
// x 4 + number, and in mode 0 + (layer - 1) x 32. Sprites: 128 + palette x 16 + number. The
// backdrop is colour 0.
// Mode 7: the number of layer 1 has 8 bits, the one of layer 2 has 7 bits; pal1 is 0.
// Direct colour (modes 3, 4, and 7, layer 1, $2130 bit 0): the number BBGGGRRR and the palette bits
// b g r give blue BBb00, green GGGg0, red RRRr0.
module ppu_prio (
  input [2:0] mode,
  input bg3_front,              // $2105 bit 3
  input direct_on,              // $2130 bit 0
  input extbg,                  // $2133 bit 6
  input [4:0] enable,           // $212C or $212D
  input [3:0] opaque,
  input [3:0] pri,
  input [2:0] pal1, input [2:0] pal2, input [2:0] pal3, input [2:0] pal4,
  input [7:0] num1, input [7:0] num2, input [7:0] num3, input [7:0] num4,
  input [8:0] sprite,           // priority (2), palette (3), colour (4); colour 0: no sprite
  output [2:0] layer,           // 0 backdrop, 1 to 4 a background, 5 the sprites
  output reg [7:0] index,
  output direct,                // 1: use direct_colour
  output [14:0] direct_colour
);
  wire [3:0] in_mode = (mode == 3'd0) ? 4'b1111 : (mode == 3'd1) ? 4'b0111 : (mode == 3'd6) ? 4'b0001 :
                       (mode == 3'd7) ? {2'b00, extbg, 1'b1} : 4'b0011;
  wire [3:0] shown = opaque & enable[3:0] & in_mode;
  wire [3:0] hi = shown & pri;
  wire [3:0] lo = shown & ~pri;
  wire deep1 = (mode == 3'd3) || (mode == 3'd4) || (mode == 3'd7);  // layer 1 has 8 planes
  wire shallow2 = (mode == 3'd4) || (mode == 3'd5);       // layer 2 has 2 planes

  wire pairs_first = (mode == 3'd0) || (mode == 3'd1);   // layers 1 and 2 share a place of the front
  reg [2:0] bg;                 // the front background, and its place
  reg [3:0] place;
  always @* begin
    if (mode == 3'd1 && bg3_front && hi[2]) begin bg = 3'd3; place = 4'd0; end
    else if (hi[0]) begin bg = 3'd1; place = 4'd2; end
    else if (hi[1]) begin bg = 3'd2; place = pairs_first ? 4'd3 : 4'd5; end
    else if (lo[0]) begin bg = 3'd1; place = pairs_first ? 4'd5 : 4'd8; end
    else if (lo[1]) begin bg = 3'd2; place = pairs_first ? 4'd6 : 4'd11; end
    else if (hi[2]) begin bg = 3'd3; place = 4'd8; end
    else if (hi[3]) begin bg = 3'd4; place = 4'd9; end
    else if (lo[2]) begin bg = 3'd3; place = 4'd11; end
    else if (lo[3]) begin bg = 3'd4; place = 4'd12; end
    else begin bg = 3'd0; place = 4'd15; end
  end

  wire [3:0] s_place = (sprite[8:7] == 2'd3) ? 4'd1 : (sprite[8:7] == 2'd2) ? 4'd4 :
                       (sprite[8:7] == 2'd1) ? 4'd7 : 4'd10;
  wire s_front = enable[4] && (sprite[3:0] != 4'd0) && (s_place < place);
  assign layer = s_front ? 3'd5 : bg;

  always @* begin
    case (layer)
      3'd1: index = (mode == 3'd0) ? {3'b000, pal1, num1[1:0]} : (deep1 ? num1 : {1'b0, pal1, num1[3:0]});
      3'd2: index = (mode == 3'd7) ? num2 : (mode == 3'd0) ? {3'b001, pal2, num2[1:0]} :
                    (shallow2 ? {3'b000, pal2, num2[1:0]} : {1'b0, pal2, num2[3:0]});
      3'd3: index = (mode == 3'd0) ? {3'b010, pal3, num3[1:0]} : {3'b000, pal3, num3[1:0]};
      3'd4: index = {3'b011, pal4, num4[1:0]};
      3'd5: index = {1'b1, sprite[6:4], sprite[3:0]};
      default: index = 8'd0;
    endcase
  end

  assign direct = direct_on && deep1 && (layer == 3'd1);
  assign direct_colour = {num1[7:6], pal1[2], 2'b00, num1[5:3], pal1[1], 1'b0, num1[2:0], pal1[0], 1'b0};
endmodule
