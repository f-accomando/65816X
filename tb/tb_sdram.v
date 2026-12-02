// tb_sdram.v - the controller of the SDRAM (rtl/sdram_ctrl.v) with the model of the chip
// (tb/sdram_model.v), which gets the clock inverted. The bench sends random requests of 1 to 16
// words, with random byte masks, to 64 rows in the 4 banks, and keeps a copy of the data. It
// checks each word, the clk of each read word and of each mp_wnext, the row, bank, and column on
// the pins, and the refreshes. Phases of 50,000 clks take turns: free running, with the counter of
// the controller; and as in SNES mode, with a window of 47 clks in each line, no request during it,
// and at least 6 clks between requests. There the controller must be ready for each request.
// +ops=<n>: requests (default 200,000). Compile with -DSDRAM64 for a chip of 64 MB.
`timescale 1ns/1ps
module tb_sdram;
  localparam LINE = 1596, WINDOW = 47, PHASE = 50000;
`ifdef SDRAM64
  localparam WIDE = 1;
`else
  localparam WIDE = 0;
`endif
  reg clk = 1'b0;
  always #20 clk = ~clk;                       // 25 MHz

  reg rst = 1'b1, windowed = 1'b0, window = 1'b0;
  reg mp_req = 1'b0, mp_we = 1'b0;
  reg [24:0] mp_addr = 25'd0;
  reg [3:0] mp_len = 4'd0;
  reg [1:0] mp_be = 2'b11;
  reg [15:0] mp_wdata = 16'd0;
  wire mp_rdy, mp_wnext, mp_rvalid;
  wire [15:0] mp_rdata;
  wire cke, csn, rasn, casn, wen, oe;
  wire [1:0] ba, dqm;
  wire [12:0] a;
  wire [15:0] dq_o;
  wire [15:0] dq;
  assign dq = oe ? dq_o : 16'bz;
  wire started;
  sdram_ctrl dut (
    .started(started), .clk(clk), .rst(rst), .col10(WIDE[0]), .windowed(windowed), .window(window), .mp_req(mp_req),
    .mp_rdy(mp_rdy), .mp_we(mp_we), .mp_addr(mp_addr), .mp_len(mp_len), .mp_be(mp_be),
    .mp_wdata(mp_wdata), .mp_wnext(mp_wnext), .mp_rvalid(mp_rvalid), .mp_rdata(mp_rdata), .sd_cke(cke),
    .sd_csn(csn), .sd_rasn(rasn), .sd_casn(casn), .sd_wen(wen), .sd_ba(ba), .sd_a(a), .sd_dqm(dqm),
    .sd_dq_o(dq_o), .sd_dq_oe(oe), .sd_dq_i(dq));
  sdram_model #(.COL_BITS(9 + WIDE)) chip (
    .clk(~clk), .cke(cke), .cs_n(csn), .ras_n(rasn), .cas_n(casn), .we_n(wen), .ba(ba), .a(a),
    .dqm(dqm), .dq(dq));

  // ---- the copy of the data: 64 rows, 4 banks, 512 columns
  reg [15:0] copy [0:131071];
  reg [1:0] known [0:131071];
  // the place of an index in the chip
  function [12:0] row_of;
    input [16:0] index;
    begin
      row_of = index[16:11] * 131 + 3;
    end
  endfunction
  function [9:0] column_of;
    input [16:0] index;
    begin
      column_of = WIDE ? {index[16], index[8:0]} : {1'b0, index[8:0]};
    end
  endfunction
  function [24:0] address_of;
    input [16:0] index;
    begin
      address_of = WIDE ? {row_of(index), index[10:9], column_of(index)}
                        : {1'b0, row_of(index), index[10:9], index[8:0]};
    end
  endfunction

  integer now = 0, fails = 0, ops = 200000, done = 0, seed = 3;
  integer k, words, offset;
  reg [16:0] base;
  reg [15:0] data [0:15];
  reg [15:0] first = 16'd0;                    // the first word of the request that waits
  // the read words that must come: by the clk, modulo 64
  reg expect_valid [0:63];
  reg [16:0] expect_at [0:63];
  reg expect_next [0:63];
  reg [15:0] next_word [0:63];
  // the request that waits or runs
  reg waiting = 1'b0;
  integer waited = 0, gap = 0, longest = 0;
  // the pins: the access under way
  reg [16:0] pin_base;
  integer pin_word = 0;
  // the refreshes
  integer refreshes = 0, in_window = 0, windows = 0, phase_start = 0, phase_refreshes = 0,
          last_refresh = 0, line_place = 0, free_phases = 0;
  reg window_before = 1'b0;

  task check;
    input ok;
    input [255:0] what;
    input integer value;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 12) $display("FAIL: %0s (%0d) in clk %0d", what, value, now);
        if (fails == 50) begin
          $display("SDRAM controller test: FAIL (%0d and more)", fails);
          $fatal(1);
        end
      end
    end
  endtask

  // a new request: the fields, and the data of a write
  task make;
    begin
      base = $random(seed);
      // the processor reads and writes one word at a time
      words = (windowed || {$random(seed)} % 5 < 3) ? 1 : 1 + {$random(seed)} % 16;
      offset = base[3:0];
      if (offset + words > 16) words = 16 - offset;
      mp_we = $random(seed);
      mp_be = ({$random(seed)} % 4 == 0) ? $random(seed) : 2'b11;
      mp_len = words - 1;
      mp_addr = address_of(base);
      for (k = 0; k < 16; k = k + 1) data[k] = $random(seed);
      first = data[0];
      mp_req = 1'b1;
      waiting = 1'b1;
      waited = 0;
    end
  endtask

  // the request is taken at the end of this clk
  task taken;
    reg [16:0] place;
    begin
      pin_base = base;
      for (k = 0; k < words; k = k + 1) begin
        place = base + k;
        if (mp_we) begin
          if (mp_be[0]) begin copy[place][7:0] = data[k][7:0]; known[place][0] = 1'b1; end
          if (mp_be[1]) begin copy[place][15:8] = data[k][15:8]; known[place][1] = 1'b1; end
          if (k > 0) begin
            expect_next[(now + 1 + k) % 64] = 1'b1;
            next_word[(now + 1 + k) % 64] = data[k];
          end
        end else begin
          expect_valid[(now + 4 + k) % 64] = 1'b1;
          expect_at[(now + 4 + k) % 64] = place;
        end
      end
      done = done + 1;
    end
  endtask

  // the commands of the pins, seen at the edge of the chip
  wire [3:0] command = {csn, rasn, casn, wen};
  always @(negedge clk) begin
    if (!rst && command == 4'b0011) begin                       // ACTIVE
      pin_word = 0;
      check(a === row_of(pin_base) && ba === pin_base[10:9], "the row and the bank", a);
    end
    if (!rst && (command == 4'b0101 || command == 4'b0100)) begin
      check(ba === pin_base[10:9] && (a[9:0] & (WIDE ? 10'h3FF : 10'h1FF)) === column_of(pin_base + pin_word),
            "the column", a);
      pin_word = pin_word + 1;
    end
    if (!rst && command == 4'b0001) begin                       // AUTO REFRESH
      refreshes = refreshes + 1;
      if (windowed) begin
        check(window === 1'b1, "a refresh outside the window", line_place);
        in_window = in_window + 1;
      end else if (done > 0 && now - phase_start > 400) begin
        check(now - last_refresh <= 240, "a long time without a refresh", now - last_refresh);
      end
      last_refresh = now;
      phase_refreshes = phase_refreshes + 1;
    end
  end

  // the bench acts 1 ns after the falling edge, with all signals of the clk settled
  always @(negedge clk) if (!rst) begin
    #1;
    // the answers of this clk
    check(mp_rvalid === expect_valid[now % 64], "mp_rvalid", mp_rvalid);
    if (expect_valid[now % 64]) begin
      if (known[expect_at[now % 64]][0])
        check(mp_rdata[7:0] === copy[expect_at[now % 64]][7:0], "the low byte", expect_at[now % 64]);
      if (known[expect_at[now % 64]][1])
        check(mp_rdata[15:8] === copy[expect_at[now % 64]][15:8], "the high byte", expect_at[now % 64]);
    end
    expect_valid[now % 64] = 1'b0;
    check(mp_wnext === expect_next[now % 64], "mp_wnext", mp_wnext);
    if (expect_next[now % 64]) mp_wdata = next_word[now % 64];
    else if (waiting) mp_wdata = first;
    expect_next[now % 64] = 1'b0;
    // the request
    if (waiting) begin
      if (mp_rdy === 1'b1) begin
        taken;
        waiting = 1'b0;
        gap = windowed ? 5 + {$random(seed)} % 8 : (({$random(seed)} % 2 == 0) ? 0 : {$random(seed)} % 12);
      end else begin
        waited = waited + 1;
        if (done > 0) begin
          if (windowed) check(1'b0, "not ready in SNES mode", waited);
          else if (waited > longest) longest = waited;
        end
      end
    end
  end

  // after the clk: the next request, and the window
  always @(posedge clk) if (!rst) begin
    #1;
    now = now + 1;
    if (now - phase_start >= PHASE && !waiting && !window && gap == 0) begin
      if (!windowed) begin
        check(phase_refreshes >= (now - phase_start) / 195 - 3 && phase_refreshes <= (now - phase_start) / 195 + 18,
              "refreshes of a free phase", phase_refreshes);
        free_phases = free_phases + 1;
      end
      windowed = !windowed;
      phase_start = now;
      phase_refreshes = 0;
      line_place = 0;
      last_refresh = now;
      gap = 30;
    end
    if (windowed) begin
      line_place = (line_place + 1) % LINE;
      window = (line_place >= 800) && (line_place < 800 + WINDOW);
    end else window = 1'b0;
    if (window_before && !window && windowed) begin
      check(in_window == 9, "refreshes of a window", in_window);
      windows = windows + 1;
    end
    if (!window) in_window = 0;
    window_before = window;
    if (mp_req && !waiting) mp_req = 1'b0;
    if (!waiting) begin
      if (gap > 0) gap = gap - 1;
      // in SNES mode no request starts near the window: the processor stands still then
      else if (done < ops && !(windowed && line_place >= 790 && line_place < 800 + WINDOW)) make;
    end
    if (!finishing && done >= ops && !waiting && gap == 0) begin
      finishing = 1'b1;
      finish_cnt = 0;
    end else if (finishing) begin
      finish_cnt = finish_cnt + 1;
      if (finish_cnt == 30) begin
        window = 1'b0;
        toggle_refs = refreshes;
      end
      if (finish_cnt >= 30 && finish_cnt < 1030) begin
        windowed = ((finish_cnt - 30) % 200) < 100;
      end else if (finish_cnt >= 1030) begin
        windowed = 1'b0;
      end
      if (finish_cnt == 1040) finish_test;
    end
  end

  reg finishing = 1'b0;
  integer finish_cnt = 0;
  integer toggle_refs = 0;
  task finish_test;
    begin
      check(refreshes - toggle_refs >= 4, "refreshes during rapid mode changes", refreshes - toggle_refs);
      chip.check_refresh;
      check(chip.errors == 0, "broken rules of the chip", chip.code);
      check(windows > 20 && free_phases > 0, "both kinds of phase", windows);
      if (fails != 0) begin
        $display("SDRAM controller test: FAIL (%0d)", fails);
        $fatal(1);
      end
      $display("SDRAM controller test: PASS, %0d MB: %0d requests, %0d reads and %0d writes of words, %0d refreshes, %0d windows, at most %0d clks of wait",
               32 * (1 + WIDE), done, chip.reads, chip.writes, refreshes, windows, longest);
      $finish;
    end
  endtask

  integer i;
  initial begin
    if ($value$plusargs("ops=%d", ops)) ;
    for (i = 0; i < 131072; i = i + 1) known[i] = 2'b00;
    for (i = 0; i < 64; i = i + 1) begin expect_valid[i] = 1'b0; expect_next[i] = 1'b0; end
    repeat (10) @(posedge clk);
    @(negedge clk) rst = 1'b0;
  end
  initial begin
    #800000000;                                // 800 ms: far more than the requests need
    $display("SDRAM controller test: FAIL: no end after %0d requests", done);
    $fatal(1);
  end
endmodule
