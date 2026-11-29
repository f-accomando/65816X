// s5a22_timer.v - the H and V timer of the 5A22: the flag $4211, which is also the IRQ of the core.
// $4200 bits 5-4 select the condition, checked in the first clk of each dot:
//   1  the dot is HTIME, in each line
//   2  the line is VTIME, at dot 0
//   3  the line is VTIME and the dot is HTIME
// A read of $4211 clears the flag. A write of $4200 that turns the timer off clears it too. A new
// condition in the clk of a read wins: no event is lost. A HTIME or VTIME that no counter reaches
// gives no event. The sources do not give the delay of the real chip: here the flag comes with
// the dot. Sources and open points: docs/design/ppu-plan.md, section 1.5.
module s5a22_timer (
  input clk,
  input rst,
  input dot_en,                 // first clk of a new dot
  input [8:0] hdot,
  input [8:0] vcnt,
  input [1:0] mode,             // $4200 bits 5-4
  input [8:0] htime,
  input [8:0] vtime,
  input off,                    // a write of $4200 with the bits 5-4 at 0
  input ack,                    // a read of $4211
  output reg timeup             // $4211 bit 7
);
  wire across = mode[0] ? (hdot == htime) : (hdot == 9'd0);
  wire down = !mode[1] || (vcnt == vtime);
  wire event_now = dot_en && (mode != 2'd0) && across && down;

  always @(posedge clk) begin
    if (rst || off) timeup <= 1'b0;
    else if (event_now) timeup <= 1'b1;
    else if (ack) timeup <= 1'b0;
  end
endmodule
