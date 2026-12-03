// ppup_regs.v - PPU+ registers at $5F40-$5F7F, active only in extended mode (ext_en = 1).
module ppup_regs (
  input clk,
  input rst,
  input ext_en,
  input [23:0] addr,
  input rd,
  input wr,
  input [7:0] wdata,
  output reg [7:0] rdata,
  output hit,
  // status inputs from PPU+ engine
  input busy,
  input fifo_full,
  input fifo_empty,
  input frame_done,
  input front_buf,
  input adma_busy,
  // outputs to PPU+ engine
  output reg [7:0] ctrl,
  output reg [23:0] fb0_addr,
  output reg [23:0] fb1_addr,
  output reg [23:0] adma_addr,
  output reg adma_start,
  output reg [15:0] clear_col,
  output reg [15:0] outline_col,
  output reg [7:0] outline_z,
  output reg toon_we,
  output reg [4:0] toon_waddr,
  output reg [4:0] toon_wdata,
  output reg [15:0] fog_col,
  output reg [7:0] fog_start,
  output reg pal_we,
  output reg [7:0] pal_waddr,
  output reg [14:0] pal_wdata,
  output reg [1:0] prio_slot,
  output reg fifo_wr,
  output reg [15:0] fifo_wdata
);
  wire in_range = !addr[22] && (addr[15:6] == 10'b0101111101);   // $5F40-$5F7F
  assign hit = ext_en && in_range;

  reg [7:0] fifo_lo;
  reg [7:0] pal_lo;

  reg [7:0] rb;
  always @* begin
    rb = 8'h00;
    if (ext_en) begin
      case (addr[5:0])
        6'h00: rb = ctrl;
        6'h01: rb = {3'd0, front_buf, frame_done, fifo_empty, fifo_full, busy};
        6'h04: rb = fb0_addr[7:0];
        6'h05: rb = fb0_addr[15:8];
        6'h06: rb = fb0_addr[23:16];
        6'h08: rb = fb1_addr[7:0];
        6'h09: rb = fb1_addr[15:8];
        6'h0A: rb = fb1_addr[23:16];
        6'h0C: rb = adma_addr[7:0];
        6'h0D: rb = adma_addr[15:8];
        6'h0E: rb = adma_addr[23:16];
        6'h0F: rb = {7'd0, adma_busy};
        6'h10: rb = clear_col[7:0];
        6'h11: rb = clear_col[15:8];
        6'h12: rb = outline_col[7:0];
        6'h13: rb = outline_col[15:8];
        6'h14: rb = outline_z;
        6'h17: rb = fog_col[7:0];
        6'h18: rb = fog_col[15:8];
        6'h19: rb = fog_start;
        6'h1D: rb = {6'd0, prio_slot};
        default: rb = 8'h00;
      endcase
    end
  end

  always @(posedge clk) begin
    rdata <= rb;
    adma_start <= 1'b0;
    toon_we <= 1'b0;
    pal_we <= 1'b0;
    fifo_wr <= 1'b0;
    if (rst) begin
      ctrl <= 8'h00;
      fb0_addr <= 24'h100000;
      fb1_addr <= 24'h110000;
      adma_addr <= 24'h000000;
      clear_col <= 16'h0000;
      outline_col <= 16'h8000;
      outline_z <= 8'h04;
      toon_waddr <= 5'd0;
      toon_wdata <= 5'd0;
      fog_col <= 16'h0000;
      fog_start <= 8'hC0;
      pal_waddr <= 8'd0;
      pal_wdata <= 15'd0;
      pal_lo <= 8'h00;
      prio_slot <= 2'd2;
      fifo_lo <= 8'h00;
      fifo_wdata <= 16'd0;
    end else if (hit && wr) begin
      case (addr[5:0])
        6'h00: ctrl <= wdata;
        6'h02: fifo_lo <= wdata;
        6'h03: begin fifo_wdata <= {wdata, fifo_lo}; fifo_wr <= 1'b1; end
        6'h04: fb0_addr[7:0] <= wdata;
        6'h05: fb0_addr[15:8] <= wdata;
        6'h06: fb0_addr[23:16] <= wdata;
        6'h08: fb1_addr[7:0] <= wdata;
        6'h09: fb1_addr[15:8] <= wdata;
        6'h0A: fb1_addr[23:16] <= wdata;
        6'h0C: adma_addr[7:0] <= wdata;
        6'h0D: adma_addr[15:8] <= wdata;
        6'h0E: adma_addr[23:16] <= wdata;
        6'h0F: if (wdata[0]) adma_start <= 1'b1;
        6'h10: clear_col[7:0] <= wdata;
        6'h11: clear_col[15:8] <= wdata;
        6'h12: outline_col[7:0] <= wdata;
        6'h13: outline_col[15:8] <= wdata;
        6'h14: outline_z <= wdata;
        6'h15: toon_waddr <= wdata[4:0];
        6'h16: begin toon_wdata <= wdata[4:0]; toon_we <= 1'b1; end
        6'h17: fog_col[7:0] <= wdata;
        6'h18: fog_col[15:8] <= wdata;
        6'h19: fog_start <= wdata;
        6'h1A: pal_waddr <= wdata;
        6'h1B: pal_lo <= wdata;
        6'h1C: begin pal_wdata <= {wdata[6:0], pal_lo}; pal_we <= 1'b1; end
        6'h1D: prio_slot <= wdata[1:0];
        default: ;
      endcase
    end
  end
endmodule
