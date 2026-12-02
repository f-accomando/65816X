// s5a22_timer.v - the H and V timer of the 5A22: the flag $4211, which is also the IRQ of the core.
// $4200 bits 5-4 select the condition:
//   1  the dot is HTIME, in each line
//   2  the line is VTIME
//   3  the line is VTIME and the dot is HTIME
// The flag comes 14 + 4 * HTIME master clocks after the start of the line. With HTIME = 0, and in
// mode 2, it comes 1374 master clocks after the start of the line before: clock 10 of the line
// after a normal line. An HTIME near the end of the line gives the flag in the next line. HTIME
// above 339 gives no event, and so does a VTIME that no line reaches.
// A read of $4211 clears the flag. A write of $4200 that turns the timer off clears it too. A write
// that turns it on counts in its own clk. A new condition in the clk of a read wins: no event is
// lost. Not done: the chip gives no IRQ at dot 153 of two special lines.
// Sources and open points: docs/design/ppu-plan.md, section 1.5.
module s5a22_timer (
  input clk,
  input rst,
  input tick,                   // first clk of a new master clock
  input [10:0] hclk,            // master clock in the line
  input [8:0] vcnt,
  input [1:0] mode,             // $4200 bits 5-4
  input load,                   // a write of $4200
  input [1:0] load_mode,        // its bits 5-4
  input [8:0] htime,
  input [8:0] vtime,
  input ack,                    // a read of $4211
  input skip_153,               // 1: no IRQ at dot 153 (short line or last line of frame)
  output reg timeup             // $4211 bit 7
);
  // the line before this one: its number and its length in master clocks
  reg [10:0] last_clk, before_len;
  reg [8:0] last_line, before_line;
  always @(posedge clk) begin
    if (rst) begin
      last_clk <= 11'd0; last_line <= 9'd0; before_len <= 11'd0; before_line <= 9'd0;
    end else if (tick) begin
      last_clk <= hclk;
      last_line <= vcnt;
      if (hclk == 11'd0) begin
        // 0 = no line before this one: the first clocks after reset
        before_len <= (last_clk == 11'd0) ? 11'd0 : last_clk + 11'd1;
        before_line <= last_line;
      end
    end
  end

  wire [1:0] now = load ? load_mode : mode;
  wire off = load && (load_mode == 2'd0);

  wire [11:0] target = {1'b0, htime, 2'b00} + 12'd14;
  wire [11:0] since = {1'b0, hclk} + {1'b0, before_len};   // from the start of the line before
  wire this_ok = !now[1] || (vcnt == vtime);
  wire last_ok = !now[1] || (before_line == vtime);
  wire from_zero = !now[0] || (htime == 9'd0);

  wire zero_event = (since == 12'd1374) && this_ok;
  wire here = ({1'b0, hclk} == target) && this_ok;
  wire late = (since == target) && last_ok && (before_len != 11'd0);
  wire dot_event = (htime <= 9'd339) && (here || late);
  wire skip_dot153 = skip_153 && now[0] && (htime == 9'd153);
  wire event_now = tick && (now != 2'd0) && !skip_dot153 && (from_zero ? zero_event : dot_event);

  always @(posedge clk) begin
    if (rst || off) timeup <= 1'b0;
    else if (event_now) timeup <= 1'b1;
    else if (ack) timeup <= 1'b0;
  end
endmodule
