// pll_video.v - the clocks of the video output from the 25 MHz oscillator of the board (step P14):
// the pixel clock of 25 MHz and the bit clock of 125 MHz, with edges at the same time. The
// oscillator of the PLL runs at 625 MHz. The values are those that the tool ecppll of the ECP5
// project writes for these frequencies, as far as known. Not tried on a board.
module pll_video (
  input clk_25mhz,
  output clk_tmds,              // 125 MHz
  output clk_pix,               // 25 MHz
  output locked
);
  (* ICP_CURRENT="12", LPF_RESISTOR="8", MFG_ENABLE_FILTEROPAMP="1", MFG_GMCREF_SEL="2",
     FREQUENCY_PIN_CLKI="25", FREQUENCY_PIN_CLKOP="125", FREQUENCY_PIN_CLKOS="25" *)
  EHXPLLL #(
    .PLLRST_ENA("DISABLED"), .INTFB_WAKE("DISABLED"), .STDBY_ENABLE("DISABLED"),
    .DPHASE_SOURCE("DISABLED"), .OUTDIVIDER_MUXA("DIVA"), .OUTDIVIDER_MUXB("DIVB"),
    .OUTDIVIDER_MUXC("DIVC"), .OUTDIVIDER_MUXD("DIVD"), .CLKI_DIV(1), .CLKFB_DIV(5),
    .CLKOP_ENABLE("ENABLED"), .CLKOP_DIV(5), .CLKOP_CPHASE(2), .CLKOP_FPHASE(0),
    .CLKOS_ENABLE("ENABLED"), .CLKOS_DIV(25), .CLKOS_CPHASE(2), .CLKOS_FPHASE(0),
    .FEEDBK_PATH("CLKOP")
  ) u_pll (
    .CLKI(clk_25mhz), .CLKFB(clk_tmds), .CLKOP(clk_tmds), .CLKOS(clk_pix), .LOCK(locked),
    .RST(1'b0), .STDBY(1'b0), .PHASESEL0(1'b0), .PHASESEL1(1'b0), .PHASEDIR(1'b1),
    .PHASESTEP(1'b1), .PHASELOADREG(1'b1), .PLLWAKESYNC(1'b0), .ENCLKOP(1'b0), .ENCLKOS(1'b0)
  );
endmodule
