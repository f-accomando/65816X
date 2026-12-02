// cart_sram.v - 32 KB cartridge save RAM (phase F7).
// LoROM (mapper 0): banks $70-$7D and $F0-$FF, offset $0000-$7FFF (mirrored every 32 KB).
// HiROM / ExHiROM (mapper 1 or 2): banks $20-$3F and $A0-$BF, offset $6000-$7FFF (4 x 8 KB).
// Single address with registered read so Yosys maps it to block RAM (DP16KD).
module cart_sram (
  input clk,
  input rst,
  input [23:0] addr,
  input wr,
  input [7:0] wdata,
  input [1:0] mapper,
  output reg [7:0] rdata,
  output hit
);
  reg [7:0] mem [0:32767];

  wire is_lorom = (mapper == 2'd0);
  wire not_wram = (addr[23:17] != 7'b0111111);
  wire hit_lo = (addr[23:20] == 4'h7 || addr[23:20] == 4'hF) && not_wram && !addr[15];
  wire hit_hi = !addr[22] && addr[21] && (addr[15:13] == 3'b011);
  assign hit = is_lorom ? hit_lo : hit_hi;

  wire [14:0] s_addr = is_lorom ? addr[14:0] : {addr[17:16], addr[12:0]};
  wire we = !rst && wr && hit;

  always @(posedge clk) begin
    if (we) mem[s_addr] <= wdata;
    rdata <= mem[s_addr];
  end
endmodule
