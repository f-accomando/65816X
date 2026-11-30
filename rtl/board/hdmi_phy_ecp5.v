// hdmi_phy_ecp5.v - the four lanes of the DVI signals on the pins of an ECP5 (step P14). clk_tmds
// is 5 times clk_pix, with edges at the same time (pll_video.v). Each lane sends 10 bits in each
// pixel clock, 2 in each clock of clk_tmds, through a double data rate register. Bit 0 goes first.
// The fourth lane is the pixel clock of the cable: 5 ones and 5 zeros.
// A bit changes each pixel clock. clk_tmds finds the change through two registers, and then loads
// the symbols: they are stable then. Not tried on a board.
module hdmi_phy_ecp5 (
  input clk_pix,
  input clk_tmds,
  input [9:0] red,
  input [9:0] green,
  input [9:0] blue,
  output [3:0] pins             // blue, green, red, clock
);
  reg [9:0] red_q, green_q, blue_q;
  reg turn = 1'b0;
  always @(posedge clk_pix) begin
    red_q <= red; green_q <= green; blue_q <= blue;
    turn <= !turn;
  end

  reg turn_s1 = 1'b0, turn_s2 = 1'b0;
  reg load = 1'b0;
  reg [9:0] send0 = 10'd0, send1 = 10'd0, send2 = 10'd0, send3 = 10'd0;
  always @(posedge clk_tmds) begin
    turn_s1 <= turn;
    turn_s2 <= turn_s1;
    load <= turn_s1 ^ turn_s2;
    send0 <= load ? blue_q : {2'b00, send0[9:2]};
    send1 <= load ? green_q : {2'b00, send1[9:2]};
    send2 <= load ? red_q : {2'b00, send2[9:2]};
    send3 <= load ? 10'b0000011111 : {2'b00, send3[9:2]};
  end

  ODDRX1F u_blue (.D0(send0[0]), .D1(send0[1]), .SCLK(clk_tmds), .RST(1'b0), .Q(pins[0]));
  ODDRX1F u_green (.D0(send1[0]), .D1(send1[1]), .SCLK(clk_tmds), .RST(1'b0), .Q(pins[1]));
  ODDRX1F u_red (.D0(send2[0]), .D1(send2[1]), .SCLK(clk_tmds), .RST(1'b0), .Q(pins[2]));
  ODDRX1F u_clock (.D0(send3[0]), .D1(send3[1]), .SCLK(clk_tmds), .RST(1'b0), .Q(pins[3]));
endmodule
