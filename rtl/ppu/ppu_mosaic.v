// ppu_mosaic.v - the blocks of the mosaic ($2106), in the PPU1: one pair of counters for all
// backgrounds. A block is size + 1 pixels wide and high, and all its pixels show its upper left one.
// Across: the blocks start at screen pixel 0 (dot 22). "first" says that the pixel of this dot is
// the first one of its block; it is read in the first clk of the dot (ppu_bgpix.v).
// Down: voffset is the number of the line in its block. The blocks start again at line 1, and at
// the line of a write of $2106 that gives a new size, or the mosaic to a first layer (ppu_regs.v).
// ppu_bgfetch.v reads the line voffset lines higher.
module ppu_mosaic (
  input clk,
  input rst,
  input dot_en,
  input [8:0] hdot,
  input [8:0] vcnt,
  input [3:0] size,             // $2106 bits 7 to 4: the block has size + 1 pixels
  input restart,                // a write starts the blocks again in this clk
  output first,
  output reg [3:0] voffset
);
  // ">=" and not "==": a smaller size in the middle of a block cannot lose the counter
  reg [3:0] across;             // the place of the pixel before this one in its block
  assign first = (hdot == 9'd22) || (across >= size);

  always @(posedge clk) begin
    if (dot_en) across <= first ? 4'd0 : (across + 4'd1);
    if (rst || restart) voffset <= 4'd0;
    else if (dot_en && (hdot == 9'd0))
      voffset <= ((vcnt <= 9'd1) || (voffset >= size)) ? 4'd0 : (voffset + 4'd1);
  end
endmodule
