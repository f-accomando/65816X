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
  integer line_at [0:15], dot_at [0:15];
  integer in_blank = 0;
  reg was_up = 1'b0, read_q = 1'b0;
  reg [7:0] want_q;

  snes_plus_top dut (.clk(clk), .rst(rst), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y),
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

  // the events of the timer: the position of the dot in which the flag came
  always @(posedge clk) begin
    if (!rst) begin
      if (dut.u_cpu.u_timer.timeup === 1'b1 && !was_up && events < 16) begin
        line_at[events] = dut.u_ppu.u_timing.vcnt;
        dot_at[events] = dut.u_ppu.u_timing.hdot;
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
    $readmemh("build/irq.hex", dut.u_rom.mem);
    dut.u_wram.mem[17'h101] = 8'h00;
    repeat (4) @(posedge clk);
    rst = 1'b0;
    while (cycles < 1500000 && dut.u_wram.mem[17'h101] !== 8'hA5) begin
      @(posedge clk);
      cycles = cycles + 1;
    end
    repeat (100) @(posedge clk);
    check(dut.u_wram.mem[17'h101] === 8'hA5, "the program did not end, pc", pc);
    check(illegal === 1'b0, "illegal opcode", illegal);
    check(events == 5, "number of events of the timer", events);
    check(line_at[0] == 40 && dot_at[0] == 0, "V only: line * 1000 + dot", line_at[0] * 1000 + dot_at[0]);
    check(dot_at[1] == 100, "H only: dot", dot_at[1]);
    check(line_at[2] == 150 && dot_at[2] == 200, "V and H: line * 1000 + dot", line_at[2] * 1000 + dot_at[2]);
    // with the IRQ off in the core: one event, a read that clears the flag, and a second event
    check(dot_at[3] == 200 && dot_at[4] == 200, "H with the IRQ off: dots", dot_at[3] * 1000 + dot_at[4]);
    check(dut.u_wram.mem[17'h110] === 8'h80 && dut.u_wram.mem[17'h111] === 8'h80
          && dut.u_wram.mem[17'h112] === 8'h80, "$4211 in the handler", dut.u_wram.mem[17'h110]);
    check(dut.u_wram.mem[17'h150] === 8'h00 && dut.u_wram.mem[17'h151] === 8'h00
          && dut.u_wram.mem[17'h152] === 8'h00, "$4211 after a read", dut.u_wram.mem[17'h150]);
    check(dut.u_wram.mem[17'h140] === 8'd40, "latched line, V only", dut.u_wram.mem[17'h140]);
    check(dut.u_wram.mem[17'h142] === 8'd150, "latched line, V and H", dut.u_wram.mem[17'h142]);
    check(dut.u_wram.mem[17'h122] === 8'h80, "the flag with the IRQ off", dut.u_wram.mem[17'h122]);
    check(dut.u_wram.mem[17'h123] === 8'h00, "the flag after the timer goes off", dut.u_wram.mem[17'h123]);
    check(reads == 256, "reads of $4212", reads);
    check(in_blank > 0 && in_blank < reads, "reads of $4212 in the horizontal blank", in_blank);
    if (fails != 0) $fatal(1);
    $display("IRQ test: PASS after %0d clocks, %0d events", cycles, events);
    $finish;
  end
endmodule
