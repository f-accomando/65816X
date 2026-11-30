// sd_model.v - a model of an SD card in its SPI mode, written by this project for the tests of the
// boot ROM (phase F4, step S7). It knows CMD0, CMD8, CMD55, ACMD41, CMD58, and CMD17, as an SDHC
// card answers them. Its data are in "image", which the bench loads. It checks what the host does:
//   rule 1  a clock faster than 400 kHz before the card is ready
//   rule 2  CMD0 before 74 clocks without a selection
//   rule 3  CMD0 or CMD8 with a wrong check byte, or CMD8 with another argument
//   rule 4  a read of a sector that the image does not hold
// "errors" counts the broken rules; "code" gives the last one. The card gives each bit 14 ns after
// the falling edge of the clock. Without a selection its output floats.
`timescale 1ns/1ps
module sd_model #(parameter BYTES = 33280, parameter BUSY = 3, parameter GAP = 5) (
  input sck,
  input mosi,
  input cs_n,
  output miso
);
  reg [7:0] image [0:BYTES-1];
  integer errors = 0, code = 0;
  integer reads = 0;                       // sectors read

  reg out = 1'b1;
  assign miso = (cs_n === 1'b0) ? out : 1'bz;

  reg [7:0] queue [0:1023];                // the bytes to send
  integer head = 0, tail = 0;
  reg [7:0] command [0:5];
  integer have = 0;                        // bytes of the command that came
  reg [7:0] rx = 8'h00, tx = 8'hFF;
  integer bits = 0;                        // rising edges in this byte
  integer wake = 0;                        // clocks without a selection
  reg started = 1'b0, ready = 1'b0, app = 1'b0;
  integer tries = 0;
  realtime last = 0;

  task broken;
    input integer rule;
    begin
      errors = errors + 1;
      code = rule;
      $display("the SD card: rule %0d broken at %0t", rule, $time);
    end
  endtask

  task send;
    input [7:0] value;
    begin
      queue[tail] = value;
      tail = (tail + 1) % 1024;
    end
  endtask

  task execute;
    reg [5:0] number;
    reg [31:0] argument;
    reg was_app;
    integer i, from;
    begin
      number = command[0][5:0];
      argument = {command[1], command[2], command[3], command[4]};
      was_app = app;
      app = 1'b0;
      head = tail;                          // a command ends what was on its way
      if (number == 6'd0) begin
        if (wake < 74) broken(2);
        else if (command[5] !== 8'h95) broken(3);
        else begin
          started = 1'b1; ready = 1'b0; tries = 0;
          send(8'hFF); send(8'h01);
        end
      end else if (started) begin
        send(8'hFF);
        case (number)
          6'd8: begin
            if (command[5] !== 8'h87 || argument !== 32'h000001AA) broken(3);
            send(8'h01); send(8'h00); send(8'h00); send(8'h01); send(8'hAA);
          end
          6'd55: begin app = 1'b1; send(ready ? 8'h00 : 8'h01); end
          6'd41: begin
            if (!was_app || argument[30] !== 1'b1) send(8'h05);
            else if (tries < BUSY) begin tries = tries + 1; send(8'h01); end
            else begin ready = 1'b1; send(8'h00); end
          end
          6'd58: begin                    // the register: powered up, sector numbers
            send(ready ? 8'h00 : 8'h01); send(ready ? 8'hC0 : 8'h00); send(8'hFF); send(8'h80); send(8'h00);
          end
          6'd17: begin
            if (!ready) send(8'h05);
            else if ((argument + 1) * 512 > BYTES) begin broken(4); send(8'h40); end
            else begin
              send(8'h00);
              for (i = 0; i < GAP; i = i + 1) send(8'hFF);
              send(8'hFE);
              from = argument * 512;
              for (i = 0; i < 512; i = i + 1) send(image[from + i]);
              send(8'h12); send(8'h34);     // the check bytes: the host does not use them
              reads = reads + 1;
            end
          end
          default: send(8'h04);
        endcase
      end
    end
  endtask

  always @(posedge sck) begin
    if (!ready && last != 0 && $realtime - last < 2499.0) broken(1);
    last = $realtime;
    if (cs_n !== 1'b0) begin
      if (mosi === 1'b1) wake = wake + 1;
    end else begin
      rx = {rx[6:0], mosi};
      bits = bits + 1;
      if (bits == 8) begin
        bits = 0;
        if (have != 0 || rx[7:6] == 2'b01) begin
          command[have] = rx;
          have = have + 1;
          if (have == 6) begin
            have = 0;
            execute;
          end
        end
      end
    end
  end

  always @(negedge sck) begin
    if (cs_n === 1'b0) begin
      if (bits == 0) begin
        if (head != tail) begin
          tx = queue[head];
          head = (head + 1) % 1024;
        end else tx = 8'hFF;
      end
      out <= #14 tx[7 - bits];
    end
  end

  always @(cs_n) begin
    bits = 0; have = 0; head = tail; tx = 8'hFF; out = 1'b1;
  end
endmodule
