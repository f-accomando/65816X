// tb_cart.v - the cartridge behind the memory port: rtl/cart_map.v and rtl/mp_bram.v together. The
// bench reads 20,000 random addresses, one at a time, as the 5A22 does: a strobe, then it waits. The
// address bus takes other values while it waits. The memory takes requests at random, and changes
// its latency between reads. Checks: a read of the ROM keeps "pending" at 1 from the next clk until
// the clk of "valid", gives one "valid", "latency" clks after the clk in which the memory took the
// request, and the byte of the address. Other addresses ask nothing.
`timescale 1ns/1ps
module tb_cart;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg rst = 1'b1, rd = 1'b0, stall = 1'b0;
  reg [23:0] addr = 24'd0;
  reg [2:0] latency = 3'd4;
  reg [21:0] rom_mask = 22'h00FFFF;
  wire [7:0] rdata;
  wire valid, pending, mp_req, mp_rdy, mp_rvalid;
  wire [24:0] mp_addr;
  wire [15:0] mp_rdata;
  cart_map u_cart (.clk(clk), .rst(rst), .addr(addr), .rd(rd), .rom_mask(rom_mask), .rdata(rdata), .valid(valid),
                   .pending(pending), .mp_req(mp_req), .mp_addr(mp_addr), .mp_rdy(mp_rdy),
                   .mp_rvalid(mp_rvalid), .mp_rdata(mp_rdata));
  mp_bram u_mem (.clk(clk), .rst(rst), .mp_req(mp_req), .mp_addr(mp_addr), .mp_rdy(mp_rdy),
                 .mp_rvalid(mp_rvalid), .mp_rdata(mp_rdata), .latency(latency), .stall(stall));

  function [7:0] byte_at;
    input integer place;
    begin
      byte_at = (place * 131 + (place >> 8) * 7 + 5) & 255;
    end
  endfunction

  integer i, reads, other, fails = 0, since_taken, waited, stalled = 0, seed = 81;
  reg rom, done, took;
  reg [23:0] asked;
  reg [7:0] want;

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
    while (reads < 20000) begin
      latency = 3 + {$random(seed)} % 5;
      asked = $random(seed);
      if ({$random(seed)} % 4 != 0) asked[15] = 1'b1;
      if ({$random(seed)} % 16 == 0) asked[23:16] = {7'b0111111, asked[16]};   // work RAM
      rom = asked[15] && (asked[23:17] != 7'b0111111);
      // 32 KB to 4 MB; the memory of the bench holds 64 KB and repeats
      rom_mask = (22'h8000 << ({$random(seed)} % 8)) - 1;
      want = byte_at({asked[22:16], asked[14:0]} & rom_mask & 22'h00FFFF);
      stall = ({$random(seed)} % 3 == 0);
      addr = asked; rd = 1'b1;
      took = 1'b0; since_taken = 0; done = 1'b0; waited = 0;
      // the clk of the strobe
      #1 check(mp_req === rom && pending === 1'b0 && valid === 1'b0, "the clk of the strobe");
      if (mp_req && mp_rdy) took = 1'b1;
      @(negedge clk);
      rd = 1'b0;
      if (!rom) begin
        other = other + 1;
        repeat (3) begin
          #1 check(pending === 1'b0 && valid === 1'b0 && mp_req === 1'b0, "no request outside the ROM");
          @(negedge clk);
        end
      end else begin
        reads = reads + 1;
        while (!done && waited < 200) begin
          addr = $random(seed);
          stall = ({$random(seed)} % 3 == 0);
          if (took) since_taken = since_taken + 1;
          #1;
          check(pending === 1'b1, "pending while the processor waits");
          if (!took) begin
            check(mp_req === 1'b1, "the request holds until the memory takes it");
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
    if (fails != 0) begin
      $display("cartridge port test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("cartridge port test: PASS, %0d reads of the ROM, %0d clocks of waiting requests, %0d other reads",
             reads, stalled, other);
    $finish;
  end
endmodule
