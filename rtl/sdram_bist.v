// sdram_bist.v - the test of the SDRAM at the start of the board (phase F4, step S5,
// docs/design/memory.md), a client of the memory port. It runs once after reset, as soon as the
// controller takes requests, while the system is in reset.
//   1. Size: with 10 column bits, it writes a word at address 0 and another one 512 words later. A
//      chip of 32 MB has 9 column bits and takes both for the same place: then col10 goes to 0.
//   2. It writes each word from 0 to the last one with a value from its address, and reads them all.
//   3. The same with the values inverted.
// done is 1 at the end; pass tells that each word came back; wide that the chip holds 64 MB.
// The words go in bursts of 16. A test of 32 MB takes about 2 seconds at 25 MHz.
module sdram_bist (
  input clk,
  input rst,
  input ready,                  // the controller takes requests
  input [24:0] last,            // the last word of a test of 64 MB; its low 4 bits count as 15
  output reg col10,
  output reg done,
  output reg pass,
  output reg wide,
  // the memory port
  output reg req,
  output reg we,
  output [24:0] addr,
  output reg [3:0] len,
  output [1:0] be,
  output [15:0] wdata,
  input rdy,
  input wnext,
  input rvalid,
  input [15:0] rdata
);
  localparam S_WAIT = 3'd0, S_MARK0 = 3'd1, S_MARK1 = 3'd2, S_LOOK = 3'd3, S_ASK = 3'd4,
             S_MOVE = 3'd5, S_DONE = 3'd6;
  reg [2:0] state;
  reg [20:0] block;             // the block of 16 words
  reg [3:0] word;               // the word of the block
  reg checking, inverted;
  reg busy;                     // a request of the size test is under way

  assign be = 2'b11;
  // a chip of 32 MB holds half of the words
  wire [24:0] end_word = wide ? last : {1'b0, last[23:0]};
  wire [20:0] end_block = end_word[24:4];

  // the value of a word: its address, so that two addresses with the same place give an error
  wire [24:0] here = {block, word};
  wire [15:0] value = here[15:0] ^ {here[24:16], here[24:18]} ^ {16{inverted}};
  // the size test: 2 words of different values
  wire marking = (state == S_MARK0) || (state == S_MARK1) || (state == S_LOOK);
  assign addr = marking ? ((state == S_MARK1) ? 25'd512 : 25'd0) : {block, (state == S_MOVE) ? word : 4'd0};
  assign wdata = (state == S_MARK0) ? 16'hA55A : (state == S_MARK1) ? 16'h5AA5 : value;

  always @(posedge clk) begin
    if (rst) begin
      state <= S_WAIT; block <= 21'd0; word <= 4'd0; checking <= 1'b0; inverted <= 1'b0; busy <= 1'b0;
      col10 <= 1'b1; done <= 1'b0; pass <= 1'b0; wide <= 1'b0; req <= 1'b0; we <= 1'b0; len <= 4'd0;
    end else begin
      case (state)
        S_WAIT: if (ready) begin
          state <= S_MARK0; req <= 1'b1; we <= 1'b1; len <= 4'd0;
        end
        S_MARK0: if (rdy) state <= S_MARK1;
        S_MARK1: if (req && rdy) begin
          state <= S_LOOK; we <= 1'b0;
        end
        S_LOOK: begin
          if (req && rdy) begin req <= 1'b0; busy <= 1'b1; end
          if (busy && rvalid) begin
            busy <= 1'b0;
            wide <= (rdata == 16'hA55A);
            col10 <= (rdata == 16'hA55A);
            // any other word: the chip does not answer
            if (rdata != 16'hA55A && rdata != 16'h5AA5) begin
              state <= S_DONE; done <= 1'b1;
            end else begin
              state <= S_ASK; pass <= 1'b1;
            end
          end
        end
        S_ASK: begin
          // the request of the next block; the controller takes it when it is ready
          if (!req) begin
            req <= 1'b1; we <= !checking; len <= 4'd15; word <= 4'd0;
          end else if (rdy) begin
            req <= 1'b0;
            state <= S_MOVE;
            if (we) word <= 4'd1;
          end
        end
        S_MOVE: begin
          if (we ? wnext : rvalid) begin
            if (!we && rdata != value) pass <= 1'b0;
            word <= word + 4'd1;
            if (word == 4'd15) begin
              state <= S_ASK;
              if (block != end_block) block <= block + 21'd1;
              else begin
                block <= 21'd0;
                checking <= !checking;
                if (checking) begin
                  inverted <= 1'b1;
                  if (inverted) begin state <= S_DONE; done <= 1'b1; end
                end
              end
            end
          end
        end
        default: ;
      endcase
    end
  end
endmodule
