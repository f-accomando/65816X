// mp_bram.v - 64 KB of block memory behind the memory port mp_*: it stands in for the SDRAM until
// step S4 of phase F4 (docs/design/memory.md). It reads rom.hex at its start. It takes reads of
// one word; a read answers "latency" clocks after the clk of the request, with a word of two bytes:
// the even one low. "latency" is 3 to 7, and 4 in the system, as the SDRAM controller will do.
// "stall" makes it take no request, as a busy controller. The benches drive both.
module mp_bram (
  input clk,
  input rst,
  input mp_req,
  input [24:0] mp_addr,         // word address; the upper bits have no effect
  output mp_rdy,
  output mp_rvalid,
  output [15:0] mp_rdata,
  input [2:0] latency,
  input stall
);
  reg [7:0] mem [0:65535];
  initial $readmemh("rom.hex", mem);

  reg busy;                     // a read is under way
  reg [2:0] n;                  // clocks since the clk of the request
  reg [14:0] word;
  reg [7:0] q;                  // the one read port of the memory: a byte in each clk
  reg [7:0] low;
  assign mp_rvalid = busy && (n == latency);
  assign mp_rdy = (!busy || mp_rvalid) && !stall;
  assign mp_rdata = {q, low};

  // in clk 1 the port reads the even byte, from clk 2 the odd one
  wire [15:0] ma = {word, (n != 3'd1)};
  always @(posedge clk) begin
    q <= mem[ma];
    if (n == 3'd2) low <= q;
  end

  always @(posedge clk) begin
    if (rst) begin
      busy <= 1'b0; n <= 3'd0; word <= 15'd0;
    end else if (mp_req && mp_rdy) begin
      busy <= 1'b1;
      n <= 3'd1;
      word <= mp_addr[14:0];
    end else if (busy) begin
      if (mp_rvalid) busy <= 1'b0;
      else n <= n + 3'd1;
    end
  end
endmodule
