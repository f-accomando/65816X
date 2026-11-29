// ppu_win.v - the windows (PPU2): for the current pixel, one bit for each layer and one for the
// colour window. A window holds the pixels from its left edge to its right edge, both included.
// With the left edge after the right one, it holds no pixel.
// in_win: bits 0-3 the backgrounds 1-4, bit 4 the sprites, bit 5 the colour window.
// Sources and open points: docs/design/ppu-plan.md, section 1.5.
module ppu_win (
  input [7:0] x,
  input [7:0] wh0, input [7:0] wh1, input [7:0] wh2, input [7:0] wh3,   // $2126-$2129
  input [7:0] w12sel, input [7:0] w34sel, input [7:0] wobjsel,          // $2123-$2125
  input [7:0] wbglog, input [7:0] wobjlog,                              // $212A, $212B
  output [5:0] in_win
);
  wire in1 = (x >= wh0) && (x <= wh1);
  wire in2 = (x >= wh2) && (x <= wh3);

  // one wire for each output: sim/vsim.py does not connect an output to one bit of a vector
  wire b1, b2, b3, b4, ob, cw;
  ppu_winsel u_bg1 (.in1(in1), .in2(in2), .sel(w12sel[3:0]), .logic_code(wbglog[1:0]), .out(b1));
  ppu_winsel u_bg2 (.in1(in1), .in2(in2), .sel(w12sel[7:4]), .logic_code(wbglog[3:2]), .out(b2));
  ppu_winsel u_bg3 (.in1(in1), .in2(in2), .sel(w34sel[3:0]), .logic_code(wbglog[5:4]), .out(b3));
  ppu_winsel u_bg4 (.in1(in1), .in2(in2), .sel(w34sel[7:4]), .logic_code(wbglog[7:6]), .out(b4));
  ppu_winsel u_obj (.in1(in1), .in2(in2), .sel(wobjsel[3:0]), .logic_code(wobjlog[1:0]), .out(ob));
  ppu_winsel u_col (.in1(in1), .in2(in2), .sel(wobjsel[7:4]), .logic_code(wobjlog[3:2]), .out(cw));
  assign in_win = {cw, ob, b4, b3, b2, b1};
endmodule
