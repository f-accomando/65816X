// uart_rx.v - a serial receiver: 8 bits, no parity, one stop bit, the lowest bit first (phase F4,
// step S6). "divider" is the number of clocks of a bit, 4 or more. The line passes two registers.
// The receiver takes each bit in its middle. A start that does not last half a bit, and a byte
// without its stop bit, give nothing.
module uart_rx (
  input clk,
  input rst,
  input [7:0] divider,
  input line,
  output reg valid,             // one clk: "data" holds a new byte
  output reg [7:0] data
);
  reg s1, s2;
  reg busy;
  reg [7:0] count;              // clks to the next sample
  reg [3:0] bits;               // 0 the start bit, 1 to 8 the data, 9 the stop bit

  always @(posedge clk) begin
    s1 <= line;
    s2 <= s1;
    valid <= 1'b0;
    if (rst) begin
      busy <= 1'b0; count <= 8'd0; bits <= 4'd0; data <= 8'd0; s1 <= 1'b1; s2 <= 1'b1;
    end else if (!busy) begin
      if (!s2) begin
        busy <= 1'b1;
        bits <= 4'd0;
        count <= {1'b0, divider[7:1]};
      end
    end else if (count != 8'd0) begin
      count <= count - 8'd1;
    end else begin
      count <= divider - 8'd1;
      bits <= bits + 4'd1;
      if (bits == 4'd0) begin
        if (s2) busy <= 1'b0;                 // the start did not last
      end else if (bits == 4'd9) begin
        busy <= 1'b0;
        valid <= s2;                          // the stop bit is 1
      end else begin
        data <= {s2, data[7:1]};
      end
    end
  end
endmodule
