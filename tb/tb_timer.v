// tb_timer.v - the H and V timer alone (rtl/s5a22_timer.v), against a second description of it.
// The bench makes lines of 1364, 1360, and 1368 master clocks, with line numbers around the end of
// a frame. It gives each event as a time in master clocks from the first clock. The expected times
// come from the start time of each line: start + 14 + 4 * HTIME, or start of the line before + 1374.
`timescale 1ns/1ps
module tb_timer;
  reg clk = 1'b0, rst = 1'b1, tick = 1'b0, load = 1'b0, ack = 1'b0, skip_153 = 1'b0;
  reg [10:0] hclk = 11'd0;
  reg [8:0] vcnt = 9'd0, htime = 9'd0, vtime = 9'd0;
  reg [1:0] mode = 2'd0, load_mode = 2'd0;
  wire timeup;
  integer fails = 0, runs = 0, events = 0;

  s5a22_timer dut (.clk(clk), .rst(rst), .tick(tick), .hclk(hclk), .vcnt(vcnt), .mode(mode),
                   .load(load), .load_mode(load_mode), .htime(htime), .vtime(vtime), .ack(ack),
                   .skip_153(skip_153), .timeup(timeup));
  always #5 clk = ~clk;

  localparam LINES = 14;
  integer len [0:LINES-1], num [0:LINES-1], start [0:LINES-1];
  integer got [0:63], want [0:63];
  integer ngot, nwant;

  task check;
    input ok;
    input [255:0] what;
    input integer value;
    begin
      if (ok !== 1'b1) begin
        if (fails < 20) $display("FAIL: %0s (%0d), mode %0d htime %0d vtime %0d", what, value,
                                 mode, htime, vtime);
        fails = fails + 1;
      end
    end
  endtask

  // one clk with these inputs; the outputs are read after the edge
  task step;
    begin
      @(posedge clk);
      #1;
    end
  endtask

  task reset_timer;
    begin
      rst = 1'b1; tick = 1'b0; load = 1'b0; ack = 1'b0; hclk = 11'd0; vcnt = 9'd0;
      step; step;
      rst = 1'b0;
    end
  endtask

  // the lines, once; "slow" gives each master clock a second clk without a tick
  task run_lines;
    input integer slow;
    integer i, c, now;
    begin
      reset_timer;
      ngot = 0;
      for (i = 0; i < LINES; i = i + 1)
        for (c = 0; c < len[i]; c = c + 1) begin
          now = start[i] + c;
          hclk = c; vcnt = num[i]; tick = 1'b1; ack = 1'b0;
          step;
          if (timeup === 1'b1) begin
            if (ngot < 64) got[ngot] = now;
            ngot = ngot + 1;
            tick = 1'b0; ack = 1'b1;      // the read of $4211
            step;
            check(timeup === 1'b0, "the read did not clear the flag", now);
            ack = 1'b0;
          end else if (slow != 0) begin
            tick = 1'b0;
            step;
          end
        end
    end
  endtask

  task expected;
    integer i, t;
    begin
      nwant = 0;
      for (i = 0; i < LINES; i = i + 1) begin
        if (mode == 2'd2 || (mode != 2'd0 && htime == 9'd0)) begin
          // the event of line i, from the start of the line before
          if (i > 0 && (mode == 2'd1 || num[i] == vtime)) begin
            want[nwant] = start[i-1] + 1374;
            nwant = nwant + 1;
          end
        end else if (mode != 2'd0 && htime <= 9'd339) begin
          t = start[i] + 14 + 4 * htime;
          if ((mode == 2'd1 || num[i] == vtime) && t < start[LINES-1] + len[LINES-1]) begin
            want[nwant] = t;
            nwant = nwant + 1;
          end
        end
      end
    end
  endtask

  task one;
    input [1:0] m;
    input [8:0] h;
    input [8:0] v;
    input integer slow;
    integer k;
    begin
      mode = m; htime = h; vtime = v;
      expected;
      run_lines(slow);
      check(ngot == nwant, "number of events", ngot * 1000 + nwant);
      for (k = 0; k < nwant && k < ngot && k < 64; k = k + 1)
        check(got[k] == want[k], "time of an event", got[k] - want[k]);
      runs = runs + 1;
      events = events + ngot;
    end
  endtask

  integer i, h, v;
  integer hs [0:12], vs [0:5];

  initial begin
    for (i = 0; i < LINES; i = i + 1) begin
      num[i] = (i < 6) ? (256 + i) : (i - 6);
      len[i] = (i == 3 || i == 8) ? 1360 : ((i == 5 || i == 10) ? 1368 : 1364);
      start[i] = (i == 0) ? 0 : start[i-1] + len[i-1];
    end
    hs[0] = 0; hs[1] = 1; hs[2] = 2; hs[3] = 100; hs[4] = 255; hs[5] = 256; hs[6] = 300;
    hs[7] = 336; hs[8] = 337; hs[9] = 338; hs[10] = 339; hs[11] = 340; hs[12] = 511;
    vs[0] = 258; vs[1] = 260; vs[2] = 0; vs[3] = 3; vs[4] = 5; vs[5] = 300;
    one(2'd0, 9'd100, 9'd3, 0);
    for (h = 0; h < 13; h = h + 1) one(2'd1, hs[h], 9'd3, 0);
    for (v = 0; v < 6; v = v + 1) one(2'd2, 9'd100, vs[v], 0);
    for (h = 0; h < 13; h = h + 1)
      for (v = 0; v < 6; v = v + 1) one(2'd3, hs[h], vs[v], 0);
    one(2'd1, 9'd338, 9'd0, 1);           // two clk for each master clock
    one(2'd3, 9'd0, 9'd3, 1);

    // ---- the clk of an event: H = 10 is clock 54 ----
    mode = 2'd1; htime = 9'd10;
    reset_timer;
    hclk = 11'd54; tick = 1'b1; ack = 1'b1; step;
    check(timeup === 1'b1, "a read in the clk of an event loses it", 0);
    tick = 1'b0; step;
    check(timeup === 1'b0, "a read after the event keeps the flag", 0);
    ack = 1'b0; step;
    check(timeup === 1'b0, "an event without a tick", 0);
    // a write that turns the timer on in the clk of the event
    mode = 2'd0; tick = 1'b1; load = 1'b1; load_mode = 2'd1; step;
    check(timeup === 1'b1, "the write that turns the timer on misses its own clk", 0);
    // a write that keeps the timer on keeps the flag
    mode = 2'd1; tick = 1'b0; load_mode = 2'd3; step;
    check(timeup === 1'b1, "a write of $4200 with a mode clears the flag", 0);
    // a write that turns it off clears the flag, also in the clk of an event
    load_mode = 2'd0; step;
    check(timeup === 1'b0, "a write that turns the timer off keeps the flag", 0);
    tick = 1'b1; step;
    check(timeup === 1'b0, "an event in the clk that turns the timer off", 0);
    load = 1'b0; step;
    check(timeup === 1'b1, "the timer without a write", 0);
    rst = 1'b1; step;
    check(timeup === 1'b0, "reset keeps the flag", 0);

    // ---- dot 153 exception: htime = 153 is clock 626 ----
    mode = 2'd1; htime = 9'd153; skip_153 = 1'b1;
    reset_timer;
    hclk = 11'd626; tick = 1'b1; step;
    check(timeup === 1'b0, "dot 153 gives an IRQ when skip_153 is 1", 0);
    skip_153 = 1'b0; step;
    check(timeup === 1'b1, "dot 153 misses when skip_153 is 0", 0);
    skip_153 = 1'b0;

    if (fails != 0) $fatal(1);
    $display("Timer test: PASS, %0d runs, %0d events", runs, events);
    $finish;
  end
endmodule
