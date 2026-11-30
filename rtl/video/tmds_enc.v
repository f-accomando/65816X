// tmds_enc.v - one lane of the DVI signals (step P14): the TMDS code of the DVI 1.0 specification.
// A byte of the picture becomes a symbol of 10 bits with few changes. The encoder inverts symbols
// so that the lane sends as many ones as zeros ("running disparity"). Outside the picture the lane
// sends one of four control symbols. Bit 0 of a symbol goes first on the wire.
// The symbol comes 2 clocks after its inputs.
module tmds_enc (
  input clk,
  input rst,
  input de,                     // the pixel is in the picture
  input c0,                     // control bits, used outside the picture
  input c1,
  input [7:0] d,
  output reg [9:0] q
);
  // stage 1: each bit is the one before it, exclusive-or its bit of the byte. The inverted form
  // serves a byte with many ones. Bit 8 tells which form
  wire [3:0] ones_d = {3'd0, d[0]} + {3'd0, d[1]} + {3'd0, d[2]} + {3'd0, d[3]} + {3'd0, d[4]}
                    + {3'd0, d[5]} + {3'd0, d[6]} + {3'd0, d[7]};
  wire inverse = (ones_d > 4'd4) || ((ones_d == 4'd4) && !d[0]);
  wire [8:0] chain;
  assign chain[0] = d[0];
  assign chain[1] = chain[0] ^ d[1] ^ inverse;
  assign chain[2] = chain[1] ^ d[2] ^ inverse;
  assign chain[3] = chain[2] ^ d[3] ^ inverse;
  assign chain[4] = chain[3] ^ d[4] ^ inverse;
  assign chain[5] = chain[4] ^ d[5] ^ inverse;
  assign chain[6] = chain[5] ^ d[6] ^ inverse;
  assign chain[7] = chain[6] ^ d[7] ^ inverse;
  assign chain[8] = !inverse;

  reg [8:0] m;
  reg m_de, m_c0, m_c1;
  always @(posedge clk) begin
    if (rst) begin
      m <= 9'd0; m_de <= 1'b0; m_c0 <= 1'b0; m_c1 <= 1'b0;
    end else begin
      m <= chain; m_de <= de; m_c0 <= c0; m_c1 <= c1;
    end
  end

  // stage 2: invert the byte when it moves the disparity away from 0. "excess" is the ones of the
  // byte minus its zeros: -8 to 8
  wire [3:0] ones = {3'd0, m[0]} + {3'd0, m[1]} + {3'd0, m[2]} + {3'd0, m[3]} + {3'd0, m[4]}
                  + {3'd0, m[5]} + {3'd0, m[6]} + {3'd0, m[7]};
  wire [4:0] excess = {ones, 1'b0} - 5'd8;
  reg [4:0] disparity;          // signed
  wire balanced = (disparity == 5'd0) || (excess == 5'd0);
  wire same_side = (disparity[4] == excess[4]);
  wire invert = balanced ? !m[8] : same_side;
  wire [4:0] next = invert ? (disparity - excess + {3'd0, m[8], 1'b0})
                           : (disparity + excess - {3'd0, !m[8], 1'b0});

  wire [9:0] control = m_c1 ? (m_c0 ? 10'b1010101011 : 10'b0101010100)
                            : (m_c0 ? 10'b0010101011 : 10'b1101010100);

  always @(posedge clk) begin
    if (rst) begin
      disparity <= 5'd0; q <= 10'b1101010100;
    end else if (!m_de) begin
      disparity <= 5'd0;
      q <= control;
    end else begin
      disparity <= next;
      q <= {invert, m[8], invert ? ~m[7:0] : m[7:0]};
    end
  end
endmodule
