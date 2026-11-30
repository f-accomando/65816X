// tb_bus_speed.v - the lengths of the cycles of rtl/s5a22_bus.v. The bench takes the place of the
// core: it holds an address and runs the cycle as c816_seq does (phase 0, then phase 1 while
// bus_wait is 1). It tries each bank, the limits of each region, each kind of cycle, both values of
// memsel, and three patterns of mce: always, each second clk, and random. halt is random before a
// cycle and inside it.
// Each cycle gives a line of the log: address, vda, vpa, memsel, and the master clocks from the
// first clk of the cycle to its last one. sim/snes_speed.py checks the log. The bench itself checks
// that the last clk of a cycle holds a pulse of mce.
// Usage: vvp tb_bus_speed.vvp +log=<file>
`timescale 1ns/1ns
module tb_bus_speed;
  reg clk = 1'b0;
  reg rst = 1'b1;
  reg mce = 1'b0, halt = 1'b1, vda = 1'b0, vpa = 1'b0, memsel = 1'b0;
  reg [23:0] addr = 24'd0;
  wire bus_wait;

  s5a22_bus dut (.clk(clk), .rst(rst), .mce(mce), .halt(halt), .addr(addr), .vda(vda), .vpa(vpa),
                 .memsel(memsel), .bus_wait(bus_wait));

  always #5 clk = ~clk;

  integer log, bank, place, kind, select, pattern, clocks, pulses, fails, cycles, wait_clocks, seed;
  reg [15:0] places [0:15];
  reg [1023:0] name;

  // the value of mce for the next clk
  reg half = 1'b0;
  task next_mce;
    begin
      half = ~half;
      if (pattern == 0) mce = 1'b1;
      else if (pattern == 1) mce = half;
      else mce = ($unsigned($random(seed)) % 8) < 7;
    end
  endtask

  task cycle;
    integer k, idle;
    reg done;
    begin
      // some clocks with halt: the cycle must not start
      idle = $unsigned($random(seed)) % 3;
      for (k = 0; k < idle; k = k + 1) begin
        @(negedge clk);
        halt = 1'b1;
        next_mce;
      end
      // phase 0
      @(negedge clk);
      halt = 1'b0;
      next_mce;
      pulses = mce;
      clocks = 1;
      done = 1'b0;
      // phase 1; halt does not act any more
      while (!done) begin
        @(negedge clk);
        halt = $random(seed);
        next_mce;
        pulses = pulses + mce;
        clocks = clocks + 1;
        #1;
        if (bus_wait !== 1'b0 && bus_wait !== 1'b1) begin
          $display("FAIL: bus_wait unknown");
          $fatal(1);
        end
        done = !bus_wait;
        if (clocks > 200) begin
          $display("FAIL: no end of the cycle at %h", addr);
          $fatal(1);
        end
      end
      if (mce !== 1'b1) begin
        fails = fails + 1;
        if (fails < 10) $display("FAIL: the cycle at %h ends without a pulse of mce", addr);
      end
      $fdisplay(log, "%h %0d %0d %0d %0d", addr, vda, vpa, memsel, pulses);
      cycles = cycles + 1;
    end
  endtask

  initial begin
    if (!$value$plusargs("log=%s", name)) begin
      $display("missing +log=");
      $fatal(1);
    end
    log = $fopen(name, "w");
    if (log == 0) $fatal(1);
    places[0] = 16'h0000;  places[1] = 16'h1FFF;  places[2] = 16'h2000;  places[3] = 16'h2100;
    places[4] = 16'h3FFF;  places[5] = 16'h4000;  places[6] = 16'h4016;  places[7] = 16'h41FF;
    places[8] = 16'h4200;  places[9] = 16'h5FFF;  places[10] = 16'h6000; places[11] = 16'h7FFF;
    places[12] = 16'h8000; places[13] = 16'hFFFF; places[14] = 16'hC000; places[15] = 16'h0100;
    fails = 0;
    cycles = 0;
    seed = 420;
    repeat (2) @(posedge clk);
    @(negedge clk) rst = 1'b0;
    // a change of the inputs, so that the combinational logic of the unit starts to follow them
    addr = 24'hFFFFFF;
    vda = 1'b1;
    for (pattern = 0; pattern < 3; pattern = pattern + 1)
      for (bank = 0; bank < 256; bank = bank + 1)
        for (place = 0; place < 16; place = place + 1)
          for (kind = 0; kind < 4; kind = kind + 1)
            for (select = 0; select < 2; select = select + 1) begin
              // the address of the cycle holds from the clk before its phase 0
              @(negedge clk);
              halt = 1'b1;
              next_mce;
              addr = {bank[7:0], places[place]};
              vda = kind[0];
              vpa = kind[1];
              memsel = select[0];
              cycle;
            end
    $fclose(log);
    $display("bus unit: %0d cycles, %0d without a pulse at the end", cycles, fails);
    if (fails != 0) $fatal(1);
    $finish;
  end
endmodule
