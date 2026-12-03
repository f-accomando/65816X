// tb_cart.v - the cartridge behind the memory port: rtl/cart_map.v and rtl/mp_bram.v together. The
// bench reads random addresses, one at a time, as the 5A22 does: a strobe, then it waits. The
// address bus takes other values while it waits. The memory takes requests at random, and changes
// its latency between reads. Checks: a read of the ROM keeps "pending" at 1 from the next clk until
// the clk of "valid", gives one "valid", "latency" clks after the clk in which the memory took the
// request, and the byte of the address. Other addresses ask nothing. In accelerated mode, the bench
// keeps its own copy of the read buffer: a word that is there comes in the next clk without a
// request; another one is asked in the next clk. Some resets change the memory: the buffer must be
// empty after them.
`timescale 1ns/1ps
module tb_cart;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg rst = 1'b1, rd = 1'b0, stall = 1'b0, fast = 1'b0, pf = 1'b0;
  reg [1:0] mapper = 2'd0;
  reg [23:0] addr = 24'd0;
  reg [2:0] latency = 3'd4;
  reg [22:0] rom_mask = 23'h00FFFF;
  wire [7:0] rdata;
  wire valid, pending, mp_req, mp_rdy, mp_rvalid;
  wire [24:0] mp_addr;
  wire [15:0] mp_rdata;
  cart_map u_cart (.clk(clk), .rst(rst), .addr(addr), .rd(rd), .fast(fast), .prefetch(pf), .mapper(mapper), .rom_mask(rom_mask), .rdata(rdata), .valid(valid),
                   .pending(pending), .mp_req(mp_req), .mp_addr(mp_addr), .mp_rdy(mp_rdy),
                   .mp_rvalid(mp_rvalid), .mp_rdata(mp_rdata));
  mp_bram u_mem (.clk(clk), .rst(rst), .mp_req(mp_req), .mp_addr(mp_addr), .mp_rdy(mp_rdy),
                 .mp_rvalid(mp_rvalid), .mp_rdata(mp_rdata), .latency(latency), .stall(stall));

  integer epoch = 0;                          // the contents of the memory change with it
  function [7:0] byte_at;
    input integer place;
    begin
      byte_at = (place * 131 + (place >> 8) * 7 + 5 + epoch * 29) & 255;
    end
  endfunction

  integer i, reads, other, fails = 0, since_taken, waited, stalled = 0, seed = 81;
  reg rom, done, took;
  reg [23:0] asked;
  reg [7:0] want;
  // the copy of the buffer
  reg [7:0] kept = 8'h00;
  reg [18:0] kept_place [0:7];
  reg [22:0] place;
  reg found;
  integer hits = 0, misses = 0;

  task check;
    input ok;
    input [255:0] what;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: %0s, read %0d of $%06h, at %0t", what, reads, asked, $time);
      end
    end
  endtask

  initial begin
    #1 for (i = 0; i < 65536; i = i + 1) u_mem.mem[i] = byte_at(i);
    repeat (4) @(negedge clk);
    rst = 1'b0;
    reads = 0; other = 0;
    asked = 24'h008000;
    while (reads < 40000) begin
      latency = 3 + {$random(seed)} % 5;
      if (reads % 700 == 699) begin                // a reset: the computer changes the memory
        rst = 1'b1;
        epoch = epoch + 1;
        for (i = 0; i < 65536; i = i + 1) u_mem.mem[i] = byte_at(i);
        @(negedge clk); @(negedge clk);
        rst = 1'b0;
        kept = 8'h00;
      end
      if (reads % 100 == 0) begin
        fast = $random(seed);
        mapper = {$random(seed)} % 3;
        // 32 KB to 8 MB; the memory of the bench holds 64 KB and repeats
        rom_mask = (23'h8000 << ({$random(seed)} % 9)) - 1;
        if (kept != 8'h00) begin                   // the size or mapper changes only in a reset
          rst = 1'b1; @(negedge clk); rst = 1'b0; kept = 8'h00;
        end
      end
      // most reads stay near the one before, as the code of a program
      if ({$random(seed)} % 10 < 7) asked = asked + ({$random(seed)} % 12) - 4;
      else begin
        asked = $random(seed);
        if ({$random(seed)} % 4 != 0) asked[15] = 1'b1;
        if ({$random(seed)} % 16 == 0) asked[23:16] = {7'b0111111, asked[16]};   // work RAM
      end
      rom = (asked[23:17] != 7'b0111111) && ((mapper == 2'd0) ? asked[15] : (asked[22] || asked[15]));
      place = ((mapper == 2'd0) ? {1'b0, asked[22:16], asked[14:0]}
                                : {(mapper == 2'd2) ? !asked[23] : 1'b0, asked[21:0]}) & rom_mask;
      want = byte_at(place & 23'h00FFFF);
      found = fast && kept[place[3:1]] && (kept_place[place[3:1]] == place[22:4]);
      stall = ({$random(seed)} % 3 == 0);
      addr = asked; rd = 1'b1;
      took = 1'b0; since_taken = 0; done = 1'b0; waited = 0;
      // the clk of the strobe
      #1 check(mp_req === (rom && !fast) && pending === 1'b0 && valid === 1'b0, "the clk of the strobe");
      if (mp_req && mp_rdy) took = 1'b1;
      @(negedge clk);
      rd = 1'b0;
      if (!rom) begin
        other = other + 1;
        repeat (3) begin
          #1 check(pending === 1'b0 && valid === 1'b0 && mp_req === 1'b0, "no request outside the ROM");
          @(negedge clk);
        end
      end else if (found) begin
        reads = reads + 1;
        hits = hits + 1;
        addr = $random(seed);
        #1 check(valid === 1'b1 && pending === 1'b0 && mp_req === 1'b0, "a word of the buffer in the next clk");
        check(rdata === want, "the byte of the buffer");
        @(negedge clk);
        #1 check(pending === 1'b0 && valid === 1'b0, "nothing after a word of the buffer");
      end else begin
        reads = reads + 1;
        if (fast) begin
          misses = misses + 1;
          kept[place[3:1]] = 1'b1;
          kept_place[place[3:1]] = place[22:4];
        end
        while (!done && waited < 200) begin
          addr = $random(seed);
          stall = ({$random(seed)} % 3 == 0);
          if (took) since_taken = since_taken + 1;
          #1;
          check(pending === 1'b1, "pending while the processor waits");
          if (!took) begin
            check(mp_req === 1'b1, "the request holds until the memory takes it");
            check(mp_addr === {3'd0, place[22:1]}, "the word address of the request");
            stalled = stalled + 1;
            if (mp_req && mp_rdy) took = 1'b1;
          end else check(mp_req === 1'b0, "one request for each read");
          if (valid === 1'b1) begin
            done = 1'b1;
            check(took && since_taken == latency, "the clk of the answer");
            check(rdata === want, "the byte");
          end else check(rdata === 8'h00, "no byte without valid");
          waited = waited + 1;
          @(negedge clk);
        end
        check(done, "an answer");
        #1 check(pending === 1'b0 && valid === 1'b0, "nothing after the answer");
      end
    end
    check(stalled > 1000 && other > 1000, "requests that waited, and reads outside the ROM");
    check(hits > 1000 && misses > 1000, "reads that the buffer holds, and reads that it misses");

    // Prefetch test: sequential word after a miss is prefetched in the background
    rst = 1'b1; @(negedge clk); rst = 1'b0;
    fast = 1'b1; pf = 1'b1; mapper = 2'd0; rom_mask = 23'h00FFFF; latency = 3'd3; stall = 1'b0;
    addr = 24'h008010; rd = 1'b1; @(negedge clk); rd = 1'b0;
    waited = 0;
    while (valid !== 1'b1 && waited < 50) begin @(negedge clk); waited = waited + 1; end
    check(valid === 1'b1, "prefetch base read valid");
    repeat (15) @(negedge clk);
    addr = 24'h008012; rd = 1'b1; @(negedge clk); rd = 1'b0;
    #1 check(valid === 1'b1 && pending === 1'b0 && rdata === byte_at(22'h000012), "prefetch hit in 1 clk");
    pf = 1'b0;
    if (fails != 0) begin
      $display("cartridge port test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("cartridge port test: PASS, %0d reads of the ROM (%0d from the buffer, %0d misses), %0d clocks of waiting requests, %0d other reads",
             reads, hits, misses, stalled, other);
    $finish;
  end
endmodule
