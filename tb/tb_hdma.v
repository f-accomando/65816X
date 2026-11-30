// tb_hdma.v - the HDMA of the full system (sim/hdma_run.py starts it). The cartridge reads rom.hex
// from the working folder. The bench runs to the vertical blank of one frame and writes a log:
//   F <frame> <enable>                      $420C at the start of the frame
//   L <frame> <line> <enable>               $420C at the transfer point of a line of the picture
//   H <frame> <line> <address> <data> <dot> <clock> a write of the HDMA, on the B bus or the A
//                                           bus; <clock> = master clocks since the HDMA took the bus
//   D <frame> <line> <clocks>               the end of a work of the HDMA: its master clocks
//   I <address> <data>                      a read of the HDMA
//   G <frame> <address> <data>              a write of a general transfer
//   W <frame> <line> <dot> <address> <data> each write of $2100-$21FF, for the picture model
//   R <channel> <$43x8-9> <$43x5-6> <$43xA> the registers at the end
//   E <$420B>                               the general transfers that did not end
// +frames=<n>  the last frame (the first one after reset is 0); +out=<log>; +pic=<picture of it>
// +pattern=1   a pulse of mce in 3 of 4 clks at random, as on a board with a faster clock
// With PPU_STUB, tb/ppu_stub.v takes the place of the video part: no picture, and a faster run.
`timescale 1ns/1ps
module tb_hdma;
  reg clk = 1'b0;
  reg rst = 1'b1;
  wire [15:0] pc, a, x, y;
  wire vb, illegal;
  reg mce = 1'b1;
  integer pattern, seed = 3;
  always @(negedge clk) mce <= (pattern == 0) || (($unsigned($random(seed)) % 4) != 0);

`ifdef SDRAM
  `include "sdram_sim.vh"
`endif
  snes_plus_top dut (
`ifdef SDRAM
    `SDRAM_PINS,
`endif
    .clk(clk), .rst(rst), .mce(mce), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y),
                     .dbg_vblank(vb), .dbg_illegal(illegal));
  always #5 clk = ~clk;

  localparam LINES = 224;
  reg [14:0] even [0:256*LINES-1];
  reg [14:0] odd [0:256*LINES-1];
  reg [3:0] br [0:256*LINES-1];
  integer frames, frame, pixels, i, row, col, f, log, cycles;
  reg f_point = 1'b0, l_point = 1'b0, vb_before = 1'b0, done = 1'b0, read_q = 1'b0, own_q = 1'b0;
  integer work = 0;
  reg [23:0] read_at;
  reg [8*512-1:0] out_file, pic_file;

  always @(posedge clk) begin
    if (!rst && !done) begin
      cycles <= cycles + 1;
      vb_before <= vb;
      // the frames: the first one starts with the reset
      if (dut.u_ppu.u_timing.frame_start) frame = frame + 1;
      // one clk after a point, so that a write of $420C in its clk counts
      f_point <= dut.u_cpu.u_hdma.frame_point;
      l_point <= dut.u_cpu.u_hdma.tick && !dut.u_cpu.u_hdma.vblank && dut.u_cpu.u_hdma.hclk == 11'd1112;
      if (f_point) $fwrite(log, "F %0d %0d\n", frame, dut.u_cpu.hdmaen);
      if (l_point) $fwrite(log, "L %0d %0d %0d\n", frame, dut.u_ppu.u_timing.vcnt, dut.u_cpu.hdmaen);
      // the master clocks of a work of the HDMA, from the first clk in which it holds the bus
      if (dut.u_cpu.hd_own) work = work + dut.mce;
      else if (own_q) begin
        $fwrite(log, "D %0d %0d %0d\n", frame, dut.u_ppu.u_timing.vcnt, work);
        work = 0;
      end
      own_q <= dut.u_cpu.hd_own;
      read_q <= dut.u_cpu.hd_own && dut.bus_rd;
      read_at <= dut.bus_addr;
      if (read_q) $fwrite(log, "I %0d %0d\n", read_at, dut.bus_rdata);
      if (dut.bus_wr) begin
        if (dut.u_cpu.hd_own)
          $fwrite(log, "H %0d %0d %0d %0d %0d %0d\n", frame, dut.u_ppu.u_timing.vcnt, dut.bus_addr, dut.bus_wdata,
                  dut.u_ppu.u_timing.hdot, work);
        else if (dut.u_cpu.dma_active)
          $fwrite(log, "G %0d %0d %0d\n", frame, dut.bus_addr, dut.bus_wdata);
        if (dut.bus_addr[22] == 1'b0 && dut.bus_addr[15:8] == 8'h21)
          $fwrite(log, "W %0d %0d %0d %0d %0d\n", frame, dut.u_ppu.u_timing.vcnt,
                  dut.u_ppu.u_timing.hdot, dut.bus_addr[15:0], dut.bus_wdata);
      end
`ifndef PPU_STUB
      if (dut.u_ppu.pix_valid && frame == frames && dut.u_ppu.pix_y < LINES) begin
        i = dut.u_ppu.pix_y * 256 + dut.u_ppu.pix_x;
        even[i] <= dut.u_ppu.pix_even;
        odd[i] <= dut.u_ppu.pix_odd;
        br[i] <= dut.u_ppu.bright;
        pixels <= pixels + 1;
      end
`endif
      if (frame == frames && vb && !vb_before) done <= 1'b1;
      if (illegal === 1'b1) begin
        $display("FAIL: unknown instruction at pc = %h", pc);
        $fatal(1);
      end
    end
  end

`include "speed_monitor.vh"

  initial begin
    if (!$value$plusargs("frames=%d", frames)) frames = 2;
    if (!$value$plusargs("out=%s", out_file)) out_file = "hdma.log";
    if (!$value$plusargs("pic=%s", pic_file)) pic_file = "frame.out";
    if (!$value$plusargs("pattern=%d", pattern)) pattern = 0;
    log = $fopen(out_file, "w");
    frame = 0; pixels = 0; cycles = 0;
    for (i = 0; i < 256 * LINES; i = i + 1) begin
      even[i] = 15'd0; odd[i] = 15'd0; br[i] = 4'd0;
    end
`ifndef PPU_STUB
    // the memories of the video part start at 0, as the block RAM of the FPGA
    for (i = 0; i < 32768; i = i + 1) begin
      dut.u_ppu.u_regs.u_vram.vram_l[i] = 8'h00;
      dut.u_ppu.u_regs.u_vram.vram_h[i] = 8'h00;
    end
    for (i = 0; i < 256; i = i + 1) begin
      dut.u_ppu.u_regs.u_cgram.mem[i] = 15'd0;
      dut.u_ppu.u_regs.u_oam.low[i] = 16'h0000;
    end
    for (i = 0; i < 32; i = i + 1) dut.u_ppu.u_regs.u_oam.high[i] = 8'h00;
`endif
    // a known content of the work memory
    for (i = 0; i < 131072; i = i + 1) dut.u_wram.mem[i] = i[7:0] ^ i[15:8] ^ 8'h5A;
    repeat (4) @(posedge clk);
`ifdef SDRAM
    sdram_start;
`endif
    rst = 1'b0;
    wait (done == 1'b1);
    for (i = 0; i < 8; i = i + 1)
      $fwrite(log, "R %0d %0d %0d %0d\n", i, {dut.u_cpu.d_th[i], dut.u_cpu.d_tl[i]},
              {dut.u_cpu.d_ch[i], dut.u_cpu.d_cl[i]}, dut.u_cpu.d_ln[i]);
    $fwrite(log, "E %0d\n", dut.u_cpu.mdmaen);
    $fclose(log);
    f = $fopen(pic_file, "w");
    for (row = 0; row < LINES; row = row + 1) begin
      for (col = 0; col < 256; col = col + 1) begin
        i = row * 256 + col;
        if (col != 0) $fwrite(f, " ");
        $fwrite(f, "%b:%h:0:0 %b:%h:0:0", even[i], br[i], odd[i], br[i]);
      end
      $fwrite(f, "\n");
    end
    $fclose(f);
    $display("frame %0d after %0d clocks, %0d pixels, pc = %h", frames, cycles, pixels, pc);
    $finish(0);
  end
endmodule
