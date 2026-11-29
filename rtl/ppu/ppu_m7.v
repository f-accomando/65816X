// ppu_m7.v - the background of mode 7, in the PPU1: the position of each pixel in a playing field
// of 1024 x 1024 pixels, from the matrix ($211B-$211E), the centre ($211F, $2120), and the scroll
// ($210D, $210E), and the pixel at that position.
// For screen pixel x of line y, with X = x and Y = y, each one XOR 255 with its flip ($211A):
//   o = HOFS - CX, v = VOFS - CY, each cut to 10 bits with the sign of the 14-bit difference
//   VX = (A*o & ~63) + (B*v & ~63) + (B*Y & ~63) + CX*256 + A*X
//   VY = (C*o & ~63) + (D*v & ~63) + (D*Y & ~63) + CY*256 + C*X
// The position is (VX / 256, VY / 256). Sources: docs/design/ppu-plan.md, section 1.5.
// Line setup: from dot 8, one multiplier for the six products, 9 clk.
// Pixels: pixel x is fetched in dot 21 + x and shown in dot 22 + x. clk 0 of the dot reads the map
// (a low byte of the video memory), clk 1 the tile (a high byte), clk 2 takes the pixel.
// The registers are read while the line is drawn.
module ppu_m7 (
  input clk,
  input rst,
  input dot_en,
  input [8:0] hdot,
  input [8:0] vcnt,
  input overscan,
  input active,                 // the mode is 7
  input [7:0] m7sel,            // $211A: screen over (7-6), vertical (1) and horizontal (0) flip
  input [15:0] m7a, input [15:0] m7b, input [15:0] m7c, input [15:0] m7d,
  input [12:0] m7x, input [12:0] m7y, input [12:0] m7hofs, input [12:0] m7vofs,
  input mosaic_down,            // $2106 bit 0: the blocks down, for the two layers
  input [3:0] mosaic_line,      // the number of this line in its block
  output busy,                  // 1: the render port reads for mode 7
  output [14:0] vaddr,
  input [15:0] vdata,           // the word at vaddr, one clk later
  output [7:0] pixel            // the value of the pixel of this dot; valid in the first clk of a dot
);
  wire [8:0] vlast = overscan ? 9'd239 : 9'd224;
  wire line_on = active && (vcnt >= 9'd1) && (vcnt <= vlast);
  wire flip_x = m7sel[0];
  wire flip_y = m7sel[1];

  // ---- the operands of the line setup ----
  wire [8:0] line = vcnt - (mosaic_down ? {5'd0, mosaic_line} : 9'd0);
  wire [7:0] screen_y = line[7:0] ^ {8{flip_y}};
  wire [13:0] diff_x = {m7hofs[12], m7hofs} - {m7x[12], m7x};
  wire [13:0] diff_y = {m7vofs[12], m7vofs} - {m7y[12], m7y};
  wire [11:0] org_x = {diff_x[13], diff_x[13], diff_x[9:0]};
  wire [11:0] org_y = {diff_y[13], diff_y[13], diff_y[9:0]};

  // ---- one multiplier: signed 16 bits x signed 12 bits, from the unsigned product ----
  reg [3:0] step;               // 0 to 5: a product starts; 6: the last one arrives; 7, 8: the ends
  reg setting;
  reg [15:0] mul_a;
  reg [11:0] mul_b;
  always @* begin
    case (step)
      4'd0: begin mul_a = m7a; mul_b = org_x; end
      4'd1: begin mul_a = m7b; mul_b = org_y; end
      4'd2: begin mul_a = m7b; mul_b = {4'd0, screen_y}; end
      4'd3: begin mul_a = m7c; mul_b = org_x; end
      4'd4: begin mul_a = m7d; mul_b = org_y; end
      default: begin mul_a = m7d; mul_b = {4'd0, screen_y}; end
    endcase
  end
  wire [27:0] uprod = {12'd0, mul_a} * {16'd0, mul_b};
  wire [27:0] fix_a = mul_a[15] ? {mul_b, 16'd0} : 28'd0;
  wire [27:0] fix_b = mul_b[11] ? {mul_a, 12'd0} : 28'd0;
  reg [27:0] product;
  always @(posedge clk) product <= uprod - fix_a - fix_b;
  wire [27:0] cut = {product[27:6], 6'd0};              // the low 6 bits are dropped

  // ---- the position: VX and VY, 8 bits after the point ----
  wire [27:0] a_wide = {{12{m7a[15]}}, m7a};
  wire [27:0] c_wide = {{12{m7c[15]}}, m7c};
  wire [27:0] a_flip = flip_x ? ({a_wide[19:0], 8'd0} - a_wide) : 28'd0;   // A * 255
  wire [27:0] c_flip = flip_x ? ({c_wide[19:0], 8'd0} - c_wide) : 28'd0;
  wire [27:0] centre_x = {{7{m7x[12]}}, m7x, 8'd0};
  wire [27:0] centre_y = {{7{m7y[12]}}, m7y, 8'd0};

  reg fetch1, fetch2;           // clk 1 and clk 2 of a fetch dot
  reg [27:0] pos_x, pos_y;
  always @(posedge clk) begin
    if (rst) begin
      setting <= 1'b0; step <= 4'd0;
    end else if (dot_en && (hdot == 9'd8) && line_on) begin
      setting <= 1'b1; step <= 4'd0;
    end else if (setting) begin
      step <= step + 4'd1;
      if (step == 4'd8) setting <= 1'b0;
    end
    if (setting && (step == 4'd0)) begin pos_x <= centre_x; pos_y <= centre_y; end
    if (setting && (step >= 4'd1) && (step <= 4'd3)) pos_x <= pos_x + cut;
    if (setting && (step >= 4'd4) && (step <= 4'd6)) pos_y <= pos_y + cut;
    if (setting && (step == 4'd7)) begin pos_x <= pos_x + a_flip; pos_y <= pos_y + c_flip; end
    if (fetch2) begin
      pos_x <= flip_x ? (pos_x - a_wide) : (pos_x + a_wide);
      pos_y <= flip_x ? (pos_y - c_wide) : (pos_y + c_wide);
    end
  end

  // ---- the fetch of a pixel ----
  wire fetch0 = dot_en && line_on && (hdot >= 9'd21) && (hdot <= 9'd276);
  always @(posedge clk) begin
    fetch1 <= !rst && fetch0;
    fetch2 <= !rst && fetch1;
  end
  wire outside = (pos_x[27:18] != 10'd0) || (pos_y[27:18] != 10'd0);
  wire hidden = outside && (m7sel[7:6] == 2'd2);
  wire tile_zero = outside && (m7sel[7:6] == 2'd3);
  wire [7:0] tile = tile_zero ? 8'd0 : vdata[7:0];
  wire [14:0] map_addr = {1'b0, pos_y[17:11], pos_x[17:11]};
  wire [14:0] tile_addr = {1'b0, tile, pos_y[10:8], pos_x[10:8]};
  assign busy = fetch0 || fetch1;
  assign vaddr = fetch1 ? tile_addr : map_addr;

  // the pixel that was fetched in the dot before is the pixel of this dot
  reg [7:0] fetched, shown;
  always @(posedge clk) begin
    if (fetch2) fetched <= hidden ? 8'd0 : vdata[15:8];
    if (dot_en) shown <= fetched;
  end
  assign pixel = dot_en ? fetched : shown;
endmodule
