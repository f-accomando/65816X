// tb_snes_run.v - run a ROM on the full system and keep one picture (sim/snes_run.py starts it).
// The cartridge reads rom.hex from the working folder.
// +frames=<n>  the picture to keep: it starts after the vertical blank number n (default 3).
// +out=<file>  one line for each screen line: 512 values "bbbbbgggggrrrrr:bright:0:0", the format
//              of tb_ppu.v, so that sim/ppu_cmp.py can draw it.
// The bench reads the pixel stream inside the system: no part outputs it yet.
`timescale 1ns/1ps
module tb_snes_run;
  reg clk = 1'b0;
  reg rst = 1'b1;
  wire [15:0] pc, a, x, y;
  wire vb, illegal;

`ifdef SDRAM
  `include "sdram_sim.vh"
`endif
  snes_plus_top dut (
`ifdef SDRAM
    `SDRAM_PINS,
`endif
    .clk(clk), .rst(rst), .mce(1'b1), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y),
                     .dbg_vblank(vb), .dbg_illegal(illegal));
  always #5 clk = ~clk;

  localparam LINES = 224;
  reg [14:0] even [0:256*LINES-1];
  reg [14:0] odd [0:256*LINES-1];
  reg [3:0] br [0:256*LINES-1];
  integer frames, frame, pixels, i, row, col, f, cycles;
  reg vb_before = 1'b0;
  reg [8*512-1:0] out_file;

  always @(posedge clk) begin
    if (!rst) begin
      cycles <= cycles + 1;
      vb_before <= vb;
      if (vb && !vb_before) frame <= frame + 1;
      if (dut.u_ppu.pix_valid && frame == frames && dut.u_ppu.pix_y < LINES) begin
        i = dut.u_ppu.pix_y * 256 + dut.u_ppu.pix_x;
        even[i] <= dut.u_ppu.pix_even;
        odd[i] <= dut.u_ppu.pix_odd;
        br[i] <= dut.u_ppu.bright;
        pixels <= pixels + 1;
      end
      if (illegal === 1'b1) begin
        $display("FAIL: unknown instruction at pc = %h", pc);
        $fatal(1);
      end
    end
  end

`include "speed_monitor.vh"

  initial begin
    if (!$value$plusargs("frames=%d", frames)) frames = 3;
    if (!$value$plusargs("out=%s", out_file)) out_file = "frame.out";
    frame = 0; pixels = 0; cycles = 0;
    for (i = 0; i < 256 * LINES; i = i + 1) begin
      even[i] = 15'd0; odd[i] = 15'd0; br[i] = 4'd0;
    end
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
    repeat (4) @(posedge clk);
`ifdef SDRAM
    sdram_start;
`endif
    rst = 1'b0;
    // the picture after vertical blank n is complete at vertical blank n + 1
    wait (frame == frames + 1);
    if (pixels != 256 * LINES) begin
      $display("FAIL: %0d pixels in the picture, expected %0d", pixels, 256 * LINES);
      $fatal(1);
    end
    f = $fopen(out_file, "w");
    for (row = 0; row < LINES; row = row + 1) begin
      for (col = 0; col < 256; col = col + 1) begin
        i = row * 256 + col;
        if (col != 0) $fwrite(f, " ");
        $fwrite(f, "%b:%h:0:0 %b:%h:0:0", even[i], br[i], odd[i], br[i]);
      end
      $fwrite(f, "\n");
    end
    $fclose(f);
    $display("picture %0d after %0d clocks, pc = %h", frames, cycles, pc);
    $finish(0);
  end
endmodule
