// ppu_bgpix.v - the pixels of one background, in the PPU1: three tile columns (the one that the
// sequencer fetched, the next one, and the current one) and the choice of the bits of this dot.
// A fine scroll takes the first pixels from the current column and the rest from the next one.
// Pixels of the screen start at dot 22, thus the dot in a slot gives the pixel in the column.
// In the 512 modes (hires) a column holds 16 pixels of two tiles; each dot gives two of them: the
// even one for the sub screen and the odd one for the main screen. Else both screens get the same.
// Mosaic: each pixel of a block shows the first one (ppu_mosaic.v). In the 512 modes this is the
// even pixel of the first dot, on both screens.
module ppu_bgpix (
  input clk,
  input dot_en,
  input mosaic,                 // $2106: this layer shows blocks
  input first,                  // the pixel of this dot is the first one of its block
  input slot_start,             // first clk of a slot: the columns move on
  input load,                   // the tile of this layer is on the inputs
  input [4:0] attr,             // horizontal mirror, priority, palette (3 bits)
  input [63:0] planes,
  input hires,
  input [8:0] hdot,
  input [2:0] fine,             // low 3 bits of the horizontal scroll
  output opaque_main,
  output opaque_sub,
  output priority_bit,
  output [2:0] palette,
  output [7:0] number_main,     // colour number in the tile; 0 is transparent
  output [7:0] number_sub
);
  reg [68:0] fetched, ahead, current;       // {attr, planes}

  always @(posedge clk) begin
    if (load) fetched <= {attr, planes};
    if (slot_start) begin
      current <= ahead;
      ahead <= fetched;
    end
  end

  // in the first clk of a slot the columns have not moved yet: look at the new ones
  wire [68:0] now = slot_start ? ahead : current;
  wire [68:0] then_ = slot_start ? fetched : ahead;
  wire [2:0] in_slot = hdot[2:0] - 3'd6;
  wire [3:0] sum = {1'b0, in_slot} + {1'b0, fine};
  wire [68:0] column = sum[3] ? then_ : now;
  wire [4:0] column_attr = column[68:64];
  wire mirror = column_attr[4];
  wire [63:0] bits = column[63:0];

  // 256 modes: one bit of each of the 8 planes
  wire [2:0] which = mirror ? sum[2:0] : (3'd7 - sum[2:0]);
  wire [7:0] p0 = bits[7:0],   p1 = bits[15:8],  p2 = bits[23:16], p3 = bits[31:24];
  wire [7:0] p4 = bits[39:32], p5 = bits[47:40], p6 = bits[55:48], p7 = bits[63:56];
  wire [7:0] plain = {p7[which], p6[which], p5[which], p4[which], p3[which], p2[which], p1[which], p0[which]};

  // 512 modes: pixel 0 to 15 of the column; the first tile holds 0 to 7
  wire [3:0] even_at = {sum[2:0], 1'b0};
  wire [3:0] odd_at = {sum[2:0], !mosaic};  // a block shows the left pixel on both screens
  wire [3:0] even_f = mirror ? (4'd15 - even_at) : even_at;
  wire [3:0] odd_f = mirror ? (4'd15 - odd_at) : odd_at;
  wire [31:0] even_tile = even_f[3] ? bits[63:32] : bits[31:0];
  wire [31:0] odd_tile = odd_f[3] ? bits[63:32] : bits[31:0];
  wire [2:0] even_bit = 3'd7 - even_f[2:0];
  wire [2:0] odd_bit = 3'd7 - odd_f[2:0];
  wire [7:0] e0 = even_tile[7:0], e1 = even_tile[15:8], e2 = even_tile[23:16], e3 = even_tile[31:24];
  wire [7:0] o0 = odd_tile[7:0],  o1 = odd_tile[15:8],  o2 = odd_tile[23:16],  o3 = odd_tile[31:24];
  wire [7:0] even_number = {4'd0, e3[even_bit], e2[even_bit], e1[even_bit], e0[even_bit]};
  wire [7:0] odd_number = {4'd0, o3[odd_bit], o2[odd_bit], o1[odd_bit], o0[odd_bit]};

  // the pixel of this dot
  wire [7:0] live_main = hires ? odd_number : plain;
  wire [7:0] live_sub = hires ? even_number : plain;

  // mosaic: {priority, palette, number} of the first pixel of the block, for its other pixels
  wire take = dot_en && first;
  wire hold = mosaic && !take;
  reg [11:0] held;
  always @(posedge clk) if (take) held <= {column_attr[3:0], live_sub};

  assign number_main = hold ? held[7:0] : live_main;
  assign number_sub = hold ? held[7:0] : live_sub;
  assign opaque_main = (number_main != 8'd0);
  assign opaque_sub = (number_sub != 8'd0);
  assign priority_bit = hold ? held[11] : column_attr[3];
  assign palette = hold ? held[10:8] : column_attr[2:0];
endmodule
