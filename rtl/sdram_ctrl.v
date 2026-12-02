// sdram_ctrl.v - the controller of the SDRAM behind the memory port mp_* (phase F4, step S3,
// docs/design/memory.md, sections 2.1 to 2.3). One clock of 25 MHz. The chip gets this clock
// inverted (sdram_phy of step S5): it samples each command 20 ns after the controller sends it.
//
// A request taken at the end of clk c opens the row (ACTIVE) in clk c+1, then reads or writes one
// word in each clk, the last one with auto precharge. CAS latency 2. The first read word comes with
// mp_rvalid in clk c+4, the next ones in the following clks. A write takes its first word with the
// request, and each next word at the end of a clk with mp_wnext. mp_rdy is 1 again in clk
// c+4+mp_len. A burst has 1 to 16 words and stays in one block of 16 words.
//
// Refresh. With windowed at 0, the controller asks one AUTO REFRESH each 195 clks (7.8 us). With
// windowed at 1 (SNES mode), it sends 9 of them at each start of "window", the refresh stop of the
// processor, and none outside it. A refresh waits for an access under way, and a request waits for
// a refresh.
//
// After reset: NOP for 2600 clks (more than 100 us), PRECHARGE ALL, 8 refreshes, LOAD MODE.
module sdram_ctrl (
  input clk,
  input rst,
  input col10,                  // 1: a chip of 64 MB, with 10 column bits
  input windowed,
  input window,
  output reg started,           // the start is over: the controller takes requests
  // the memory port
  input mp_req,
  output reg mp_rdy,
  input mp_we,
  input [24:0] mp_addr,         // word address
  input [3:0] mp_len,           // words minus 1
  input [1:0] mp_be,            // the bytes of a write
  input [15:0] mp_wdata,
  output mp_wnext,
  output reg mp_rvalid,
  output reg [15:0] mp_rdata,
  // the chip, from registers
  output reg sd_cke,
  output reg sd_csn,
  output sd_rasn,
  output sd_casn,
  output sd_wen,
  output reg [1:0] sd_ba,
  output reg [12:0] sd_a,
  output reg [1:0] sd_dqm,
  output reg [15:0] sd_dq_o,
  output reg sd_dq_oe,
  input [15:0] sd_dq_i
);
  // commands: {rasn, casn, wen}
  localparam C_NOP = 3'b111, C_ACT = 3'b011, C_RD = 3'b101, C_WR = 3'b100, C_PRE = 3'b010,
             C_REF = 3'b001, C_LMR = 3'b000;
  localparam S_WAIT = 3'd0, S_INIT = 3'd1, S_IDLE = 3'd2, S_COLUMN = 3'd3, S_BUSY = 3'd4;
  localparam START = 12'd2600, INTERVAL = 8'd195, PER_WINDOW = 4'd9;

  reg [2:0] cmd;                // the command on the pins
  assign sd_rasn = cmd[2];
  assign sd_casn = cmd[1];
  assign sd_wen = cmd[0];

  reg [2:0] state;
  reg [11:0] timer;             // the clks of the start
  reg [3:0] step;               // the commands of the start
  reg [2:0] busy;               // clks until the next command can come
  reg we;
  reg [1:0] be;
  reg [15:0] first_word;
  reg [3:0] len, n;             // words minus 1, and the word of this clk
  reg [1:0] bank;
  reg [9:0] column;
  reg [3:0] due;                // refreshes that wait
  reg [7:0] since;              // clks since the last one that the counter asked
  reg window_q;
  reg read_now;                 // the command of this clk is a READ
  reg read_due;                 // the chip drives its word in this clk

  // the place of a word: column, then bank, then row
  wire [1:0] a_bank = col10 ? mp_addr[11:10] : mp_addr[10:9];
  wire [12:0] a_row = col10 ? mp_addr[24:12] : mp_addr[23:11];
  wire [9:0] a_column = col10 ? mp_addr[9:0] : {1'b0, mp_addr[8:0]};

  wire refresh_now = (due != 4'd0) && (!windowed || window);
  wire take = (state == S_IDLE) && mp_req && mp_rdy;
  wire send_refresh = (state == S_IDLE) && !take && refresh_now;
  assign mp_wnext = (state == S_COLUMN) && we && (n != 4'd0);

  // the column on the address pins, with auto precharge (a10) for the last word
  wire [9:0] here = column + {6'd0, n};
  wire last = (n == len);

  always @(posedge clk) begin
    // NOP unless a state below sends another command
    cmd <= C_NOP;
    sd_dq_oe <= 1'b0;
    read_now <= 1'b0;
    // CAS latency 2: the register takes the word at the end of the clk after the READ
    read_due <= read_now;
    mp_rvalid <= read_due;
    if (read_due) mp_rdata <= sd_dq_i;
    window_q <= window;
    if (rst) begin
      state <= S_WAIT; timer <= 12'd0; step <= 4'd0; busy <= 3'd0; mp_rdy <= 1'b0; due <= 4'd0;
      since <= 8'd0; we <= 1'b0; be <= 2'b00; first_word <= 16'd0; len <= 4'd0; n <= 4'd0;
      bank <= 2'd0; column <= 10'd0; sd_cke <= 1'b1; sd_csn <= 1'b1; sd_ba <= 2'd0; sd_a <= 13'd0;
      sd_dqm <= 2'b00; sd_dq_o <= 16'd0; mp_rvalid <= 1'b0; mp_rdata <= 16'd0; read_due <= 1'b0;
      started <= 1'b0;
    end else begin
      sd_csn <= 1'b0;
      // ---- the refreshes that wait (keep counting across mode changes)
      if (since == INTERVAL - 8'd1) since <= 8'd0;
      else since <= since + 8'd1;

      if (windowed && window && !window_q) begin
        due <= send_refresh ? (PER_WINDOW - 4'd1) : PER_WINDOW;
      end else if (windowed && window) begin
        if (send_refresh) due <= due - 4'd1;
      end else if (since == INTERVAL - 8'd1) begin
        if (!send_refresh && (windowed ? (due == 4'd0) : (due != 4'd15))) due <= due + 4'd1;
      end else if (send_refresh) begin
        due <= due - 4'd1;
      end

      case (state)
        S_WAIT: begin
          if (timer == START) state <= S_INIT;
          timer <= timer + 12'd1;
        end
        S_INIT: begin
          if (busy != 3'd0) busy <= busy - 3'd1;
          else begin
            step <= step + 4'd1;
            if (step == 4'd0) begin                       // PRECHARGE ALL
              cmd <= C_PRE; sd_a <= 13'h0400; busy <= 3'd1;
            end else if (step <= 4'd8) begin              // 8 refreshes
              cmd <= C_REF; busy <= 3'd1;
            end else if (step == 4'd9) begin              // CAS latency 2, bursts of 1 word
              cmd <= C_LMR; sd_a <= 13'h0020; sd_ba <= 2'd0; busy <= 3'd1;
            end else begin
              state <= S_IDLE; mp_rdy <= 1'b1; started <= 1'b1;
            end
          end
        end
        S_IDLE: begin
          if (take) begin
            cmd <= C_ACT; sd_ba <= a_bank; sd_a <= a_row;
            bank <= a_bank; column <= a_column; len <= mp_len; n <= 4'd0;
            we <= mp_we; be <= mp_be; first_word <= mp_wdata;
            mp_rdy <= 1'b0;
            state <= S_COLUMN;
          end else if (send_refresh) begin
            cmd <= C_REF;
            mp_rdy <= 1'b0;
            busy <= 3'd0;
            state <= S_BUSY;
          end else begin
            // not ready in a clk that will send a refresh
            mp_rdy <= !refresh_now;
          end
        end
        S_COLUMN: begin                                   // one word in each clk
          cmd <= we ? C_WR : C_RD;
          sd_ba <= bank;
          sd_a <= {2'b00, last, here};
          sd_dqm <= we ? ~be : 2'b00;
          if (we) begin
            sd_dq_oe <= 1'b1;
            sd_dq_o <= (n == 4'd0) ? first_word : mp_wdata;
          end else read_now <= 1'b1;
          n <= n + 4'd1;
          if (last) begin
            busy <= 3'd1;                                 // 2 more clks: the auto precharge
            state <= S_BUSY;
          end
        end
        S_BUSY: begin
          if (busy != 3'd0) busy <= busy - 3'd1;
          else begin
            state <= S_IDLE;
            mp_rdy <= !refresh_now;
          end
        end
        default: state <= S_WAIT;
      endcase
    end
  end
endmodule
