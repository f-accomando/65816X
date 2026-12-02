// cart_map.v - the cartridge behind the memory port mp_* (phase F4, step S1; phase F7 mappers).
// A read of the ROM area sends a request for the word of the byte in the clk of the strobe.
// "pending" is 1 from the next clk until the clk in which the byte arrives; "valid" marks that
// clk. The 5A22 holds the processor while "pending" is 1.
// Mappers (mapper):
//   0 = LoROM: banks $00-$7D and $80-$FF, offset $8000-$FFFF, 32 KB per bank (up to 4 MB).
//   1 = HiROM: banks $40-$7D and $C0-$FF (64 KB), and $00-$3F/$80-$BF at $8000-$FFFF (up to 4 MB).
//   2 = ExHiROM: as HiROM, with $80-$FF in the first 4 MB and $00-$7D in the second 4 MB (up to 8 MB).
// rom_mask gives its last byte: the ROM repeats above it. Writes have no effect.
//
// In accelerated mode (fast = 1) a buffer keeps the last words of 8 places (step S8). The read
// looks into it in the clk after the strobe: a word that is there gives "valid" in that clk, without
// a request, so that the processor takes it with no wait. Else the request goes out in that clk,
// one clk later than in SNES mode. The SNES mode does not use the buffer. The reset of the system
// empties it: the computer writes the memory only then.
module cart_map (
  input clk,
  input rst,
  input [23:0] addr,
  input rd,
  input fast,                   // accelerated mode: the buffer works
  input [1:0] mapper,           // 0 = LoROM, 1 = HiROM, 2 = ExHiROM
  input [22:0] rom_mask,        // the size of the ROM minus 1: 32 KB to 8 MB
  output [7:0] rdata,           // the byte of the last read, in the clk of "valid"; else 0
  output valid,
  output pending,
  // the memory port, as a client
  output mp_req,
  output [24:0] mp_addr,        // word address
  input mp_rdy,
  input mp_rvalid,
  input [15:0] mp_rdata
);
  wire is_lorom = (mapper == 2'd0);
  wire is_exhi = (mapper == 2'd2);
  wire not_wram = (addr[23:17] != 7'b0111111);
  wire hit = is_lorom ? (addr[15] && not_wram) : (not_wram && (addr[22] || addr[15]));
  wire start = rd && hit;
  wire [22:0] raw_place = is_lorom ? {1'b0, addr[22:16], addr[14:0]}
                                   : {is_exhi ? !addr[23] : 1'b0, addr[21:0]};
  wire [22:0] place = raw_place & rom_mask;     // the byte in the ROM

  reg [22:0] held;              // the byte of the read under way
  reg want;                     // the port did not take the request yet
  reg taken;                    // the port took it, and the word did not arrive

  // the buffer: one word for each value of the address bits 3 to 1
  reg looking;                  // the clk after a read in accelerated mode
  reg [7:0] full;
  reg [18:0] tag [0:7];         // the address bits 22 to 4 of the word
  reg [15:0] word [0:7];
  wire [2:0] slot = held[3:1];
  wire found = looking && full[slot] && (tag[slot] == held[22:4]);
  wire missed = looking && !found;

  // the address bus can change after the strobe
  wire [22:0] asked = (want || looking) ? held : place;
  assign mp_req = (start && !fast) || missed || want;
  assign mp_addr = {3'd0, asked[22:1]};
  assign pending = want || taken || missed;
  wire arrives = taken && mp_rvalid;
  assign valid = found || arrives;
  wire [15:0] given = found ? word[slot] : mp_rdata;
  assign rdata = valid ? (held[0] ? given[15:8] : given[7:0]) : 8'h00;

  always @(posedge clk) begin
    if (arrives && fast) begin
      word[slot] <= mp_rdata;
      tag[slot] <= held[22:4];
    end
    if (rst) begin
      held <= 23'd0; want <= 1'b0; taken <= 1'b0; looking <= 1'b0; full <= 8'h00;
    end else begin
      if (start) held <= place;
      looking <= start && fast;
      want <= mp_req && !mp_rdy;
      taken <= (mp_req && mp_rdy) || (taken && !mp_rvalid);
      if (arrives && fast) full <= full | (8'h01 << slot);
    end
  end
endmodule
