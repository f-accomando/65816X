// tb_bist.v - the memory test of the board (rtl/sdram_bist.v) with the arbiter, the controller, and
// the model of the chip, on short ranges. Three memories run side by side: a good chip of 32 MB, a
// good chip of 64 MB, and a chip of 32 MB in which the bench changes a bit between the write and
// the read. The test must end, tell the size, pass the good chips, and fail the changed one. The
// words that it leaves in a good chip are the inverted values of their addresses.
`timescale 1ns/1ps
module tb_bist;
  reg clk = 1'b0;
  always #20 clk = ~clk;                       // 25 MHz
  reg rst = 1'b1;
  localparam [24:0] LAST = 25'd4095;

  wire [2:0] done, pass, wide;

  bist_case #(.COLS(9)) half (.clk(clk), .rst(rst), .last(LAST), .done(done[0]), .pass(pass[0]),
                               .wide(wide[0]));
  bist_case #(.COLS(10)) full (.clk(clk), .rst(rst), .last(LAST), .done(done[1]), .pass(pass[1]),
                                .wide(wide[1]));
  bist_case #(.COLS(9)) broken (.clk(clk), .rst(rst), .last(LAST), .done(done[2]), .pass(pass[2]),
                                .wide(wide[2]));

  // one bit of word 1234 of the third chip changes when its test starts to read
  integer changed = 0;
  always @(posedge clk)
    if (!changed && broken.u_bist.checking === 1'b1) begin
      broken.chip.poke(25'd1234, broken.word_of(25'd1234) ^ 16'h0100);
      changed = 1;
    end

  integer i, fails = 0;
  task check;
    input ok;
    input [255:0] what;
    input integer value;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: %0s (%0d)", what, value);
      end
    end
  endtask

  initial begin
    repeat (10) @(posedge clk);
    rst = 1'b0;
    while (done !== 3'b111 && $time < 20000000) @(posedge clk);
    check(done === 3'b111, "the tests end", done);
    check(wide === 3'b010, "the sizes", wide);
    check(pass === 3'b011, "the good chips pass, the changed one fails", pass);
    check(changed == 1, "a bit was changed", changed);
    for (i = 0; i < 4096; i = i + 1) begin
      check(half.word_of(i) === ~(i[15:0]), "a word of the chip of 32 MB", i);
      check(full.word_of(i) === ~(i[15:0]), "a word of the chip of 64 MB", i);
    end
    check(half.chip.errors == 0 && full.chip.errors == 0 && broken.chip.errors == 0, "the rules of the chips",
          half.chip.code);
    check(half.chip.writes >= 8192 && half.chip.reads >= 8192, "each word twice", half.chip.writes);
    if (fails != 0) begin
      $display("memory test of the board: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("memory test of the board: PASS, 32 MB and 64 MB found and passed, a changed bit found");
    $finish;
  end
endmodule

// one memory: the test, the arbiter, the controller, and the chip
module bist_case #(parameter COLS = 9) (
  input clk,
  input rst,
  input [24:0] last,
  output done,
  output pass,
  output wide
);
  wire ready, col10, req, we, rdy, wnext, rvalid;
  wire [24:0] addr;
  wire [3:0] len;
  wire [1:0] be;
  wire [15:0] wdata, rdata;
  sdram_bist u_bist (.clk(clk), .rst(rst), .ready(ready), .last(last), .col10(col10), .done(done),
                     .pass(pass), .wide(wide), .req(req), .we(we), .addr(addr), .len(len), .be(be),
                     .wdata(wdata), .rdy(rdy), .wnext(wnext), .rvalid(rvalid), .rdata(rdata));
  wire mp_req, mp_we, mp_rdy, mp_wnext, mp_rvalid;
  wire [24:0] mp_addr;
  wire [3:0] mp_len;
  wire [1:0] mp_be;
  wire [15:0] mp_wdata;
  mp_arb u_arb (.clk(clk), .rst(rst), .only_cpu(1'b0), .c0_req(1'b0), .c0_addr(25'd0), .c0_rdy(),
                .c0_rvalid(), .c1_req(1'b0), .c1_we(1'b0), .c1_addr(25'd0), .c1_len(4'd0), .c1_be(2'b00),
                .c1_wdata(16'd0), .c1_rdy(), .c1_wnext(), .c1_rvalid(), .c2_req(req), .c2_we(we),
                .c2_addr(addr), .c2_len(len), .c2_be(be), .c2_wdata(wdata), .c2_rdy(rdy), .c2_wnext(wnext),
                .c2_rvalid(rvalid), .c3_req(1'b0), .c3_addr(25'd0), .c3_len(4'd0), .c3_rdy(), .c3_rvalid(),
                .c4_req(1'b0), .c4_we(1'b0), .c4_addr(25'd0), .c4_len(4'd0), .c4_be(2'b00), .c4_wdata(16'd0),
                .c4_rdy(), .c4_wnext(), .c4_rvalid(), .mp_req(mp_req), .mp_we(mp_we), .mp_addr(mp_addr), .mp_len(mp_len),
                .mp_be(mp_be), .mp_wdata(mp_wdata), .mp_rdy(mp_rdy), .mp_wnext(mp_wnext),
                .mp_rvalid(mp_rvalid));
  wire cke, csn, rasn, casn, wen, oe;
  wire [1:0] ba, dqm;
  wire [12:0] a;
  wire [15:0] dq_o, dq;
  assign dq = oe ? dq_o : 16'bz;
  sdram_ctrl u_ctrl (.clk(clk), .rst(rst), .col10(col10), .windowed(1'b0), .window(1'b0), .started(ready),
                     .mp_req(mp_req), .mp_rdy(mp_rdy), .mp_we(mp_we), .mp_addr(mp_addr), .mp_len(mp_len),
                     .mp_be(mp_be), .mp_wdata(mp_wdata), .mp_wnext(mp_wnext), .mp_rvalid(mp_rvalid),
                     .mp_rdata(rdata), .sd_cke(cke), .sd_csn(csn), .sd_rasn(rasn), .sd_casn(casn),
                     .sd_wen(wen), .sd_ba(ba), .sd_a(a), .sd_dqm(dqm), .sd_dq_o(dq_o), .sd_dq_oe(oe),
                     .sd_dq_i(dq));
  sdram_model #(.COL_BITS(COLS), .PAGES(64)) chip (.clk(~clk), .cke(cke), .cs_n(csn), .ras_n(rasn),
                                                   .cas_n(casn), .we_n(wen), .ba(ba), .a(a), .dqm(dqm),
                                                   .dq(dq));

  // a word of the chip, by its address
  function [15:0] word_of;
    input [24:0] place;
    integer k;
    begin
      k = ((place >> COLS) & 3) * 8192 + ((place >> (COLS + 2)) & 8191);
      word_of = (chip.page_of[k] < 0) ? 16'hxxxx
                : chip.store[chip.page_of[k] * (1 << COLS) + (place & ((1 << COLS) - 1))];
    end
  endfunction
endmodule
