// ppup_fifo.v - 16-bit x 512 command FIFO for PPU+ (step X2, docs/design/ppup-formats.md).
module ppup_fifo (
  input clk,
  input rst,
  input wr,
  input [15:0] wdata,
  input rd,
  output reg [15:0] rdata,
  output full,
  output empty,
  output reg [9:0] count
);
  reg [15:0] mem [0:511];
  reg [8:0] wptr, rptr;

  assign full = (count == 10'd512);
  assign empty = (count == 10'd0);

  wire do_wr = wr && !full;
  wire do_rd = rd && !empty;

  always @(posedge clk) begin
    if (do_wr) mem[wptr] <= wdata;
    if (do_rd) rdata <= mem[rptr];
    if (rst) begin
      wptr <= 9'd0;
      rptr <= 9'd0;
      count <= 10'd0;
      rdata <= 16'd0;
    end else begin
      if (do_wr) wptr <= wptr + 9'd1;
      if (do_rd) rptr <= rptr + 9'd1;
      if (do_wr && !do_rd) count <= count + 10'd1;
      else if (!do_wr && do_rd) count <= count - 10'd1;
    end
  end
endmodule
