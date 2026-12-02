// host_port.v - the port of a computer on the serial line (phase F4, step S6,
// docs/design/memory.md): it loads the cartridge into the SDRAM, reads it back, and stops and
// starts the system. It is client 1 of the memory port. The system stands in reset until the
// computer starts it. Commands, each one with its answer:
//   'I'                  'K', a status byte, the version 1. The status: bit 0 the memory test is
//                        over, bit 1 it passed, bit 2 the chip holds 64 MB, bit 3 the system runs
//   'S'                  the system stops (reset): 'K'
//   'G'                  the system starts: 'K'
//   'M' size             the ROM has 32 KB << size, size 0 to 7: 'K'
//   'W' a2 a1 a0 n bytes writes n + 1 bytes from the byte address a2 a1 a0: 'K' after the last one
//   'R' a2 a1 a0 n       reads n + 1 bytes: the bytes
// 'W' and 'R' while the system runs give 'E'; 'W' takes its bytes first. Another command gives '?'.
// A command that waits for a byte for 2^23 clocks (a third of a second at 25 MHz) ends.
// With "autoboot", the system runs from the start, with the boot ROM (boot_unit.v), until the
// first 'S' or 'G' of the computer: from then on the computer decides, without the boot ROM.
module host_port (
  input clk,
  input rst,
  input [7:0] divider,          // clocks of a bit of the serial line
  input line_in,
  output line_out,
  input [2:0] test,             // {the chip holds 64 MB, the test passed, the test is over}
  input autoboot,               // start from the SD card: a register that holds after rst
  output run,                   // 1 = the system runs
  output boot,                  // 1 = it starts with the boot ROM
  output reg [22:0] rom_mask,   // the last byte of the ROM
  output reg [1:0] mapper,      // 0 = LoROM, 1 = HiROM, 2 = ExHiROM
  // the memory port: one word at a time
  output reg req,
  output reg we,
  output [24:0] addr,
  output [1:0] be,
  output [15:0] wdata,
  input rdy,
  input rvalid,
  input [15:0] rdata
);
  localparam S_COMMAND = 4'd0, S_SIZE = 4'd1, S_ADDRESS = 4'd2, S_COUNT = 4'd3, S_BYTE = 4'd4,
             S_WRITE = 4'd5, S_READ = 4'd6, S_SEND = 4'd7, S_REPLY = 4'd8, S_STATUS = 4'd9,
             S_VERSION = 4'd10, S_LAST = 4'd11;
  wire got;
  wire [7:0] byte_in;
  uart_rx u_rx (.clk(clk), .rst(rst), .divider(divider), .line(line_in), .valid(got), .data(byte_in));
  reg send;
  reg [7:0] byte_out;
  wire sending;
  uart_tx u_tx (.clk(clk), .rst(rst), .divider(divider), .send(send), .data(byte_out), .busy(sending),
                .line(line_out));

  reg [3:0] state;
  reg started;                  // the state that the computer gave last: 1 = run
  reg touched;                  // the computer sent 'S' or 'G'
  assign run = touched ? started : autoboot;
  assign boot = autoboot && !touched;
  reg reading;                  // the command under way is 'R', else 'W'
  reg [1:0] n_address;          // bytes of the address that came
  reg [23:0] place;             // the byte address
  reg [7:0] left;               // bytes after this one
  reg [7:0] held;               // the byte to write, or the byte that was read
  reg refuse;                   // the system runs: no access
  reg [22:0] quiet;             // clks without a byte inside a command
  reg waiting;                  // a read word is on its way

  assign addr = {2'b00, place[23:1]};
  assign be = place[0] ? 2'b10 : 2'b01;
  assign wdata = {held, held};

  // the states that wait for a byte of the computer
  wire wants = (state == S_SIZE) || (state == S_ADDRESS) || (state == S_COUNT) || (state == S_BYTE);

  always @(posedge clk) begin
    send <= 1'b0;
    if (rst) begin
      state <= S_COMMAND; started <= 1'b0; touched <= 1'b0; rom_mask <= 23'h00FFFF; mapper <= 2'd0; req <= 1'b0; we <= 1'b0; reading <= 1'b0;
      n_address <= 2'd0; place <= 24'd0; left <= 8'd0; held <= 8'd0; refuse <= 1'b0; quiet <= 23'd0;
      byte_out <= 8'd0; waiting <= 1'b0;
    end else begin
      quiet <= (wants && !got) ? quiet + 23'd1 : 23'd0;
      case (state)
        S_COMMAND: if (got) begin
          reading <= (byte_in == "R");
          n_address <= 2'd0;
          refuse <= run;
          case (byte_in)
            "I": begin byte_out <= "K"; state <= S_STATUS; end
            "S": begin started <= 1'b0; touched <= 1'b1; byte_out <= "K"; state <= S_REPLY; end
            "G": begin started <= 1'b1; touched <= 1'b1; byte_out <= "K"; state <= S_REPLY; end
            "M": state <= S_SIZE;
            "W", "R": state <= S_ADDRESS;
            default: begin byte_out <= "?"; state <= S_REPLY; end
          endcase
        end
        S_SIZE: if (got) begin
          rom_mask <= {8'h00, 15'h7FFF} | ((23'h7F8000 >> (4'd8 - ((byte_in[3:0] > 4'd8) ? 4'd8 : byte_in[3:0]))) & 23'h7F8000);
          mapper <= byte_in[5:4];
          byte_out <= "K";
          state <= S_REPLY;
        end
        S_ADDRESS: if (got) begin
          place <= {place[15:0], byte_in};
          n_address <= n_address + 2'd1;
          if (n_address == 2'd2) state <= S_COUNT;
        end
        S_COUNT: if (got) begin
          left <= byte_in;
          if (!reading) state <= S_BYTE;
          else if (refuse) begin byte_out <= "E"; state <= S_REPLY; end
          else begin req <= 1'b1; we <= 1'b0; state <= S_READ; end
        end
        S_BYTE: if (got) begin
          held <= byte_in;
          if (!refuse) begin req <= 1'b1; we <= 1'b1; state <= S_WRITE; end
          else if (left == 8'd0) begin byte_out <= "E"; state <= S_REPLY; end
          else left <= left - 8'd1;
        end
        S_WRITE: if (rdy) begin
          req <= 1'b0;
          place <= place + 24'd1;
          if (left == 8'd0) begin byte_out <= "K"; state <= S_REPLY; end
          else begin left <= left - 8'd1; state <= S_BYTE; end
        end
        S_READ: begin
          if (req && rdy) begin req <= 1'b0; waiting <= 1'b1; end
          if (waiting && rvalid) begin
            waiting <= 1'b0;
            byte_out <= place[0] ? rdata[15:8] : rdata[7:0];
            state <= S_SEND;
          end
        end
        S_SEND: if (!sending && !send) begin
          send <= 1'b1;
          place <= place + 24'd1;
          if (left == 8'd0) state <= S_COMMAND;
          else begin left <= left - 8'd1; req <= 1'b1; state <= S_READ; end
        end
        S_REPLY: if (!sending && !send) begin
          send <= 1'b1;
          state <= S_COMMAND;
        end
        S_STATUS: if (!sending && !send) begin
          send <= 1'b1;
          state <= S_VERSION;
        end
        S_VERSION: if (!sending && !send) begin           // after 'K': the status
          byte_out <= {4'h0, run, test};
          send <= 1'b1;
          state <= S_LAST;
        end
        S_LAST: if (!sending && !send) begin              // then the version
          byte_out <= 8'd1;
          send <= 1'b1;
          state <= S_COMMAND;
        end
        default: state <= S_COMMAND;
      endcase
      if (quiet == {23{1'b1}}) state <= S_COMMAND;
    end
  end
endmodule
