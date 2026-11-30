// mclk_nco.v - the enable of the master clock from a system clock of any higher frequency (phase
// F3, docs/design/snes-timing.md). A phase accumulator of 32 bits adds step in each clk. Each
// overflow gives one pulse of mce in the next clk:
//   frequency of mce = frequency of clk * step / 2^32
// The time between two pulses changes by one clk at most. rst stops the pulses.
module mclk_nco (
  input clk,
  input rst,
  input [31:0] step,
  output reg mce
);
  reg [31:0] phase;
  wire [32:0] sum = {1'b0, phase} + {1'b0, step};
  always @(posedge clk) begin
    if (rst) begin
      phase <= 32'd0;
      mce <= 1'b0;
    end else begin
      phase <= sum[31:0];
      mce <= sum[32];
    end
  end
endmodule
