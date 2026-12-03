// s5a22_bus.v - the length of each processor cycle, as on the SNES (phase F3,
// docs/design/snes-timing.md). A cycle starts in the first clk of phase 0 with halt at 0. The
// unit counts the pulses of mce from that clk, and holds bus_wait of the core until the cycle has
// its length in master clocks. It ends in the clk of the last pulse.
//   6   no memory access; banks $00-$3F and $80-$BF: $2000-$3FFF and $4200-$5FFF
//   8   those banks: $0000-$1FFF, $6000-$7FFF, and $8000-$FFFF of banks $00-$3F; banks $40-$7F
//   12  banks $00-$3F and $80-$BF: $4000-$41FF
//   6 or 8, by memsel (bit 0 of $420D): banks $80-$BF $8000-$FFFF, and banks $C0-$FF
// The length comes from the address of phase 0 and stays for the cycle. A write with vda and vpa
// at 0 (the modify cycle in emulation mode) counts as a cycle without a memory access.
// With fast at 1 (accelerated mode), a cycle takes 3 clks, whatever mce does. Only an access to
// $2100-$21FF or $4000-$43FF of banks $00-$3F and $80-$BF keeps its length in master clocks, so
// that the video and I/O chips keep their time. fast also counts from phase 0.
// hold keeps bus_wait at 1 while the memory did not answer a read (phase F4). In SNES mode the
// memory answers before the shortest cycle ends, so hold changes no length there.
module s5a22_bus (
  input clk,
  input rst,
  input mce,                    // master clock enable
  input halt,                   // the core does not start a cycle
  input [23:0] addr,
  input vda,
  input vpa,
  input memsel,                 // 1 = fast ROM in the upper banks
  input fast,                   // 1 = accelerated mode
  input [7:0] speed,            // $5F02: extra clks per cycle in accelerated mode (0 = fastest)
  input hold,                   // 1 = the read data did not arrive yet
  output bus_wait,
  output busy,                  // 1 in phase 1: a cycle started and did not end
  output reg [2:0] mphase,      // pulses of mce since reset, modulo 8: the alignment of the DMA
  output [3:0] next_length      // the length of a cycle at "addr", also while the core waits
);
  wire [7:0] bank = addr[23:16];
  wire [15:0] low = addr[15:0];

  reg [3:0] length;
  always @* begin
    length = 4'd8;
    if (!vda && !vpa) begin
      length = 4'd6;
    end else if (bank[6]) begin
      if (bank[7] && memsel) length = 4'd6;
    end else if (low[15]) begin
      if (bank[7] && memsel) length = 4'd6;
    end else if (low[15:13] == 3'b001) begin             // $2000-$3FFF
      length = 4'd6;
    end else if (low[15:9] == 7'b0100000) begin          // $4000-$41FF
      length = 4'd12;
    end else if (low[15:13] == 3'b010) begin             // $4200-$5FFF
      length = 4'd6;
    end
  end

  wire window = !bank[6] && (low[15:8] == 8'h21 || low[15:10] == 6'b010000);
  wire access = vda || vpa;

  reg second;                   // 1 in phase 1 of the core
  reg quick;                    // a cycle of 3 + speed clks, kept from phase 0
  reg held;                     // 1 from the second clk of phase 1
  reg [7:0] wait_rem;           // remaining extra clks from $5F02
  reg wait_zero;                // registered (wait_rem == 8'd0)
  reg [3:0] count;              // pulses of mce of this cycle before this clk
  reg [3:0] len;                // the length, kept from phase 0
  wire [4:0] now = {1'b0, count} + {4'b0000, mce};
  wire quick_done = held && wait_zero;
  assign bus_wait = (quick ? !quick_done : now < {1'b0, len}) || hold;
  assign busy = second;
  assign next_length = length;

  always @(posedge clk) begin
    if (rst) mphase <= 3'd0;
    else if (mce) mphase <= mphase + 3'd1;
  end

  always @(posedge clk) begin
    if (rst) begin
      second <= 1'b0;
      count <= 4'd0;
      len <= 4'd8;
      quick <= 1'b0;
      held <= 1'b0;
      wait_rem <= 8'd0;
      wait_zero <= 1'b1;
    end else if (second && !bus_wait) begin              // the cycle ends in this clk
      second <= 1'b0;
      count <= 4'd0;
      held <= 1'b0;
      wait_rem <= 8'd0;
      wait_zero <= 1'b1;
    end else if (second || !halt) begin
      second <= 1'b1;
      if (!second) begin
        len <= length;
        quick <= fast && !(window && access);
        wait_rem <= speed;
        wait_zero <= (speed == 8'd0);
      end else if (!held) begin
        held <= 1'b1;
      end else if (!wait_zero) begin
        wait_rem <= wait_rem - 8'd1;
        wait_zero <= (wait_rem == 8'd1);
      end
      if (mce && count != 4'd15) count <= count + 4'd1;   // a long hold must not start again
    end
  end
endmodule
