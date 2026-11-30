// tb_sdram_model.v - directed sequences for the model of the SDRAM (tb/sdram_model.v). Each good
// sequence must give no error and the expected data. Each wrong sequence breaks one rule, and must
// give one error with the code of that rule. The clock is 100 MHz, so that each time can be broken.
`timescale 1ns/1ps
module tb_sdram_model;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg cke = 1'b1, cs_n = 1'b0, ras_n = 1'b1, cas_n = 1'b1, we_n = 1'b1;
  reg [1:0] ba = 2'd0, dqm = 2'd0;
  reg [12:0] a = 13'd0;
  reg oe = 1'b0;
  reg [15:0] out = 16'd0;
  wire [15:0] dq;
  assign dq = oe ? out : 16'bz;
  // TRC above TRAS + TRP, so that it can be broken alone; a short TREF
  sdram_model #(.TRC(90.0), .TREF(1000000.0), .PAGES(8)) chip (
    .clk(clk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n), .ba(ba), .a(a),
    .dqm(dqm), .dq(dq));

  localparam NOP = 3'b111, ACT = 3'b011, RD = 3'b101, WR = 3'b100, PRE = 3'b010, REF = 3'b001,
             LMR = 3'b000;
  integer fails = 0, checks = 0, i;
  reg [15:0] got;

  // one command at the next rising edge; the lines return to NOP after it. Each task starts and
  // ends at a falling edge
  task command;
    input [2:0] c;
    input [1:0] bank;
    input [12:0] address;
    begin
      {ras_n, cas_n, we_n} = c; ba = bank; a = address;
      @(negedge clk);
      {ras_n, cas_n, we_n} = NOP; oe = 1'b0; dqm = 2'd0;
    end
  endtask
  // wait so that the next command comes "n" edges after the one before (n >= 1)
  task gap;
    input integer n;
    begin
      repeat (n - 1) @(negedge clk);
    end
  endtask
  task write;
    input [1:0] bank;
    input [12:0] address;
    input [15:0] value;
    input [1:0] mask;
    begin
      {ras_n, cas_n, we_n} = WR; ba = bank; a = address; out = value; oe = 1'b1; dqm = mask;
      @(negedge clk);
      {ras_n, cas_n, we_n} = NOP; oe = 1'b0; dqm = 2'd0;
    end
  endtask
  // a READ, and the word that the controller samples "cas" edges later
  task read;
    input [1:0] bank;
    input [12:0] address;
    input integer cas;
    begin
      command(RD, bank, address);
      repeat (cas) @(posedge clk);
      got = dq;
      @(negedge clk);
    end
  endtask

  task start;
    input [12:0] mode;
    begin
      @(negedge clk) chip.power_on;
      repeat (10010) @(negedge clk);           // 100 us
      command(PRE, 0, 13'h0400); gap(3);
      command(REF, 0, 0); gap(8);
      command(REF, 0, 0); gap(8);
      command(LMR, 0, mode); gap(3);
    end
  endtask

  task expect_code;
    input integer code;
    input [319:0] what;
    begin
      repeat (4) @(negedge clk);
      checks = checks + 1;
      if (code == 0 ? (chip.errors != 0) : (chip.errors != 1 || chip.code != code)) begin
        fails = fails + 1;
        $display("FAIL: %0s: %0d errors, last rule %0d; expected rule %0d", what, chip.errors, chip.code,
                 code);
      end
    end
  endtask
  task expect_word;
    input [15:0] want;
    input [319:0] what;
    begin
      checks = checks + 1;
      if (got !== want) begin
        fails = fails + 1;
        $display("FAIL: %0s: %h, expected %h", what, got, want);
      end
    end
  endtask

  localparam [12:0] CL2 = 13'h020, CL3 = 13'h030, AP = 13'h400;

  initial begin
    // ---- good sequences
    start(CL2);
    command(ACT, 1, 5); gap(2);
    write(1, 3, 16'h1234, 2'b00); gap(3);
    write(1, 4, 16'h5678, 2'b00); gap(3);
    write(1, 3, 16'hAB56, 2'b10); gap(3);        // the low byte only
    read(1, 3, 2); expect_word(16'h1256, "a write with a mask");
    gap(3);
    read(1, AP | 13'd4, 2); expect_word(16'h5678, "a read with auto precharge");
    gap(8);
    command(ACT, 1, 5); gap(2);
    write(1, AP | 13'd511, 16'hC001, 2'b00); gap(9);
    command(ACT, 1, 5); gap(2);
    read(1, 511, 2); expect_word(16'hC001, "the last column");
    // two reads in two clocks: one word in each clock
    gap(2);
    {ras_n, cas_n, we_n} = RD; ba = 1; a = 3;
    @(negedge clk); a = 4;
    @(negedge clk); {ras_n, cas_n, we_n} = NOP;
    @(posedge clk); got = dq; expect_word(16'h1256, "the first of two reads");
    @(posedge clk); got = dq; expect_word(16'h5678, "the second of two reads");
    gap(4);
    command(PRE, 0, AP); gap(3);
    command(REF, 0, 0); gap(8);
    command(ACT, 0, 5); gap(2);                  // the same row of another bank holds other data
    read(0, 3, 2);
    checks = checks + 1;
    if (got !== 16'hxxxx) begin fails = fails + 1; $display("FAIL: data of another bank: %h", got); end
    gap(8);
    command(ACT, 2, 7); gap(2);                  // data is not valid before TAC
    write(2, 0, 16'h9999, 2'b00); gap(3);
    command(RD, 2, 0);
    @(posedge clk); #5 got = dq;
    checks = checks + 1;
    if (got !== 16'hzzzz) begin fails = fails + 1; $display("FAIL: the bus is driven before TAC: %h", got); end
    @(negedge clk);
    expect_code(0, "the good sequences");

    start(CL3);
    command(ACT, 3, 13'h1FFF); gap(2);
    write(3, 9, 16'hBEEF, 2'b00); gap(3);
    read(3, 9, 3); expect_word(16'hBEEF, "CAS latency 3");
    expect_code(0, "CAS latency 3");

    // ---- one rule broken in each sequence
    @(negedge clk) chip.power_on;
    repeat (100) @(negedge clk);
    command(PRE, 0, AP);
    expect_code(chip.E_START, "a command before 100 us");

    @(negedge clk) chip.power_on;
    repeat (10010) @(negedge clk);
    command(ACT, 0, 0);
    expect_code(chip.E_NOT_READY, "ACTIVE before the mode register");

    start(CL2);
    command(ACT, 0, 0); gap(1);
    command(RD, 0, 0);
    expect_code(chip.E_TRCD, "READ one clock after ACTIVE");

    start(CL2);
    command(ACT, 0, 0); gap(10);
    command(ACT, 0, 1);
    expect_code(chip.E_OPEN, "ACTIVE of an open bank");

    start(CL2);
    command(RD, 2, 0);
    expect_code(chip.E_CLOSED, "READ of a closed bank");

    start(CL2);
    command(ACT, 0, 0); gap(10);
    command(PRE, 0, 0); gap(1);
    command(ACT, 0, 1);
    expect_code(chip.E_TRP, "ACTIVE one clock after PRECHARGE");

    start(CL2);
    command(ACT, 0, 0); gap(3);
    command(PRE, 0, 0);
    expect_code(chip.E_TRAS, "PRECHARGE too soon");

    start(CL2);
    command(ACT, 0, 0); gap(5);
    command(PRE, 0, 0); gap(2);
    command(ACT, 0, 1);
    expect_code(chip.E_TRC, "two ACTIVE of one bank too close");

    start(CL2);
    command(REF, 0, 0); gap(3);
    command(ACT, 0, 0);
    expect_code(chip.E_TRFC, "a command during a refresh");

    start(CL2);
    command(ACT, 0, 0); gap(10);
    command(REF, 0, 0);
    expect_code(chip.E_BUSY_BANK, "a refresh with an open bank");

    start(13'h022);                              // a burst of 4
    expect_code(chip.E_MODE, "a mode that the model does not hold");

    @(negedge clk) chip.power_on;
    repeat (10010) @(negedge clk);
    command(PRE, 0, AP); gap(3);
    command(REF, 0, 0); gap(8);
    command(REF, 0, 0); gap(8);
    command(LMR, 0, CL2); gap(1);
    command(ACT, 0, 0);
    expect_code(chip.E_TMRD, "a command one clock after the mode register");

    start(CL2);
    command(ACT, 0, 0); gap(2);
    command(WR, 0, 0);                           // nothing drives the data
    expect_code(chip.E_DATA, "a write of unknown data");

    start(CL2);
    command(ACT, 0, 0); gap(10);
    write(0, AP, 16'h0001, 2'b00); gap(3);       // the precharge begins 2 clocks later
    command(ACT, 0, 0);
    expect_code(chip.E_TRP, "ACTIVE 3 clocks after a write with auto precharge");

    start(CL2);
    command(ACT, 0, 0); gap(10);
    command(RD, 0, AP); gap(2);                  // the precharge begins 1 clock later
    command(ACT, 0, 0);
    expect_code(chip.E_TRP, "ACTIVE 2 clocks after a read with auto precharge");

    start(CL2);
    @(negedge clk) cke = 1'b0;
    @(negedge clk) cke = 1'b1;
    expect_code(chip.E_CKE, "a clock without cke");

    // 8191 refreshes: the last row keeps its time of the start
    start(CL2);
    for (i = 0; i < 8189; i = i + 1) begin       // the start gave 2
      command(REF, 0, 0); gap(7);
    end
    while ($realtime - chip.power <= 1000100.0) @(negedge clk);
    @(negedge clk);
    command(ACT, 0, 100); gap(10);
    command(PRE, 0, AP); gap(10);
    expect_code(0, "a row with a refresh in time");
    command(ACT, 0, 8191);
    expect_code(chip.E_REFRESH, "a row without a refresh in time");

    start(CL2);
    while ($realtime - chip.power <= 1000100.0) @(negedge clk);
    @(negedge clk) chip.check_refresh;
    checks = checks + 1;
    if (chip.errors == 0 || chip.code != chip.E_REFRESH) begin
      fails = fails + 1;
      $display("FAIL: the check at the end finds no row without refresh");
    end

    if (fails != 0) begin
      $display("SDRAM model test: FAIL (%0d of %0d)", fails, checks);
      $fatal(1);
    end
    $display("SDRAM model test: PASS, %0d checks", checks);
    $finish;
  end
endmodule
