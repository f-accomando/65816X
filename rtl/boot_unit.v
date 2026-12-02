// boot_unit.v - the start of the machine without a computer (phase F4, step S7,
// docs/design/memory.md): the boot ROM, the link to the SD card, and a port that writes the
// cartridge into the memory. The program of the boot ROM is tests/boot.asm.
// While the boot ROM is on ("boot_on"), banks $00 give it at $8000-$FFFF (4 KB, repeated) in place
// of the cartridge. Registers, in banks $00-$3F and $80-$BF:
//   $5F04  write bit 0 = 1: the boot ROM goes off, until the next reset.  Read bit 0: 1 = off
//   $5F05  the size of the ROM: 32 KB << size, size 0 to 7 (only while the boot ROM is on)
//   $5F08  write: send this byte to the card.  Read: the byte that the card sent in that transfer
//   $5F09  bit 0: 1 = the card is selected; bit 1: 1 = fast clock.  Read bit 7: a transfer runs
//   $5F10, $5F11, $5F12  the byte address in the cartridge memory: low, middle, high
//   $5F13  write: this byte goes to that address, and the address goes up by 1
//   $5F14  write: 512 bytes of the card go to the memory, from that address on, without the
//          processor.  Read bit 7: this copy runs. While it runs, do not use $5F08 and $5F13
// $5F10-$5F14 work only while the boot ROM is on. A byte needs at most 10 clocks to reach the
// memory: a program that stores bytes one after the other is slower than that.
module boot_unit (
  input clk,
  input rst,
  input boot,                   // this start uses the boot ROM
  input [23:0] addr,
  input wr,
  input [7:0] wdata,
  output [7:0] rdata,           // the byte of the boot ROM or of a register; else 0
  output boot_on,
  output reg sized,             // the program gave the size of the ROM
  output reg [22:0] size_mask,  // the last byte of the ROM
  output reg [1:0] mapper,      // 0 = LoROM, 1 = HiROM, 2 = ExHiROM
  // the write port of the cartridge memory
  output reg w_req,
  output reg [22:0] w_addr,     // byte address
  output reg [7:0] w_data,
  input w_rdy,
  // the SD card
  output card_clk,
  output card_mosi,
  output reg card_cs_n,
  input card_miso
);
  reg off;
  assign boot_on = boot && !off;

  wire hit_rom = boot_on && (addr[23:16] == 8'h00) && addr[15];
  wire hit_reg = (addr[22] == 1'b0) && (addr[15:8] == 8'h5F);
  wire put = wr && hit_reg;
  wire [7:0] which = addr[7:0];

  wire [7:0] rom_q;
  boot_rom u_rom (.clk(clk), .addr(addr[11:0]), .data(rom_q));

  reg fast;
  wire [7:0] got;
  wire busy, done;
  reg [9:0] left;               // bytes of the copy that did not come from the card yet
  wire copy = (left != 10'd0);
  wire next = copy && !busy && !done && !w_req;       // the copy asks the card for a byte
  spi_sd u_spi (.clk(clk), .rst(rst), .start(next || (put && (which == 8'h08))),
                .data(copy ? 8'hFF : wdata), .fast(fast), .got(got), .busy(busy), .done(done),
                .sck(card_clk), .mosi(card_mosi), .miso(card_miso));

  reg [7:0] value;
  always @* begin
    case (which)
      8'h04: value = {7'h00, !boot_on};
      8'h08: value = got;
      8'h09: value = {busy, 5'h00, fast, !card_cs_n};
      8'h14: value = {copy || w_req, 7'h00};
      default: value = 8'h00;
    endcase
  end

  // as the other devices: the read data come one clock after the address
  reg from_rom;
  reg [7:0] from_reg;
  always @(posedge clk) begin
    from_rom <= hit_rom;
    from_reg <= (hit_reg && !hit_rom) ? value : 8'h00;
  end
  assign rdata = from_rom ? rom_q : from_reg;

  always @(posedge clk) begin
    if (rst) begin
      off <= 1'b0; sized <= 1'b0; size_mask <= 23'd0; mapper <= 2'd0; fast <= 1'b0; card_cs_n <= 1'b1;
      w_req <= 1'b0; w_addr <= 23'd0; w_data <= 8'h00; left <= 10'd0;
    end else begin
      if (w_req && w_rdy) begin
        w_req <= 1'b0;
        w_addr <= w_addr + 23'd1;
      end
      if (copy && done) begin
        w_req <= 1'b1;
        w_data <= got;
        left <= left - 10'd1;
      end
      if (put && (which == 8'h04) && wdata[0]) off <= 1'b1;
      if (put && (which == 8'h09)) begin
        card_cs_n <= !wdata[0];
        fast <= wdata[1];
      end
      if (put && boot_on) begin
        case (which)
          8'h05: begin
            sized <= 1'b1;
            size_mask <= {8'h00, 15'h7FFF} | ((23'h7F8000 >> (4'd8 - ((wdata[3:0] > 4'd8) ? 4'd8 : wdata[3:0]))) & 23'h7F8000);
            mapper <= wdata[5:4];
          end
          8'h10: w_addr[7:0] <= wdata;
          8'h11: w_addr[15:8] <= wdata;
          8'h12: w_addr[22:16] <= wdata[6:0];
          8'h13: begin w_req <= 1'b1; w_data <= wdata; end
          8'h14: left <= 10'd512;
          default: ;
        endcase
      end
    end
  end
endmodule
