// ppu_oam.v - the sprite memory: 512 bytes (low table, as 256 words) and 32 bytes (high table).
// Byte addresses $200 to $3FF give the high table, which repeats each 32 bytes.
// The low table is written one word at a time; the high table one byte at a time.
// The reads are registered: the data follow the address by one clk. The sprite unit has its own
// read port. No port reads in the clk of a write: then the synthesis needs no copy of old data.
module ppu_oam (
  input clk,
  input [9:0] addr,
  input we_word,            // write wdata to the word of the low table at addr
  input we_high,            // write the low byte of wdata to the high table at addr
  input [15:0] wdata,
  output [7:0] rdata,
  input [7:0] obj_word,     // render port: a word of the low table
  input [4:0] obj_high,     //   and a byte of the high table
  output reg [15:0] obj_q,
  output reg [7:0] obj_qh
);
  reg [15:0] low [0:255];
  reg [7:0] high [0:31];
  reg [15:0] q_low;
  reg [7:0] q_high;
  reg sel_high, sel_odd;

  always @(posedge clk) begin
    if (we_word) low[addr[8:1]] <= wdata;
    else begin
      q_low <= low[addr[8:1]];
      obj_q <= low[obj_word];
    end
    if (we_high) high[addr[4:0]] <= wdata[7:0];
    else begin
      q_high <= high[addr[4:0]];
      obj_qh <= high[obj_high];
    end
    sel_high <= addr[9];
    sel_odd <= addr[0];
  end

  assign rdata = sel_high ? q_high : (sel_odd ? q_low[15:8] : q_low[7:0]);
endmodule
