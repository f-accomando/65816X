// adma.v - PPU+ Advanced DMA engine (step X4, docs/design/ppu-plan.md).
// Reads 8-word (16-byte) descriptors from SDRAM and copies/fills 16-bit words
// to SDRAM or directly into the PPU+ command FIFO.
module adma (
  input clk,
  input rst,
  input enable,               // ext_en
  input start,
  input [23:0] start_addr,    // byte address of first descriptor
  output busy,
  // FIFO write port (when flags[1] = 1)
  output reg fifo_wr,
  output reg [15:0] fifo_wdata,
  input fifo_full,
  // SDRAM memory port (client 4)
  output reg mp_req,
  output reg mp_we,
  output reg [24:0] mp_addr,
  output reg [3:0] mp_len,
  output [1:0] mp_be,
  output reg [15:0] mp_wdata,
  input mp_rdy,
  input mp_rvalid,
  input [15:0] mp_rdata
);
  localparam S_IDLE = 3'd0, S_DESC_REQ = 3'd1, S_DESC_RD = 3'd2,
             S_RD_REQ = 3'd3, S_RD_WAIT = 3'd4, S_WR_REQ = 3'd5, S_WR_WAIT = 3'd6;

  reg [2:0] state;
  reg [2:0] desc_idx;
  reg [15:0] desc [0:7];
  reg [23:0] cur_desc;
  reg [23:0] src, dst;
  reg [15:0] rem, fill_val;
  reg [7:0] flags;
  reg [23:0] next_desc;

  assign busy = (state != S_IDLE);
  assign mp_be = 2'b11;
  wire [15:0] d0 = desc[0];
  wire [15:0] d1 = desc[1];
  wire [15:0] d2 = desc[2];
  wire [15:0] d3 = desc[3];
  wire [15:0] d4 = desc[4];
  wire [15:0] d5 = desc[5];
  wire [15:0] d6 = desc[6];

  always @(posedge clk) begin
    fifo_wr <= 1'b0;
    if (rst || !enable) begin
      state <= S_IDLE;
      mp_req <= 1'b0;
      mp_we <= 1'b0;
      mp_addr <= 25'd0;
      mp_len <= 4'd0;
      mp_wdata <= 16'd0;
      fifo_wdata <= 16'd0;
      desc_idx <= 3'd0;
      cur_desc <= 24'd0;
      src <= 24'd0; dst <= 24'd0; rem <= 16'd0; fill_val <= 16'd0;
      flags <= 8'd0; next_desc <= 24'd0;
    end else begin
      case (state)
        S_IDLE: begin
          if (start) begin
            cur_desc <= start_addr;
            desc_idx <= 3'd0;
            mp_req <= 1'b1;
            mp_we <= 1'b0;
            mp_addr <= {2'b00, start_addr[23:1]};
            mp_len <= 4'd7;   // 8 words
            state <= S_DESC_REQ;
          end
        end
        S_DESC_REQ: begin
          if (mp_rdy) begin
            mp_req <= 1'b0;
            state <= S_DESC_RD;
          end
        end
        S_DESC_RD: begin
          if (mp_rvalid) begin
            desc[desc_idx] <= mp_rdata;
            if (desc_idx == 3'd7) begin
              src <= {d1[7:0], d0};
              flags <= d1[15:8];
              dst <= {d3[7:0], d2};
              rem <= d4;
              fill_val <= d5;
              next_desc <= {mp_rdata[7:0], d6};
              if (d4 == 16'd0) begin
                state <= S_IDLE;
              end else if (d1[8]) begin   // fill mode
                mp_wdata <= d5;
                state <= S_WR_REQ;
              end else begin
                state <= S_RD_REQ;
              end
            end else begin
              desc_idx <= desc_idx + 3'd1;
            end
          end
        end
        S_RD_REQ: begin
          mp_req <= 1'b1;
          mp_we <= 1'b0;
          mp_addr <= {2'b00, src[23:1]};
          mp_len <= 4'd0;
          if (mp_req && mp_rdy) begin
            mp_req <= 1'b0;
            state <= S_RD_WAIT;
          end
        end
        S_RD_WAIT: begin
          if (mp_rvalid) begin
            mp_wdata <= mp_rdata;
            src <= src + 24'd2;
            state <= S_WR_REQ;
          end
        end
        S_WR_REQ: begin
          if (flags[1]) begin   // target = ppup_fifo
            if (!fifo_full) begin
              fifo_wr <= 1'b1;
              fifo_wdata <= mp_wdata;
              if (rem == 16'd1) begin
                if (flags[2] && (next_desc != 24'd0)) begin
                  cur_desc <= next_desc;
                  desc_idx <= 3'd0;
                  mp_req <= 1'b1;
                  mp_we <= 1'b0;
                  mp_addr <= {2'b00, next_desc[23:1]};
                  mp_len <= 4'd7;
                  state <= S_DESC_REQ;
                end else begin
                  state <= S_IDLE;
                end
              end else begin
                rem <= rem - 16'd1;
                state <= flags[0] ? S_WR_REQ : S_RD_REQ;
              end
            end
          end else begin
            mp_req <= 1'b1;
            mp_we <= 1'b1;
            mp_addr <= {2'b00, dst[23:1]};
            mp_len <= 4'd0;
            if (mp_req && mp_rdy) begin
              mp_req <= 1'b0;
              mp_we <= 1'b0;
              dst <= dst + 24'd2;
              if (rem == 16'd1) begin
                if (flags[2] && (next_desc != 24'd0)) begin
                  cur_desc <= next_desc;
                  desc_idx <= 3'd0;
                  mp_req <= 1'b1;
                  mp_we <= 1'b0;
                  mp_addr <= {2'b00, next_desc[23:1]};
                  mp_len <= 4'd7;
                  state <= S_DESC_REQ;
                end else begin
                  state <= S_IDLE;
                end
              end else begin
                rem <= rem - 16'd1;
                state <= flags[0] ? S_WR_REQ : S_RD_REQ;
              end
            end
          end
        end
        default: state <= S_IDLE;
      endcase
    end
  end
endmodule
