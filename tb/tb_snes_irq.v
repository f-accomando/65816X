// tb_snes_irq.v - the H and V timer IRQ of the system (tests/irq_program.asm, in build/irq.hex).
// The bench records the position of each event of the timer, and compares each read of $4212 with
// the blank signals of the video part.
`timescale 1ns/1ps
module tb_snes_irq;
  reg clk = 1'b0;
  reg rst = 1'b1;
  wire [15:0] pc, a, x, y;
  wire vb, illegal;
  integer cycles = 0, fails = 0, events = 0, reads = 0;
  integer line_at [0:15], clk_at [0:15];
  integer in_blank = 0;
  reg was_up = 1'b0, read_q = 1'b0;
  reg [7:0] want_q;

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

  // the events of the timer: the line and the master clock in which the condition was true; the
  // flag is seen one clk later
  always @(posedge clk) begin
    if (!rst) begin
      if (dut.u_cpu.u_timer.timeup === 1'b1 && !was_up && events < 16) begin
        line_at[events] = dut.u_ppu.u_timing.vcnt;
        clk_at[events] = dut.u_ppu.u_timing.hclk - 1;
        events = events + 1;
      end
      was_up <= dut.u_cpu.u_timer.timeup;
      // a read of $4212 gives the blank signals of the clk of its strobe
      if (read_q) check(dut.u_cpu.regs_rdata === want_q, "$4212", dut.u_cpu.regs_rdata);
      read_q <= dut.bus_rd && dut.bus_addr[22] == 1'b0 && dut.bus_addr[15:0] == 16'h4212;
      if (dut.bus_rd && dut.bus_addr[22] == 1'b0 && dut.bus_addr[15:0] == 16'h4212) begin
        want_q <= {dut.vblank, dut.hblank, 6'd0};
        reads = reads + 1;
        if (dut.hblank) in_blank = in_blank + 1;
      end
    end
  end

  initial begin
    #1;                                   // after the ROM file of the cartridge is loaded
    $readmemh("build/irq.hex", dut.u_mem.u_bram.mem);
    dut.u_wram.mem[17'h101] = 8'h00;
    repeat (4) @(posedge clk);
    rst = 1'b0;
    while (cycles < 2500000 && dut.u_wram.mem[17'h101] !== 8'hA5) begin
      @(posedge clk);
      cycles = cycles + 1;
    end
    repeat (100) @(posedge clk);
    check(dut.u_wram.mem[17'h101] === 8'hA5, "the program did not end, pc", pc);
    check(illegal === 1'b0, "illegal opcode", illegal);
    check(events == 8, "number of events of the timer", events);
    check(line_at[0] == 40 && clk_at[0] == 10, "V only: line * 10000 + clock", line_at[0] * 10000 + clk_at[0]);
    check(clk_at[1] == 414, "H only: clock", clk_at[1]);
    check(line_at[2] == 150 && clk_at[2] == 814, "V and H: line * 10000 + clock", line_at[2] * 10000 + clk_at[2]);
    // with the IRQ off in the core: one event, a read that clears the flag, and a second event
    check(clk_at[3] == 814 && clk_at[4] == 814, "H with the IRQ off: clocks", clk_at[3] * 10000 + clk_at[4]);
    check(line_at[5] == 200 && clk_at[5] == 814, "line 200", line_at[5] * 10000 + clk_at[5]);
    check(line_at[6] == 260 && clk_at[6] == 1214, "line 260", line_at[6] * 10000 + clk_at[6]);
    check(line_at[7] == 20 && clk_at[7] == 54, "line 20", line_at[7] * 10000 + clk_at[7]);
    check(dut.u_wram.mem[17'h110] === 8'h80 && dut.u_wram.mem[17'h111] === 8'h80
          && dut.u_wram.mem[17'h112] === 8'h80, "$4211 in the handler", dut.u_wram.mem[17'h110]);
    check(dut.u_wram.mem[17'h150] === 8'h00 && dut.u_wram.mem[17'h151] === 8'h00
          && dut.u_wram.mem[17'h152] === 8'h00, "$4211 after a read", dut.u_wram.mem[17'h150]);
    check(dut.u_wram.mem[17'h140] === 8'd40, "latched line, V only", dut.u_wram.mem[17'h140]);
    check(dut.u_wram.mem[17'h142] === 8'd150, "latched line, V and H", dut.u_wram.mem[17'h142]);
    check(dut.u_wram.mem[17'h122] === 8'h80, "the flag with the IRQ off", dut.u_wram.mem[17'h122]);
    check(dut.u_wram.mem[17'h123] === 8'h00, "the flag after the timer goes off", dut.u_wram.mem[17'h123]);
    check(dut.u_wram.mem[17'h160] === 8'h80, "the flag after two transfers", dut.u_wram.mem[17'h160]);
    check(dut.u_wram.mem[17'h161] === 8'h00, "the flag after its read", dut.u_wram.mem[17'h161]);
    check(dut.u_wram.mem[17'h162] === 8'd4 && dut.u_wram.mem[17'h163] === 8'd1, "latched line 260",
          dut.u_wram.mem[17'h162]);
    check(dut.u_wram.mem[17'h164] === 8'd20, "latch at the fall of the pin", dut.u_wram.mem[17'h164]);
    check(dut.u_wram.mem[17'h165] === 8'd20, "$2137 with the pin at 0", dut.u_wram.mem[17'h165]);
    check(dut.u_wram.mem[17'h166] > 8'd20 && dut.u_wram.mem[17'h166] < 8'd40, "$2137 with the pin at 1",
          dut.u_wram.mem[17'h166]);
    check(reads == 256, "reads of $4212", reads);
    check(in_blank > 0 && in_blank < reads, "reads of $4212 in the horizontal blank", in_blank);
    if (fails != 0) $fatal(1);
    $display("IRQ test: PASS after %0d clocks, %0d events", cycles, events);
    $finish;
  end
endmodule
