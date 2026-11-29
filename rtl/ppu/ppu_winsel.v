// ppu_winsel.v - the two windows for one layer, or for the colour window, in the PPU2.
// sel: bit 0 invert window 1, bit 1 use it, bit 2 invert window 2, bit 3 use it.
// With both windows, the logic of $212A/$212B joins them: 0 OR, 1 AND, 2 XOR, 3 XNOR.
// Without a window, the result is 0.
module ppu_winsel (
  input in1,              // the pixel is inside window 1
  input in2,
  input [3:0] sel,
  input [1:0] logic_code,
  output out
);
  wire v1 = in1 ^ sel[0];
  wire v2 = in2 ^ sel[2];
  wire both = (logic_code == 2'd0) ? (v1 | v2) : (logic_code == 2'd1) ? (v1 & v2) :
              (logic_code == 2'd2) ? (v1 ^ v2) : !(v1 ^ v2);
  assign out = (sel[1] && sel[3]) ? both : sel[1] ? v1 : sel[3] ? v2 : 1'b0;
endmodule
