// tb_speed.v - the two speeds of the system (tests/speed_program.asm, in build/speed.hex). The
// program counts the passes of one loop for one picture in SNES mode and in accelerated mode. The
// accelerated count must be at least 2 times the other one, and each picture keeps its length. The
// cycle lengths are checked too (+speed=<file>, tb/speed_monitor.vh).
`timescale 1ns/1ps
module tb_speed;
  reg clk = 1'b0;
  reg rst = 1'b1;
  wire [15:0] pc, a, x, y;
  wire vb, illegal;
  integer cycles = 0, fails = 0, pictures = 0, last = 0, slow, fast, i;
  reg vb_before = 1'b0;

  snes_plus_top dut (.clk(clk), .rst(rst), .mce(1'b1), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y),
                     .dbg_vblank(vb), .dbg_illegal(illegal));
  always #5 clk = ~clk;

`include "speed_monitor.vh"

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

  // the length of each picture: 262 lines of 1364 clocks; one line of each second one is 4 shorter
  always @(posedge clk) begin
    if (!rst) begin
      cycles <= cycles + 1;
      vb_before <= vb;
      if (vb && !vb_before) begin
        if (pictures > 0)
          check(cycles - last == 357368 || cycles - last == 357364, "clocks of a picture", cycles - last);
        last <= cycles;
        pictures <= pictures + 1;
      end
    end
  end

  initial begin
    #1;                                   // after the ROM file of the cartridge is loaded
    $readmemh("build/speed.hex", dut.u_rom.mem);
    for (i = 'h100; i < 'h108; i = i + 1) dut.u_wram.mem[i] = 8'h00;
    repeat (4) @(posedge clk);
    rst = 1'b0;
    while (cycles < 2500000 && dut.u_wram.mem[17'h104] !== 8'hA5) @(posedge clk);
    slow = {dut.u_wram.mem[17'h101], dut.u_wram.mem[17'h100]};
    fast = {dut.u_wram.mem[17'h103], dut.u_wram.mem[17'h102]};
    check(dut.u_wram.mem[17'h104] === 8'hA5, "the program did not end, pc", pc);
    check(illegal === 1'b0, "illegal opcode", illegal);
    check(slow > 1000, "passes in SNES mode", slow);
    check(fast >= 2 * slow, "passes in accelerated mode", fast);
    check(pictures >= 3, "pictures", pictures);
    if (fails != 0) $fatal(1);
    $display("speed test: PASS, %0d passes in SNES mode, %0d in accelerated mode, %0d pictures", slow,
             fast, pictures);
    $finish;
  end
endmodule
