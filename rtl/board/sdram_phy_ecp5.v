// sdram_phy_ecp5.v - the pins of the SDRAM on the ULX3S (phase F4, step S5,
// docs/design/memory.md, section 2.1). The chip gets the system clock inverted, through a double
// data rate register: it samples each command and each word 20 ns after the controller sends it.
// The data pins drive during a write only. Not tried on a board.
module sdram_phy_ecp5 (
  input clk,
  // from the controller
  input cke,
  input csn,
  input rasn,
  input casn,
  input wen,
  input [1:0] ba,
  input [12:0] a,
  input [1:0] dqm,
  input [15:0] dq_o,
  input dq_oe,
  output [15:0] dq_i,
  // the pins
  output sdram_clk,
  output sdram_cke,
  output sdram_csn,
  output sdram_rasn,
  output sdram_casn,
  output sdram_wen,
  output [1:0] sdram_ba,
  output [12:0] sdram_a,
  output [1:0] sdram_dqm,
  inout [15:0] sdram_d
);
  ODDRX1F u_clock (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
  assign sdram_cke = cke;
  assign sdram_csn = csn;
  assign sdram_rasn = rasn;
  assign sdram_casn = casn;
  assign sdram_wen = wen;
  assign sdram_ba = ba;
  assign sdram_a = a;
  assign sdram_dqm = dqm;
  assign sdram_d = dq_oe ? dq_o : 16'bz;
  assign dq_i = sdram_d;
endmodule
