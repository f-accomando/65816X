// vid_level.v - one colour of a pixel at a brightness (step P14): 5 bits and the brightness of
// $2100 give 8 bits, round(colour * brightness * 255 / (31 * 15)), the formula of sim/ppu_cmp.py.
// No document gives the formula of the console. The value comes 2 clocks after its inputs.
module vid_level (
  input clk,
  input [4:0] colour,
  input [3:0] bright,
  output reg [7:0] level
);
  // stage 1: colour * bright, 0 to 465
  wire [8:0] part0 = bright[0] ? {4'd0, colour} : 9'd0;
  wire [8:0] part1 = bright[1] ? {3'd0, colour, 1'b0} : 9'd0;
  wire [8:0] part2 = bright[2] ? {2'd0, colour, 2'b00} : 9'd0;
  wire [8:0] part3 = bright[3] ? {1'b0, colour, 3'b000} : 9'd0;
  reg [8:0] product;
  always @(posedge clk) product <= part0 + part1 + part2 + part3;

  // stage 2: the formula is (17 * product + 15) / 31. As 31 = 32 - 1, the upper bits of a number n
  // are a part of n / 31, and the rest is n[4:0] plus that part. Two such steps and one comparison
  // give the quotient
  wire [12:0] n = {product, 4'b0000} + {4'd0, product} + 13'd15;     // up to 7920
  wire [7:0] q0 = n[12:5];                                            // up to 247
  wire [8:0] r0 = {4'd0, n[4:0]} + {1'b0, q0};                        // up to 278
  wire [3:0] q1 = r0[8:5];                                            // up to 8
  wire [5:0] r1 = {1'b0, r0[4:0]} + {2'd0, q1};                       // up to 39
  wire q2 = (r1 >= 6'd31);
  always @(posedge clk) level <= q0 + {4'd0, q1} + {7'd0, q2};
endmodule
