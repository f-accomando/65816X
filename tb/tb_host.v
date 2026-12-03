// tb_host.v - the port of the computer (rtl/host_port.v) with the arbiter, the controller, and the
// model of the SDRAM. The bench is the computer: it sends bytes on the serial line and takes the
// answers. It checks each command, blocks of random bytes at random addresses against a copy and
// against the chip, the refusals while the system runs, a command that stops half way, and a start
// with the boot ROM that the computer takes over.
// The line runs at 8 clocks a bit here (25 on the board), and each edge that the computer sends
// comes up to 2 clocks early or late, as with a clock that is not exact.
`timescale 1ns/1ps
module tb_host;
  localparam BIT = 8;                          // clocks of a bit
  reg clk = 1'b0;
  always #20 clk = ~clk;                       // 25 MHz
  reg rst = 1'b1, line = 1'b1;
  reg autoboot = 1'b0;
  wire back, run, boot, req, we, rdy, rvalid, ready;
  wire [22:0] rom_mask;
  wire [1:0] mapper;
  wire [24:0] addr;
  wire [1:0] be;
  wire [15:0] wdata, rdata;
  host_port dut (.clk(clk), .rst(rst), .divider(BIT[7:0]), .line_in(line), .line_out(back), .test(3'b011),
                 .autoboot(autoboot), .run(run), .boot(boot), .rom_mask(rom_mask), .mapper(mapper), .req(req), .we(we), .addr(addr), .be(be), .wdata(wdata),
                 .rdy(rdy), .rvalid(rvalid), .rdata(rdata));

  wire mp_req, mp_we, mp_rdy, mp_wnext, mp_rvalid;
  wire [24:0] mp_addr;
  wire [3:0] mp_len;
  wire [1:0] mp_be;
  wire [15:0] mp_wdata;
  mp_arb u_arb (.clk(clk), .rst(rst), .only_cpu(run), .c0_req(1'b0), .c0_addr(25'd0), .c0_rdy(),
                .c0_rvalid(), .c1_req(req), .c1_we(we), .c1_addr(addr), .c1_len(4'd0), .c1_be(be),
                .c1_wdata(wdata), .c1_rdy(rdy), .c1_wnext(), .c1_rvalid(rvalid), .c2_req(1'b0),
                .c2_we(1'b0), .c2_addr(25'd0), .c2_len(4'd0), .c2_be(2'b00), .c2_wdata(16'd0), .c2_rdy(),
                .c2_wnext(), .c2_rvalid(), .c3_req(1'b0), .c3_addr(25'd0), .c3_len(4'd0), .c3_rdy(), .c3_rvalid(),
                .c4_req(1'b0), .c4_we(1'b0), .c4_addr(25'd0), .c4_len(4'd0), .c4_be(2'b00), .c4_wdata(16'd0),
                .c4_rdy(), .c4_wnext(), .c4_rvalid(), .mp_req(mp_req), .mp_we(mp_we), .mp_addr(mp_addr),
                .mp_len(mp_len), .mp_be(mp_be), .mp_wdata(mp_wdata), .mp_rdy(mp_rdy), .mp_wnext(mp_wnext),
                .mp_rvalid(mp_rvalid));
  wire cke, csn, rasn, casn, wen, oe;
  wire [1:0] ba, dqm;
  wire [12:0] a;
  wire [15:0] dq_o, dq;
  assign dq = oe ? dq_o : 16'bz;
  sdram_ctrl u_ctrl (.clk(clk), .rst(rst), .col10(1'b0), .windowed(1'b0), .window(1'b0), .started(ready),
                     .mp_req(mp_req), .mp_rdy(mp_rdy), .mp_we(mp_we), .mp_addr(mp_addr), .mp_len(mp_len),
                     .mp_be(mp_be), .mp_wdata(mp_wdata), .mp_wnext(mp_wnext), .mp_rvalid(mp_rvalid),
                     .mp_rdata(rdata), .sd_cke(cke), .sd_csn(csn), .sd_rasn(rasn), .sd_casn(casn),
                     .sd_wen(wen), .sd_ba(ba), .sd_a(a), .sd_dqm(dqm), .sd_dq_o(dq_o), .sd_dq_oe(oe),
                     .sd_dq_i(dq));
  sdram_model #(.PAGES(64)) chip (.clk(~clk), .cke(cke), .cs_n(csn), .ras_n(rasn), .cas_n(casn),
                                  .we_n(wen), .ba(ba), .a(a), .dqm(dqm), .dq(dq));

  // ---- the computer: its sender, and a receiver that keeps the bytes in a queue
  task put;
    input [7:0] value;
    integer k, early, late;                    // how far the two edges of a bit are from their place
    reg [9:0] frame;                           // the start bit, the byte, the stop bit
    begin
      frame = {1'b1, value, 1'b0};
      early = 0;
      for (k = 0; k < 10; k = k + 1) begin
        late = (k == 9) ? 0 : ({$random(seed)} % 5) - 2;
        line = frame[k];
        repeat (BIT + late - early) @(posedge clk);
        early = late;
      end
      repeat ({$random(seed)} % 3) @(posedge clk);
    end
  endtask
  reg [7:0] queue [0:1023];
  integer taken = 0, used = 0, j;
  reg [7:0] shift;
  initial forever begin
    @(negedge back);
    if (!rst) begin
      repeat (BIT + BIT / 2) @(posedge clk);
      for (j = 0; j < 8; j = j + 1) begin
        shift[j] = back;
        repeat (BIT) @(posedge clk);
      end
      check(back === 1'b1, "a stop bit", taken);
      queue[taken % 1024] = shift;
      taken = taken + 1;
    end
  end

  integer fails = 0, seed = 7, i, n, k, blocks = 0, waited;
  reg [7:0] copy [0:65535];
  reg [23:0] at;
  task check;
    input ok;
    input [255:0] what;
    input integer value;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: %0s (%0d) at %0t", what, value, $time);
      end
    end
  endtask
  task answer;
    input [7:0] want;
    input [255:0] what;
    begin
      waited = 0;
      while (taken == used && waited < 5000) begin @(posedge clk); waited = waited + 1; end
      check(taken > used, what, waited);
      if (taken > used) begin
        check(queue[used % 1024] === want, what, queue[used % 1024]);
        used = used + 1;
      end
    end
  endtask
  task block_head;
    input [7:0] command;
    input [23:0] where;
    input integer count;
    begin
      put(command); put(where[23:16]); put(where[15:8]); put(where[7:0]); put(count - 1);
    end
  endtask
  function [15:0] chip_word;
    input [24:0] place;
    integer key;
    begin
      key = ((place >> 9) & 3) * 8192 + ((place >> 11) & 8191);
      chip_word = (chip.page_of[key] < 0) ? 16'hxxxx : chip.store[chip.page_of[key] * 512 + (place & 511)];
    end
  endfunction

  initial begin
    for (i = 0; i < 65536; i = i + 1) copy[i] = 8'hxx;
    repeat (10) @(posedge clk);
    rst = 1'b0;
    while (ready !== 1'b1) @(posedge clk);
    check(run === 1'b0 && boot === 1'b0 && rom_mask === 23'h00FFFF && mapper === 2'd0, "the state after reset", rom_mask);
    put("I"); answer("K", "I"); answer({4'h0, 1'b0, 3'b011}, "the status"); answer(8'd1, "the version");
    put("x"); answer("?", "an unknown command");
    for (i = 0; i < 9; i = i + 1) begin
      put("M"); put(i | 8'h20); answer("K", "M");
      check(rom_mask === ((23'h8000 << i) - 1) && mapper === 2'd2, "the mask of a ROM size", rom_mask);
    end
    put("M"); put(8'd1); answer("K", "M");
    // random blocks: write, then read back
    for (blocks = 0; blocks < 40; blocks = blocks + 1) begin
      n = (blocks == 0) ? 256 : (blocks == 1) ? 1 : 1 + {$random(seed)} % 40;
      at = {$random(seed)} % (65536 - 256);
      block_head("W", at, n);
      for (k = 0; k < n; k = k + 1) begin
        copy[at + k] = $random(seed);
        put(copy[at + k]);
      end
      answer("K", "the end of a write");
      block_head("R", at, n);
      for (k = 0; k < n; k = k + 1) answer(copy[at + k], "a byte read back");
    end
    // the chip holds the bytes, the even one low
    for (i = 0; i < 65536; i = i + 2) begin
      if (^copy[i] !== 1'bx) check((chip_word(i >> 1) & 16'h00FF) === {8'h00, copy[i]}, "an even byte in the chip", i);
      if (^copy[i + 1] !== 1'bx) check((chip_word(i >> 1) >> 8) === {8'h00, copy[i + 1]}, "an odd byte in the chip", i + 1);
    end
    // the system runs: no access
    put("G"); answer("K", "G"); check(run === 1'b1, "the system runs", run);
    put("I"); answer("K", "I"); answer({4'h0, 1'b1, 3'b011}, "the status of a running system"); answer(8'd1, "the version");
    block_head("W", 24'h000100, 3); put(8'h11); put(8'h22); put(8'h33); answer("E", "a write while the system runs");
    block_head("R", 24'h000100, 3); answer("E", "a read while the system runs");
    put("S"); answer("K", "S"); check(run === 1'b0, "the system stops", run);
    // a command that stops half way ends by itself
    put("W"); put(8'h00); put(8'h00);
    repeat (9000000) @(posedge clk);
    put("I"); answer("K", "a command after a broken one"); answer({4'h0, 1'b0, 3'b011}, "the status"); answer(8'd1, "the version");
    // a start with the boot ROM: the system runs at once, and the computer takes it over
    autoboot = 1'b1;
    rst = 1'b1;
    repeat (10) @(posedge clk);
    rst = 1'b0;
    while (ready !== 1'b1) @(posedge clk);
    check(run === 1'b1 && boot === 1'b1, "the system starts with the boot ROM", {run, boot});
    put("I"); answer("K", "I"); answer({4'h0, 1'b1, 3'b011}, "the status of a start"); answer(8'd1, "the version");
    block_head("W", 24'h000200, 1); put(8'h5A); answer("E", "a write during a start");
    check(boot === 1'b1, "a refused command keeps the boot ROM", boot);
    put("S"); answer("K", "S"); check(run === 1'b0 && boot === 1'b0, "the computer stops the start", {run, boot});
    block_head("W", 24'h000200, 1); put(8'hA7); answer("K", "a write after the stop");
    block_head("R", 24'h000200, 1); answer(8'hA7, "the byte after the stop");
    put("G"); answer("K", "G"); check(run === 1'b1 && boot === 1'b0, "no boot ROM after 'G'", {run, boot});
    // 'G' alone also ends the boot ROM
    rst = 1'b1;
    repeat (10) @(posedge clk);
    rst = 1'b0;
    while (ready !== 1'b1) @(posedge clk);
    put("G"); answer("K", "G"); check(run === 1'b1 && boot === 1'b0, "'G' during a start", {run, boot});
    repeat (2000) @(posedge clk);
    check(taken == used, "no byte more than asked", taken - used);
    chip.check_refresh;
    check(chip.errors == 0, "the rules of the chip", chip.code);
    if (fails != 0) begin
      $display("host port test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("host port test: PASS, %0d blocks written and read back, %0d bytes from the board", blocks, taken);
    $finish;
  end
endmodule
