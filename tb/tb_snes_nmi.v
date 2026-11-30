// tb_snes_nmi.v - the NMI of the system (tests/nmi_program.asm, in build/nmi.hex): the vertical
// blank of the PPU reaches the core through the 5A22 when $4200 bit 7 is 1.
// The vertical blank starts at line 225: 225 x 1364 = 306900 clocks after reset (mce = 1). The
// first handler and the two instructions after it take about 430 clocks with the SNES lengths.
// In the last part, the bench starts a vertical blank in the clk of a read of $4210.
`timescale 1ns/1ps
module tb_snes_nmi;
  reg clk = 1'b0;
  reg rst = 1'b1;
  wire [15:0] pc, a, x, y;
  wire vb, illegal;
  integer cycles = 0, fails = 0, first = 0, raced = 0;

  snes_plus_top dut (.clk(clk), .rst(rst), .mce(1'b1), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y),
                     .dbg_vblank(vb), .dbg_illegal(illegal));
  always #5 clk = ~clk;

  task check;
    input ok;
    input [255:0] what;
    input integer value;
    begin
      if (ok !== 1'b1) begin
        $display("FAIL: %0s (%0d)", what, value);
        fails = fails + 1;
      end
    end
  endtask

  // the blank that starts in the clk of a read: forced from the middle of that clk
  always @(negedge clk) begin
    if (raced == 0 && dut.u_wram.mem[17'h113] === 8'h01 && dut.bus_rd === 1'b1
        && dut.bus_addr[22] == 1'b0 && dut.bus_addr[15:0] == 16'h4210) begin
      force dut.u_cpu.vblank = 1'b1;
      raced = cycles;
    end
  end

  initial begin
    #1;                                   // after the ROM file of the cartridge is loaded
    $readmemh("build/nmi.hex", dut.u_mem.u_bram.mem);
    for (cycles = 'h101; cycles < 'h130; cycles = cycles + 1) dut.u_wram.mem[cycles] = 8'h00;
    cycles = 0;
    repeat (4) @(posedge clk);
    rst = 1'b0;
    while (cycles < 2000000 && dut.u_wram.mem[17'h101] !== 8'hA5
           && !(raced != 0 && cycles > raced + 1000)) begin
      @(posedge clk);
      cycles = cycles + 1;
      if (first == 0 && dut.u_wram.mem[17'h110] === 8'h01) first = cycles;
    end
    check(first >= 307200 && first <= 307450, "clock of the first NMI", first);
    check(dut.u_wram.mem[17'h120] === 8'h82 && dut.u_wram.mem[17'h121] === 8'h02,
          "$4210 in the handler", dut.u_wram.mem[17'h120]);
    check(dut.u_wram.mem[17'h122] === 8'h01, "handlers with the NMI off", dut.u_wram.mem[17'h122]);
    check(dut.u_wram.mem[17'h123] === 8'h02, "handlers after two enables", dut.u_wram.mem[17'h123]);
    check(dut.u_wram.mem[17'h124] === 8'h02, "$4210 after a blank", dut.u_wram.mem[17'h124]);
    check(raced != 0, "no read of $4210 for the last part", raced);
    check(dut.u_wram.mem[17'h101] === 8'hA5, "a read in the clk of the flag lost it, pc", pc);
    check(dut.u_wram.mem[17'h125] === 8'h82, "$4210 after that clk", dut.u_wram.mem[17'h125]);
    check(dut.u_wram.mem[17'h111] === 8'h02, "number of handlers", dut.u_wram.mem[17'h111]);
    check(illegal === 1'b0, "illegal opcode", illegal);
    if (fails != 0) $fatal(1);
    $display("NMI test: PASS after %0d clocks, first NMI at %0d", cycles, first);
    $finish;
  end
endmodule
