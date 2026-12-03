// ppup_scanout.v - PPU+ line FIFO scan-out from SDRAM framebuffer (step X3).
// Reads line y of the front framebuffer during line y - 1 in 16-word bursts.
module ppup_scanout (
  input clk,
  input rst,
  input enable,               // ext_en && ppup_ctrl[0]
  input [23:0] fb_base,       // 24-bit SDRAM word base of front framebuffer
  input [8:0] pos_line,       // current PPU scanline
  input [10:0] pos_clk,       // master clock in the line
  input pos_tick,
  input [8:0] pix_x,          // visible dot X (0..255)
  output [15:0] pix_out,      // {cov, B[4:0], G[4:0], R[4:0]}
  // SDRAM memory port (client 3, highest priority when enabled)
  output reg mp_req,
  output [24:0] mp_addr,
  output [3:0] mp_len,
  input mp_rdy,
  input mp_rvalid,
  input [15:0] mp_rdata
);
  reg [15:0] linebuf [0:255];
  reg [15:0] pix_q;
  reg [7:0] wr_x;
  reg [4:0] burst_idx;        // 16 bursts of 16 words = 256 pixels per line
  reg active;
  reg [8:0] fetch_line;

  assign mp_addr = {1'b0, fb_base} + {8'd0, fetch_line[7:0], burst_idx[3:0], 4'd0};
  assign mp_len = 4'd15;      // 16 words per burst
  assign pix_out = enable ? pix_q : 16'd0;

  // Start fetching next visible line (0..238) at master clock 40 of each line
  wire start_line = enable && pos_tick && (pos_clk == 11'd40) &&
                    ((pos_line == 9'd0) || (pos_line < 9'd239));

  always @(posedge clk) begin
    pix_q <= linebuf[pix_x[7:0]];
    if (mp_rvalid && active) begin
      linebuf[wr_x] <= mp_rdata;
      wr_x <= wr_x + 8'd1;
    end
    if (rst || !enable) begin
      mp_req <= 1'b0;
      active <= 1'b0;
      wr_x <= 8'd0;
      burst_idx <= 5'd0;
      fetch_line <= 9'd0;
    end else if (start_line) begin
      fetch_line <= (pos_line == 9'd0) ? 9'd0 : (pos_line + 9'd1);
      wr_x <= 8'd0;
      burst_idx <= 5'd0;
      active <= 1'b1;
      mp_req <= 1'b1;
    end else if (active) begin
      if (mp_req && mp_rdy) mp_req <= 1'b0;
      if (mp_rvalid && (wr_x[3:0] == 4'hF)) begin
        if (burst_idx == 5'd15) begin
          active <= 1'b0;
        end else begin
          burst_idx <= burst_idx + 5'd1;
          mp_req <= 1'b1;
        end
      end
    end
  end
endmodule
