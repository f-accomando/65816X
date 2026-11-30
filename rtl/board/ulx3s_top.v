// ulx3s_top.v - the system on the ULX3S board with the LFE5U-85F (phase F1b). The first version is
// for place and route: it gives the resources and the highest clock frequency. It has no picture
// output (step P14) and no memory of the board (phase F4). The system runs on the 25 MHz
// oscillator, and the cartridge is the ROM in block memory (rom.hex).
//   btn1     reset while it is pressed
//   led 7    an unknown instruction
//   led 6    the vertical blank
//   led 5-0  a mix of the picture and of the processor registers, so that synthesis keeps them
// Not run on a board.
module ulx3s_top (
  input clk_25mhz,
  input btn1,
  output [7:0] led,
  output wifi_gpio0
);
  // high: the second processor of the board does not take the board over
  assign wifi_gpio0 = 1'b1;

  // the reset lasts 128 clocks after the start and after the button
  reg [1:0] button = 2'b00;
  reg [7:0] count = 8'd0;
  always @(posedge clk_25mhz) begin
    button <= {button[0], btn1};
    if (button[1]) count <= 8'd0;
    else if (!count[7]) count <= count + 8'd1;
  end
  wire rst = !count[7];

  wire [15:0] pc, a, x, y;
  wire vblank, illegal, pix_valid, pix_hires;
  wire [8:0] pix_x, pix_y;
  wire [14:0] pix_even, pix_odd;
  wire [3:0] bright;
  // the master clock of the console, 21.47727 MHz: 25 MHz * 3689767234 / 2^32. The processor
  // and the DMA count it too; the HDMA counts the clocks of the oscillator until step S7.
  wire mce;
  mclk_nco u_nco (.clk(clk_25mhz), .rst(rst), .step(32'd3689767234), .mce(mce));

  snes_plus_top u_system (
    .clk(clk_25mhz), .rst(rst), .mce(mce), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y), .dbg_vblank(vblank),
    .dbg_illegal(illegal), .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_even(pix_even),
    .pix_odd(pix_odd), .pix_hires(pix_hires), .bright(bright)
  );

  // two stages, so that the mix is not the longest path of the design
  wire [15:0] words = pc ^ a ^ x ^ y;
  reg [14:0] colours;
  reg [5:0] place, mix;
  always @(posedge clk_25mhz) begin
    if (pix_valid) begin
      colours <= pix_even ^ pix_odd;
      place <= pix_x[5:0] ^ pix_y[5:0] ^ {pix_hires, pix_x[8:6], pix_y[7:6]} ^ {pix_y[8], 1'b0, bright};
    end
    mix <= colours[5:0] ^ colours[11:6] ^ {3'b000, colours[14:12]} ^ place ^ words[5:0] ^ words[11:6] ^
           {2'b00, words[15:12]};
  end
  assign led = {illegal, vblank, mix};
endmodule
