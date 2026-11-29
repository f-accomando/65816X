// ppu_blend.v - one colour math operation: a + b or a - b on the three parts of 5 bits (blue,
// green, red), halved if asked, and kept from 0 to 31.
module ppu_blend (
  input [14:0] a,
  input [14:0] b,
  input subtract,
  input half,
  output [14:0] out
);
  wire [5:0] add_r = {1'b0, a[4:0]} + {1'b0, b[4:0]};
  wire [5:0] add_g = {1'b0, a[9:5]} + {1'b0, b[9:5]};
  wire [5:0] add_b = {1'b0, a[14:10]} + {1'b0, b[14:10]};
  // bit 5 of a difference: the result is below 0
  wire [5:0] sub_r = {1'b0, a[4:0]} - {1'b0, b[4:0]};
  wire [5:0] sub_g = {1'b0, a[9:5]} - {1'b0, b[9:5]};
  wire [5:0] sub_b = {1'b0, a[14:10]} - {1'b0, b[14:10]};
  wire [4:0] low_r = sub_r[5] ? 5'd0 : sub_r[4:0];
  wire [4:0] low_g = sub_g[5] ? 5'd0 : sub_g[4:0];
  wire [4:0] low_b = sub_b[5] ? 5'd0 : sub_b[4:0];

  wire [4:0] r = subtract ? (half ? {1'b0, low_r[4:1]} : low_r) :
                 (half ? add_r[5:1] : (add_r[5] ? 5'd31 : add_r[4:0]));
  wire [4:0] g = subtract ? (half ? {1'b0, low_g[4:1]} : low_g) :
                 (half ? add_g[5:1] : (add_g[5] ? 5'd31 : add_g[4:0]));
  wire [4:0] blue = subtract ? (half ? {1'b0, low_b[4:1]} : low_b) :
                    (half ? add_b[5:1] : (add_b[5] ? 5'd31 : add_b[4:0]));
  assign out = {blue, g, r};
endmodule
