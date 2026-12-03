// ppup_band.v - 256 x 16 band buffer (color, Z, object ID), clear, outline pass, and SDRAM write-back.
module ppup_band (
  input clk,
  input rst,
  // Clear command
  input clr_start,
  input [15:0] clear_col,
  output clr_busy,
  // Pixel write (2-clock read-compare-write per pixel)
  input px_wr,
  input [7:0] px_x,
  input [3:0] px_y,
  input [15:0] px_z,
  input [15:0] px_col,
  input [7:0] px_oid,
  output px_busy,
  // Write-back to SDRAM (16 lines of 256 pixels = 256 bursts of 16 words)
  input wb_start,
  input [23:0] fb_base,
  input [7:0] band_y,         // multiple of 16 (0, 16, ..., 208)
  input outline_en,
  input [15:0] outline_col,
  input [7:0] outline_z,
  output wb_busy,
  // SDRAM memory port (write client)
  output reg mp_req,
  output mp_we,
  output [24:0] mp_addr,
  output [3:0] mp_len,
  output [1:0] mp_be,
  output [15:0] mp_wdata,
  input mp_rdy,
  input mp_wnext
);
  reg [15:0] color [0:4095];
  reg [15:0] zbuf  [0:4095];
  reg [7:0]  objid [0:4095];

  reg clearing;
  reg [11:0] clr_idx;
  assign clr_busy = clearing;

  reg px_stage;
  reg [11:0] px_idx_q;
  reg [15:0] px_z_q, px_col_q;
  reg [7:0] px_oid_q;
  reg [15:0] z_rd;
  assign px_busy = px_stage;

  reg [2:0] wb_st;
  localparam WB_IDLE = 3'd0, WB_PRE = 3'd1, WB_REQ = 3'd2, WB_BURST = 3'd3;
  reg [3:0] wb_y;
  reg [7:0] wb_x;
  reg [15:0] wb_col_q, prev_z;
  reg [7:0] wb_oid_q, prev_oid;
  assign wb_busy = (wb_st != WB_IDLE);

  assign mp_we = 1'b1;
  assign mp_len = 4'd15;
  assign mp_be = 2'b11;
  assign mp_addr = {1'b0, fb_base} + {9'd0, band_y[7:4], wb_y, wb_x[7:4], 4'd0};

  wire [15:0] z_diff = (z_rd > prev_z) ? (z_rd - prev_z) : (prev_z - z_rd);
  wire edge_hit = outline_en && wb_col_q[15] && (wb_x[3:0] != 4'd0 || wb_x[7:4] != 4'd0) &&
                  ((z_diff[15:8] > outline_z) || (wb_oid_q != prev_oid));
  assign mp_wdata = edge_hit ? outline_col : wb_col_q;

  wire wb_adv = (wb_st == WB_REQ && mp_rdy) || (wb_st == WB_BURST && mp_wnext);
  wire [7:0] wb_x_rd = wb_adv ? (wb_x + 8'd1) : wb_x;
  wire [11:0] rd_idx = wb_busy ? {wb_y, wb_x_rd} : {px_y, px_x};
  wire wr_z_pass = px_stage && (px_z_q < z_rd);

  wire band_we = clearing || wr_z_pass;
  wire [11:0] band_waddr = clearing ? clr_idx : px_idx_q;
  wire [15:0] band_wcol  = clearing ? clear_col : px_col_q;
  wire [15:0] band_wz    = clearing ? 16'hFFFF  : px_z_q;
  wire [7:0]  band_woid  = clearing ? 8'd0      : px_oid_q;

  always @(posedge clk) begin
    if (band_we) begin
      color[band_waddr] <= band_wcol;
      zbuf[band_waddr]  <= band_wz;
      objid[band_waddr] <= band_woid;
    end

    z_rd <= zbuf[rd_idx];
    wb_col_q <= color[rd_idx];
    wb_oid_q <= objid[rd_idx];

    if (rst) begin
      clearing <= 1'b0; clr_idx <= 12'd0;
      px_stage <= 1'b0; px_idx_q <= 12'd0;
      px_z_q <= 16'd0; px_col_q <= 16'd0; px_oid_q <= 8'd0;
      wb_st <= WB_IDLE; wb_y <= 4'd0; wb_x <= 8'd0;
      prev_z <= 16'hFFFF; prev_oid <= 8'd0;
      mp_req <= 1'b0;
    end else begin
      if (clr_start && !clearing) begin
        clearing <= 1'b1;
        clr_idx <= 12'd0;
      end else if (clearing) begin
        if (clr_idx == 12'hFFF) clearing <= 1'b0;
        else clr_idx <= clr_idx + 12'd1;
      end

      if (px_wr && !px_stage) begin
        px_stage <= 1'b1;
        px_idx_q <= {px_y, px_x};
        px_z_q <= px_z;
        px_col_q <= px_col;
        px_oid_q <= px_oid;
      end else if (px_stage) begin
        px_stage <= 1'b0;
      end

      case (wb_st)
        WB_IDLE: begin
          mp_req <= 1'b0;
          if (wb_start) begin
            wb_y <= 4'd0;
            wb_x <= 8'd0;
            prev_z <= 16'hFFFF;
            prev_oid <= 8'd0;
            wb_st <= WB_PRE;
          end
        end
        WB_PRE: begin
          mp_req <= 1'b1;
          wb_st <= WB_REQ;
        end
        WB_REQ: begin
          if (mp_rdy) begin
            mp_req <= 1'b0;
            prev_z <= z_rd;
            prev_oid <= wb_oid_q;
            wb_x <= wb_x + 8'd1;
            wb_st <= WB_BURST;
          end
        end
        WB_BURST: begin
          if (mp_wnext) begin
            prev_z <= z_rd;
            prev_oid <= wb_oid_q;
            if (wb_x[3:0] == 4'hF) begin
              if (wb_x == 8'hFF) begin
                if (wb_y == 4'hF) begin
                  wb_st <= WB_IDLE;
                end else begin
                  wb_y <= wb_y + 4'd1;
                  wb_x <= 8'd0;
                  prev_z <= 16'hFFFF;
                  prev_oid <= 8'd0;
                  wb_st <= WB_PRE;
                end
              end else begin
                wb_x <= wb_x + 8'd1;
                wb_st <= WB_PRE;
              end
            end else begin
              wb_x <= wb_x + 8'd1;
            end
          end
        end
        default: wb_st <= WB_IDLE;
      endcase
    end
  end
endmodule
