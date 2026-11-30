// uart_tx.v - a serial sender: 8 bits, no parity, one stop bit, the lowest bit first (phase F4,
// step S6). "divider" is the number of clocks of a bit. A pulse of "send" with busy at 0 sends the
// byte; busy is 1 until the end of the stop bit.
module uart_tx (
  input clk,
  input rst,
  input [7:0] divider,
  input send,
  input [7:0] data,
  output busy,
  output line
);
  reg [9:0] shift;              // the stop bit, the byte, the start bit
  reg [3:0] left;               // bits that are still to send
  reg [7:0] count;
  assign busy = (left != 4'd0);
  assign line = busy ? shift[0] : 1'b1;

  always @(posedge clk) begin
    if (rst) begin
      shift <= 10'h3FF; left <= 4'd0; count <= 8'd0;
    end else if (!busy) begin
      if (send) begin
        shift <= {1'b1, data, 1'b0};
        left <= 4'd10;
        count <= divider - 8'd1;
      end
    end else if (count != 8'd0) begin
      count <= count - 8'd1;
    end else begin
      count <= divider - 8'd1;
      shift <= {1'b1, shift[9:1]};
      left <= left - 4'd1;
    end
  end
endmodule
