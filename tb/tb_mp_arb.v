// tb_mp_arb.v - the arbiter of the memory port (rtl/mp_arb.v) with a controller of the bench: three
// clients ask at random, and the controller takes requests at random and answers each word later.
// Checks: one client at most is ready, and the controller gets its fields; the processor goes
// through in its own clk in SNES mode (only_cpu); no other client gets the port in that mode, from
// its second clk; after a clk with a request of the processor, the processor is selected; each
// rvalid and wnext goes to the client of the access, with its data.
`timescale 1ns/1ps
module tb_mp_arb;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg rst = 1'b1, only_cpu = 1'b0;
  reg c0_req = 1'b0, c1_req = 1'b0, c2_req = 1'b0, c1_we = 1'b0, c2_we = 1'b0;
  reg [24:0] c0_addr = 25'd0, c1_addr = 25'd0, c2_addr = 25'd0;
  reg [3:0] c1_len = 4'd0, c2_len = 4'd0;
  reg [1:0] c1_be = 2'd0, c2_be = 2'd0;
  reg [15:0] c1_wdata = 16'd0, c2_wdata = 16'd0;
  wire c0_rdy, c1_rdy, c2_rdy, c0_rvalid, c1_rvalid, c2_rvalid, c1_wnext, c2_wnext;
  wire mp_req, mp_we;
  wire [24:0] mp_addr;
  wire [3:0] mp_len;
  wire [1:0] mp_be;
  wire [15:0] mp_wdata;
  reg mp_rdy = 1'b0, mp_wnext = 1'b0, mp_rvalid = 1'b0;

  mp_arb dut (
    .clk(clk), .rst(rst), .only_cpu(only_cpu), .c0_req(c0_req), .c0_addr(c0_addr), .c0_rdy(c0_rdy),
    .c0_rvalid(c0_rvalid), .c1_req(c1_req), .c1_we(c1_we), .c1_addr(c1_addr), .c1_len(c1_len),
    .c1_be(c1_be), .c1_wdata(c1_wdata), .c1_rdy(c1_rdy), .c1_wnext(c1_wnext), .c1_rvalid(c1_rvalid),
    .c2_req(c2_req), .c2_we(c2_we), .c2_addr(c2_addr), .c2_len(c2_len), .c2_be(c2_be),
    .c2_wdata(c2_wdata), .c2_rdy(c2_rdy), .c2_wnext(c2_wnext), .c2_rvalid(c2_rvalid),
    .c3_req(1'b0), .c3_addr(25'd0), .c3_len(4'd0), .c3_rdy(), .c3_rvalid(),
    .c4_req(1'b0), .c4_we(1'b0), .c4_addr(25'd0), .c4_len(4'd0), .c4_be(2'b00), .c4_wdata(16'd0),
    .c4_rdy(), .c4_wnext(), .c4_rvalid(), .mp_req(mp_req),
    .mp_we(mp_we), .mp_addr(mp_addr), .mp_len(mp_len), .mp_be(mp_be), .mp_wdata(mp_wdata),
    .mp_rdy(mp_rdy), .mp_wnext(mp_wnext), .mp_rvalid(mp_rvalid));

  integer n = 0, fails = 0, seed = 12;
  integer owner = 0, left = 0, accepted0 = 0, accepted1 = 0, accepted2 = 0, snes_through = 0;
  reg writing = 1'b0, only_before = 1'b0, cpu_before = 1'b0, taken0, taken1, taken2;

  task check;
    input ok;
    input [255:0] what;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: %0s in clk %0d (owner %0d)", what, n, owner);
      end
    end
  endtask

  initial begin
    repeat (4) @(negedge clk);
    rst = 1'b0;
    for (n = 0; n < 100000; n = n + 1) begin
      // the signals of this clk
      if (n % 500 == 0) only_cpu = $random(seed);
      if (!c0_req && ({$random(seed)} % 4 == 0)) begin c0_req = 1'b1; c0_addr = {2'd0, 23'd0} | ({$random(seed)} % 100000); end
      // in some parts client 1 asks nothing, so that client 2 gets its turn
      if (!c1_req && (n / 700) % 3 != 2 && ({$random(seed)} % 3 == 0)) begin
        c1_req = 1'b1; c1_addr = 25'h0800000 | ({$random(seed)} % 100000); c1_we = $random(seed);
        c1_len = $random(seed); c1_be = $random(seed);
      end
      if (!c2_req && ({$random(seed)} % 3 == 0)) begin
        c2_req = 1'b1; c2_addr = 25'h1000000 | ({$random(seed)} % 100000); c2_we = $random(seed);
        c2_len = $random(seed); c2_be = $random(seed);
      end
      c1_wdata = $random(seed);
      c2_wdata = $random(seed);
      // the controller: free again after the words of its access
      mp_rvalid = 1'b0; mp_wnext = 1'b0; mp_rdy = 1'b0;
      if (left > 0) begin
        if ({$random(seed)} % 2 == 0) begin
          if (writing) mp_wnext = 1'b1; else mp_rvalid = 1'b1;
        end
      end else mp_rdy = ({$random(seed)} % 3 != 0);
      #2;
      // the checks
      check(c0_rdy + c1_rdy + c2_rdy <= 1, "two clients ready");
      if (only_cpu && only_before) check(c1_rdy === 1'b0 && c2_rdy === 1'b0, "another client in SNES mode");
      if (only_cpu && only_before && c0_req && mp_rdy) begin
        check(c0_rdy === 1'b1, "the processor waits in SNES mode");
        snes_through = snes_through + 1;
      end
      if (cpu_before) check(c1_rdy === 1'b0 && c2_rdy === 1'b0, "another client after a request of the processor");
      if (c0_rdy && c0_req) check(mp_req === 1'b1 && mp_we === 1'b0 && mp_addr === c0_addr && mp_len === 4'd0,
                                  "the fields of the processor");
      if (c1_rdy && c1_req) check(mp_req === 1'b1 && mp_we === c1_we && mp_addr === c1_addr && mp_len === c1_len
                                  && mp_be === c1_be && mp_wdata === c1_wdata, "the fields of client 1");
      if (c2_rdy && c2_req) check(mp_req === 1'b1 && mp_we === c2_we && mp_addr === c2_addr && mp_len === c2_len
                                  && mp_be === c2_be && mp_wdata === c2_wdata, "the fields of client 2");
      check(c0_rvalid === (mp_rvalid && owner == 0) && c1_rvalid === (mp_rvalid && owner == 1)
            && c2_rvalid === (mp_rvalid && owner == 2), "rvalid");
      check(c1_wnext === (mp_wnext && owner == 1) && c2_wnext === (mp_wnext && owner == 2), "wnext");
      if (mp_wnext) check(mp_wdata === ((owner == 2) ? c2_wdata : c1_wdata), "the data of a write");
      taken0 = mp_req && mp_rdy && c0_rdy;
      taken1 = mp_req && mp_rdy && c1_rdy;
      taken2 = mp_req && mp_rdy && c2_rdy;
      check((mp_req && mp_rdy) === (taken0 || taken1 || taken2), "a request of no client");
      only_before = only_cpu;
      cpu_before = c0_req;
      @(negedge clk);
      // the end of the clk
      if (mp_rvalid || mp_wnext) left = left - 1;
      if (taken0) begin owner = 0; left = 1; writing = 1'b0; c0_req = 1'b0; accepted0 = accepted0 + 1; end
      if (taken1) begin
        owner = 1; writing = c1_we; left = c1_we ? c1_len : c1_len + 1; c1_req = 1'b0; accepted1 = accepted1 + 1;
      end
      if (taken2) begin
        owner = 2; writing = c2_we; left = c2_we ? c2_len : c2_len + 1; c2_req = 1'b0; accepted2 = accepted2 + 1;
      end
    end
    $display("accesses: %0d, %0d, %0d; %0d in SNES mode", accepted0, accepted1, accepted2, snes_through);
    check(accepted0 > 1000 && accepted1 > 500 && accepted2 > 500 && snes_through > 500, "accesses of each kind");
    if (fails != 0) begin
      $display("arbiter test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("arbiter test: PASS, %0d, %0d, and %0d accesses of the clients, %0d in their clk in SNES mode",
             accepted0, accepted1, accepted2, snes_through);
    $finish;
  end
endmodule
