// audio_dac.v - 4-bit first-order sigma-delta DAC for the ULX3S 3.5mm audio jack (phase F6).
// Converts a 16-bit two's-complement sample at clk (25 MHz) into a 4-bit resistor-DAC output.
module audio_dac (
  input clk,
  input rst,
  input [15:0] sample,
  output reg [3:0] dac
);
  wire [15:0] u_sample = {~sample[15], sample[14:0]};
  reg [11:0] err;
  wire [16:0] sum = {1'b0, u_sample} + {5'd0, err};

  always @(posedge clk) begin
    if (rst) begin
      err <= 12'd0;
      dac <= 4'd8;
    end else if (sum[16]) begin
      dac <= 4'hF;
      err <= 12'hFFF;
    end else begin
      dac <= sum[15:12];
      err <= sum[11:0];
    end
  end
endmodule
