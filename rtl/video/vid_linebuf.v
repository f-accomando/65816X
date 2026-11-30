// vid_linebuf.v - a ring of 8 lines of the SNES picture between the system clock and the pixel clock
// (step P13). Each line holds 512 pixels: colour (15 bits) and brightness (4 bits). The pixel 2x of
// a dot is its left half, 2x+1 its right half. One block memory with one write port and one read
// port, each with its clock.
module vid_linebuf (
  input wclk,
  input we,
  input [11:0] waddr,           // line of the ring (3 bits), place in the line (9 bits)
  input [18:0] wdata,           // brightness, colour
  input rclk,
  input [11:0] raddr,
  output reg [18:0] rdata       // 1 clock after raddr
);
  reg [18:0] mem [0:4095];
  always @(posedge wclk) if (we) mem[waddr] <= wdata;
  always @(posedge rclk) rdata <= mem[raddr];
endmodule
