// s5a22_hdma.v - HDMA: the transfers that the 5A22 makes for each line, from tables in memory.
// The channel registers are in s_cpu_5a22.v. This unit works on one channel at a time: "ch" selects
// the registers that it reads and writes.
//   Start of a frame (line 0, master clock 24): each enabled channel copies $43x2-$43x3 to
//   $43x8-$43x9, and reads the first entry of its table.
//   Each line from 0 to the last one of the picture (master clock 1112, dot 278): first, each
//   active channel sends its bytes if its transfer flag is set. Then each one counts $43xA down.
//   The transfer flag becomes bit 7 of the counter. At 0 in bits 6-0, the channel reads the next
//   entry. An entry 0 ends the channel until the next frame.
//   An entry is the counter byte. In the indirect modes, two bytes with the address of the data
//   follow it, which go to $43x5-$43x6. For the last active channel, an entry 0 reads only one of
//   them.
// The start of a frame sets the transfer flags of all channels if $420C is not 0, and clears them
// if it is 0. Thus a channel that is enabled later in the frame sends at once only in the first
// case.
// The processor stops while "req" is 1. The unit takes the bus when no processor cycle runs and a
// general transfer is not between a read and its write; "kill" ends the general transfers on the
// channels that it uses.
// Each access takes 2 clk. Sources and open points: docs/design/ppu-plan.md, section 1.5.
module s5a22_hdma (
  input clk,
  input rst,
  input tick,                   // first clk of a new master clock
  input [10:0] hclk,            // master clock in the line
  input [8:0] vcnt,
  input vblank,
  input [7:0] enable,           // $420C
  input dma_split,              // not now: a processor cycle runs, or a general transfer holds a byte
  // the registers of channel "ch"
  input [7:0] r_ctrl,           // $43x0
  input [7:0] r_b,              // $43x1
  input [15:0] r_a1t,           // $43x2-$43x3
  input [7:0] r_a1b,            // $43x4
  input [15:0] r_das,           // $43x5-$43x6
  input [7:0] r_dasb,           // $43x7
  input [15:0] r_a2a,           // $43x8-$43x9
  input [7:0] r_ntrl,           // $43xA
  input [7:0] rdata,
  output req,                   // the processor stops
  output own,                   // the bus belongs to this unit
  output reg [2:0] ch,
  output grant,                 // the unit takes the bus at the end of this clk
  output [7:0] used,            // the channels that it will work on
  output [23:0] addr,
  output rd,
  output wr,
  output [7:0] wdata,
  output das_we,
  output [15:0] das_new,
  output a2a_we,
  output [15:0] a2a_new,
  output ntrl_we,
  output [7:0] ntrl_new
);
  localparam IDLE = 4'd0, WAIT = 4'd1, PICK = 4'd2, BEGIN = 4'd3, XREAD = 4'd4, XWRITE = 4'd5,
             COUNT = 4'd6, CREAD = 4'd7, CTAKE = 4'd8, LREAD = 4'd9, LTAKE = 4'd10,
             HREAD = 4'd11, HTAKE = 4'd12;
  reg [3:0] state;
  reg init;                     // the work of the start of a frame
  reg [7:0] done;               // the channel read an entry 0 in this frame
  reg [7:0] flag;               // the channel sends in its next line
  reg [7:0] todo;               // the channels of this work that are still to do
  reg [7:0] run;                // the channels of the transfers of a line, for the counters
  reg second;                   // the counters of a line, after all transfers
  reg [1:0] n;                  // the byte of the unit

  wire [7:0] active = enable & ~done;
  wire frame_point = tick && (vcnt == 9'd0) && (hclk == 11'd24);
  wire line_point = tick && !vblank && (hclk == 11'd1112);

  assign req = (state != IDLE);
  assign own = (state != IDLE) && (state != WAIT);
  assign grant = (state == WAIT) && !dma_split;
  assign used = active;

  wire [7:0] one = 8'h01 << ch;
  wire indirect = r_ctrl[6];
  // channels after this one that are still active
  wire last_one = ((active & (8'hFE << ch)) == 8'h00);

  // the bytes of a unit and the B bus address of each one
  wire [2:0] mode = r_ctrl[2:0];
  wire [1:0] n_last = (mode == 3'd0) ? 2'd0 :
                      ((mode == 3'd1) || (mode == 3'd2) || (mode == 3'd6)) ? 2'd1 : 2'd3;
  reg [7:0] boff;
  always @* begin
    case (mode)
      3'd1: boff = {7'd0, n[0]};
      3'd3, 3'd7: boff = {7'd0, n[1]};
      3'd4: boff = {6'd0, n};
      3'd5: boff = {7'd0, n[0]};
      default: boff = 8'd0;
    endcase
  end
  wire [7:0] b_low = r_b + boff;
  wire [23:0] b_addr = {16'h0021, b_low};
  wire [23:0] table_addr = {r_a1b, r_a2a};
  wire [23:0] data_addr = indirect ? {r_dasb, r_das} : table_addr;

  wire x_read = (state == XREAD);
  wire x_write = (state == XWRITE);
  wire t_read = (state == CREAD) || (state == LREAD) || (state == HREAD);
  assign rd = x_read || t_read;
  assign wr = x_write;
  assign wdata = rdata;
  // bit 7 of $43x0: from the B bus to the A bus
  assign addr = t_read ? table_addr :
                x_read ? (r_ctrl[7] ? b_addr : data_addr) :
                (r_ctrl[7] ? data_addr : b_addr);

  wire taken = (state == CTAKE) || (state == LTAKE) || (state == HTAKE);
  assign a2a_we = ((state == BEGIN) && init) || taken || (x_write && !indirect);
  assign a2a_new = ((state == BEGIN) && init) ? r_a1t : (r_a2a + 16'd1);
  assign das_we = (state == LTAKE) || (state == HTAKE) || (x_write && indirect);
  assign das_new = (state == LTAKE) ? {rdata, 8'h00} :
                   (state == HTAKE) ? {rdata, r_das[15:8]} : (r_das + 16'd1);
  wire [7:0] less = r_ntrl - 8'd1;
  assign ntrl_we = (state == COUNT) || (state == CTAKE);
  assign ntrl_new = (state == CTAKE) ? rdata : less;

  // the lowest channel that is still to do
  wire [2:0] lowest = todo[0] ? 3'd0 : todo[1] ? 3'd1 : todo[2] ? 3'd2 : todo[3] ? 3'd3 :
                      todo[4] ? 3'd4 : todo[5] ? 3'd5 : todo[6] ? 3'd6 : 3'd7;
  wire finish = ((state == BEGIN) && !init && !second && !flag[ch]) ||
                ((state == XWRITE) && (n == n_last)) ||
                ((state == COUNT) && (less[6:0] != 7'd0)) ||
                ((state == CTAKE) && !indirect) ||
                ((state == LTAKE) && done[ch] && last_one) ||
                (state == HTAKE);

  always @(posedge clk) begin
    if (rst) begin
      state <= IDLE; init <= 1'b0; done <= 8'h00; flag <= 8'h00; todo <= 8'h00; n <= 2'd0;
      ch <= 3'd0; run <= 8'h00; second <= 1'b0;
    end else begin
      case (state)
        IDLE: begin
          if (frame_point) begin
            done <= 8'h00;
            flag <= (enable != 8'h00) ? 8'hFF : 8'h00;
            init <= 1'b1;
            if (enable != 8'h00) state <= WAIT;
          end else if (line_point && (active != 8'h00)) begin
            init <= 1'b0;
            state <= WAIT;
          end
        end
        WAIT: if (!dma_split) begin
          todo <= active; run <= active; second <= 1'b0;
          state <= PICK;
        end
        PICK: begin
          if (todo != 8'h00) begin ch <= lowest; state <= BEGIN; end
          else if (!init && !second) begin second <= 1'b1; todo <= run; end
          else state <= IDLE;
        end
        BEGIN: begin
          n <= 2'd0;
          if (init) state <= CREAD;
          else if (second) state <= COUNT;
          else state <= XREAD;           // "finish" below takes a channel without a transfer
        end
        XREAD: state <= XWRITE;
        XWRITE: begin
          n <= n + 2'd1;
          state <= XREAD;
        end
        COUNT: begin
          flag <= less[7] ? (flag | one) : (flag & ~one);
          if (less[6:0] == 7'd0) state <= CREAD;
        end
        CREAD: state <= CTAKE;
        CTAKE: begin
          if (rdata == 8'h00) begin done <= done | one; flag <= flag & ~one; end
          else flag <= flag | one;
          state <= LREAD;
        end
        LREAD: state <= LTAKE;
        LTAKE: state <= HREAD;
        HREAD: state <= HTAKE;
        default: ;
      endcase
      if (finish) begin
        todo <= todo & ~one;
        state <= PICK;
      end
    end
  end
endmodule
