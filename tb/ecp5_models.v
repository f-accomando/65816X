// ecp5_models.v - simulation only: the two cells of the ECP5 that rtl/board/ uses. Synthesis takes
// the cells of the chip, and never reads this file.
`timescale 1ns/1ps

// the double data rate output register: D0 while the clock is high, D1 while it is low
module ODDRX1F (
  input D0,
  input D1,
  input SCLK,
  input RST,
  output Q
);
  reg first = 1'b0, second = 1'b0;
  always @(posedge SCLK) begin
    first <= RST ? 1'b0 : D0;
    second <= RST ? 1'b0 : D1;
  end
  assign Q = SCLK ? first : second;
endmodule

// the PLL, with CLKOP as its feedback: CLKOP runs CLKFB_DIV / CLKI_DIV times as fast as CLKI, and
// CLKOS CLKOP_DIV / CLKOS_DIV times as fast as CLKOP. The model holds only the case where CLKOS
// runs as fast as CLKI: it is CLKI. The phases and the filter have no effect here.
module EHXPLLL #(
  parameter PLLRST_ENA = "", parameter INTFB_WAKE = "", parameter STDBY_ENABLE = "",
  parameter DPHASE_SOURCE = "", parameter OUTDIVIDER_MUXA = "", parameter OUTDIVIDER_MUXB = "",
  parameter OUTDIVIDER_MUXC = "", parameter OUTDIVIDER_MUXD = "", parameter CLKI_DIV = 1,
  parameter CLKFB_DIV = 1, parameter CLKOP_ENABLE = "", parameter CLKOP_DIV = 8,
  parameter CLKOP_CPHASE = 0, parameter CLKOP_FPHASE = 0, parameter CLKOS_ENABLE = "",
  parameter CLKOS_DIV = 8, parameter CLKOS_CPHASE = 0, parameter CLKOS_FPHASE = 0,
  parameter FEEDBK_PATH = ""
) (
  input CLKI, input CLKFB, input RST, input STDBY, input PHASESEL0, input PHASESEL1,
  input PHASEDIR, input PHASESTEP, input PHASELOADREG, input PLLWAKESYNC, input ENCLKOP,
  input ENCLKOS,
  output reg CLKOP, output CLKOS, output reg LOCK
);
  localparam integer TIMES = CLKFB_DIV / CLKI_DIV;
  assign CLKOS = CLKI;

  initial begin
    CLKOP = 1'b0;
    LOCK = 1'b0;
    if (FEEDBK_PATH != "CLKOP" || CLKFB_DIV % CLKI_DIV != 0 || TIMES * CLKOP_DIV != CLKOS_DIV) begin
      $display("FAIL: the model of the PLL needs CLKOS as fast as CLKI (%0d * %0d != %0d)", TIMES,
               CLKOP_DIV, CLKOS_DIV);
      $fatal(1);
    end
  end

  real previous = 0.0, period = 0.0;
  integer edges = 0, k;
  always @(posedge CLKI) begin
    period = $realtime - previous;
    previous = $realtime;
    if (edges >= 4) LOCK <= 1'b1;
    if (edges >= 2) begin
      CLKOP = 1'b1;
      for (k = 1; k < 2 * TIMES; k = k + 1) #(period / (2 * TIMES)) CLKOP = !CLKOP;
    end
    edges = edges + 1;
  end
endmodule
