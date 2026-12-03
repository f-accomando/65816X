// ppu_stub.v - for the fault checks of the HDMA (sim/hdma_run.py): it takes the place of
// ppu_top.v, with the timing of the video part and its product $2134-$2136, and without a picture.
// The runs of the fault checks also end one frame earlier. $2133 does nothing here: 224 lines.
`timescale 1ns/1ps
module ppu_top (
  input clk,
  input rst,
  input mce,
  input pal,
  input hv_gate,
  input [23:0] addr,
  input rd,
  input wr,
  input [7:0] wdata,
  output reg [7:0] rdata,
  output hit,
  output vblank,
  output [10:0] pos_clk,
  output [8:0] pos_line,
  output pos_tick,
  output pos_hblank,
  output pos_skip153,
  // no picture
  output pix_valid,
  output [8:0] pix_x,
  output [8:0] pix_y,
  output [14:0] pix_even,
  output [14:0] pix_odd,
  output pix_hires,
  output [3:0] bright,
  output vid_frame_start,
  output vid_field,
  output vid_interlace,
  output vid_overscan,
  input in3d_en,
  input [1:0] in3d_prio,
  input [15:0] in3d_pix
);
  assign pix_valid = 1'b0;
  assign pix_x = 9'd0;
  assign pix_y = 9'd0;
  assign pix_even = 15'd0;
  assign pix_odd = 15'd0;
  assign pix_hires = 1'b0;
  assign bright = 4'd0;
  assign vid_frame_start = 1'b0;
  assign vid_field = 1'b0;
  assign vid_interlace = 1'b0;
  assign vid_overscan = 1'b0;
  wire [8:0] hdot;
  wire field, dot_en, frame_start;

  ppu_timing u_timing (
    .clk(clk), .rst(rst), .mce(mce), .pal(pal), .interlace(1'b0), .overscan(1'b0),
    .hclk(pos_clk), .hdot(hdot), .vcnt(pos_line), .field(field), .dot_en(dot_en), .tick(pos_tick),
    .hblank(pos_hblank), .vblank(vblank), .frame_start(frame_start), .skip_dot153(pos_skip153)
  );

  assign hit = (addr[22] == 1'b0) && (addr[15:6] == 10'h084);

  reg [7:0] latch, m7b;
  reg [15:0] m7a;
  wire [23:0] product = m7a * m7b;      // the test programs write positive values only
  always @(posedge clk) begin
    rdata <= (addr[5:0] == 6'h34) ? product[7:0] : (addr[5:0] == 6'h35) ? product[15:8] :
             (addr[5:0] == 6'h36) ? product[23:16] : 8'h00;
    if (rst) begin latch <= 8'h00; m7a <= 16'h0000; m7b <= 8'h00; end
    else if (wr && hit) begin
      if (addr[5:0] == 6'h1B) begin m7a <= {wdata, latch}; latch <= wdata; end
      if (addr[5:0] == 6'h1C) m7b <= wdata;
    end
  end
endmodule
