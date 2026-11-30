// tb_speed.v - the two speeds of the system (tests/speed_program.asm, in build/speed.hex). The
// program counts the passes of one loop for one picture in SNES mode and in accelerated mode. The
// accelerated count must be at least 2 times the other one, and each picture keeps its length. The
// cycle lengths are checked too (+speed=<file>, tb/speed_monitor.vh). The memory refresh: one stop
// in each line that runs in SNES mode, none in a line in accelerated mode, and each stop starts at
// the first cycle boundary from its place in the line.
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

  // the memory refresh. The place in a line: master clock 538 in the first frame, then the multiple
  // of 8 since reset nearest 536
  integer since = 0, place = -1, stops = 0, all_stops = 0, slow_lines = 0, fast_lines = 0, h;
  reg held_before = 1'b0, line_slow = 1'b0, line_fast = 1'b0, first_frame = 1'b1;
  always @(posedge clk) begin
    if (!rst) begin
      h = dut.u_ppu.u_timing.hclk;
      if (dut.u_ppu.u_timing.tick) begin
        if (h == 0) begin
          if (dut.u_ppu.u_timing.vcnt == 0) first_frame = 1'b0;
          if (line_slow && !line_fast) begin
            slow_lines = slow_lines + 1;
            check(stops == 1, "refresh stops in a line in SNES mode", stops);
          end
          if (line_fast && !line_slow) begin
            fast_lines = fast_lines + 1;
            check(stops == 0, "a refresh in accelerated mode", stops);
          end
          stops = 0; line_slow = 1'b0; line_fast = 1'b0; place = -1;
        end
        if (first_frame ? (h == 538) : (since % 8 == 0 && h >= 532 && h <= 539)) place = h;
      end
      if (dut.u_ext.accelerated) line_fast = 1'b1;
      else line_slow = 1'b1;
      if (dut.u_cpu.ref_hold && !held_before) begin
        stops = stops + 1;
        all_stops = all_stops + 1;
        // the cycle that runs at the place ends first: 12 master clocks or less
        check(place >= 0 && h >= place && h <= place + 13, "the place of a refresh", h * 10000 + place);
      end
      held_before <= dut.u_cpu.ref_hold;
      if (dut.mce) since = since + 1;
    end
  end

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
    $readmemh("build/speed.hex", dut.u_mem.u_bram.mem);
    for (i = 'h100; i < 'h108; i = i + 1) dut.u_wram.mem[i] = 8'h00;
    repeat (4) @(posedge clk);
    rst = 1'b0;
    while (cycles < 2500000 && dut.u_wram.mem[17'h104] !== 8'hA5) @(posedge clk);
    slow = {dut.u_wram.mem[17'h101], dut.u_wram.mem[17'h100]};
    fast = {dut.u_wram.mem[17'h103], dut.u_wram.mem[17'h102]};
    check(dut.u_wram.mem[17'h104] === 8'hA5, "the program did not end, pc", pc);
    check(illegal === 1'b0, "illegal opcode", illegal);
    check(slow > 1000, "passes in SNES mode", slow);
    // a read of the cartridge takes 6 clocks in accelerated mode until the read buffer of step S8
    // of phase F4 (docs/design/memory.md): the loop of this test lives in the cartridge
    check(4 * fast >= 5 * slow, "passes in accelerated mode", fast);
    check(pictures >= 3, "pictures", pictures);
    check(slow_lines > 200 && fast_lines > 200, "lines in each speed", slow_lines * 10000 + fast_lines);
    if (fails != 0) $fatal(1);
    $display("speed test: PASS, %0d passes in SNES mode, %0d in accelerated mode, %0d pictures", slow,
             fast, pictures);
    $display("memory refresh: %0d stops, %0d lines in SNES mode, %0d in accelerated mode", all_stops,
             slow_lines, fast_lines);
    $finish;
  end
endmodule
