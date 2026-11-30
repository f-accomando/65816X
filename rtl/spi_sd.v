// spi_sd.v - the serial link to the SD card in its SPI mode (phase F4, step S7,
// docs/design/memory.md). One transfer moves one byte in each direction, the highest bit first. The
// clock of the card rests at 0. The card takes a bit at the rising edge and gives the next one
// after the falling edge. Slow: 32 clocks for each half of a bit, 390 kHz at 25 MHz, for the start
// of the card (at most 400 kHz). Fast: 1 clock for each half, 12.5 MHz.
module spi_sd (
  input clk,
  input rst,
  input start,                  // send "data"; no effect while busy
  input [7:0] data,
  input fast,
  output reg [7:0] got,         // the byte of the last transfer
  output reg busy,
  output reg done,              // one clk pulse: the first clk after a transfer; "got" holds its byte
  output reg sck,
  output mosi,                  // 1 while no transfer runs
  input miso
);
  localparam SLOW = 5'd31;
  reg [7:0] shift;
  reg [4:0] hold;               // clocks left in this half of a bit
  reg [2:0] count;              // the bit under way
  reg level;                    // the bit that the card gave
  wire [4:0] half = fast ? 5'd0 : SLOW;

  assign mosi = busy ? shift[7] : 1'b1;

  always @(posedge clk) begin
    done <= 1'b0;
    if (rst) begin
      busy <= 1'b0; sck <= 1'b0; shift <= 8'hFF; got <= 8'hFF; hold <= 5'd0; count <= 3'd0; level <= 1'b1;
    end else if (!busy) begin
      if (start) begin busy <= 1'b1; shift <= data; hold <= half; count <= 3'd0; end
    end else if (hold != 5'd0) begin
      hold <= hold - 5'd1;
    end else begin
      hold <= half;
      if (!sck) begin
        sck <= 1'b1;
        level <= miso;
      end else begin
        sck <= 1'b0;
        shift <= {shift[6:0], level};
        count <= count + 3'd1;
        if (count == 3'd7) begin busy <= 1'b0; done <= 1'b1; got <= {shift[6:0], level}; end
      end
    end
  end
endmodule
