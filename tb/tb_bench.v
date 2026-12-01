// tb_bench.v - run the ROM of the benchmark on the full system (sim/bench_run.py starts it). The
// cartridge comes from rom.hex in the working folder.
// +max=<n>     stop with an error after n clocks.
// +out=<file>  at the end: "found <n>", one line "R <row> <column> <value>" for each result, and,
//              with +picture=<file>, the picture of the screen in the format of tb_snes_run.v. The
//              rows are 0 to 14; row 14 holds the scores.
// +snes        hide the extension registers: the system looks like a SNES to the program.
// With -DPPU_STUB (tb/ppu_stub.v) there is no picture and no sprite flag. The master clock enable
// comes from the same oscillator as on the board: 25 MHz of clock give 21.48 MHz of master clock.
`timescale 1ns/1ps
module tb_bench;
  reg clk = 1'b0;
  reg rst = 1'b1;
  wire [15:0] pc, a, x, y;
  wire vb, illegal;

`ifdef SDRAM
  `include "sdram_sim.vh"
`endif
  wire mce;
  mclk_nco u_nco (.clk(clk), .rst(rst), .step(32'd3689767234), .mce(mce));
  snes_plus_top dut (
`ifdef SDRAM
    `SDRAM_PINS,
`endif
    .clk(clk), .rst(rst), .mce(mce), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y),
    .dbg_vblank(vb), .dbg_illegal(illegal));
  always #5 clk = ~clk;

  localparam LINES = 224;
  integer cycles = 0, frame = 0, max_clocks, f, g, row, col, i, pixels = 0;
  reg vb_before = 1'b0;
  reg [8*512-1:0] out_file, picture_file;
  reg capture = 1'b0;
`ifndef PPU_STUB
  reg [14:0] even [0:256*LINES-1];
  reg [14:0] odd [0:256*LINES-1];
  reg [3:0] br [0:256*LINES-1];
`endif

  // +poke=<file> +at=<address>: when the processor reaches this address, the bytes of the file
  // ("address value", hexadecimal) go into the WRAM. The score run gives the results this way.
  integer poke_file, poke_at, poke_address, poke_value, poked = 0;
  reg poke = 1'b0;
  reg [8*512-1:0] poke_name;
  always @(negedge clk) begin
    if (poke && !poked && !rst && pc === poke_at[15:0]) begin
      poke_file = $fopen(poke_name, "r");
      while ($fscanf(poke_file, "%h %h", poke_address, poke_value) == 2) begin
        dut.u_wram.mem[poke_address] = poke_value;
        poked = poked + 1;
      end
      $fclose(poke_file);
    end
  end

  always @(posedge clk) begin
    if (!rst) begin
      cycles <= cycles + 1;
      vb_before <= vb;
      if (vb && !vb_before) frame <= frame + 1;
      if (illegal === 1'b1) begin
        $display("FAIL: unknown instruction at pc = %h", pc);
        $fatal(1);
      end
`ifndef PPU_STUB
      if (capture && dut.u_ppu.pix_valid && dut.u_ppu.pix_y < LINES) begin
        i = dut.u_ppu.pix_y * 256 + dut.u_ppu.pix_x;
        even[i] <= dut.u_ppu.pix_even;
        odd[i] <= dut.u_ppu.pix_odd;
        br[i] <= dut.u_ppu.bright;
        pixels <= pixels + 1;
      end
`endif
    end
  end

  initial begin
    if (!$value$plusargs("max=%d", max_clocks)) max_clocks = 100000000;
    if (!$value$plusargs("out=%s", out_file)) out_file = "bench.out";
    if ($test$plusargs("snes")) force dut.u_ext.hit = 1'b0;
    if ($value$plusargs("poke=%s", poke_name)) begin
      poke = 1'b1;
      if (!$value$plusargs("at=%h", poke_at)) $fatal(1);
    end
    dut.u_wram.mem[17'h001F0] = 8'h00;
`ifndef PPU_STUB
    // the memories of the video part start at 0, as the block RAM of the FPGA
    for (i = 0; i < 256 * LINES; i = i + 1) begin
      even[i] = 15'd0; odd[i] = 15'd0; br[i] = 4'd0;
    end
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
    repeat (4) @(posedge clk);
`ifdef SDRAM
    sdram_start;
`endif
    rst = 1'b0;
    while (cycles < max_clocks && dut.u_wram.mem[17'h001F0] !== 8'hA5) begin
      @(posedge vb);
      if (frame % 8 == 0) $display("picture %0d, test %0d, pc = %h", frame, dut.u_wram.mem[17'h24], pc);
    end
    if (dut.u_wram.mem[17'h001F0] !== 8'hA5) begin
      $display("FAIL: the program did not end after %0d clocks, pc = %h", cycles, pc);
      $fatal(1);
    end
    f = $fopen(out_file, "w");
    $fwrite(f, "found %0d\n", dut.u_wram.mem[17'h001F1]);
    // what the last WDM division left: a quotient and a remainder
    $fwrite(f, "sink %0d %0d\n", {dut.u_wram.mem[17'hF1], dut.u_wram.mem[17'hF0]},
            {dut.u_wram.mem[17'hF3], dut.u_wram.mem[17'hF2]});
    for (row = 0; row < 15; row = row + 1)
      for (col = 0; col < 3; col = col + 1) begin
        i = 'h100 + row * 12 + col * 4;
        $fwrite(f, "R %0d %0d %0d\n", row, col, {dut.u_wram.mem[i + 3], dut.u_wram.mem[i + 2],
                dut.u_wram.mem[i + 1], dut.u_wram.mem[i]});
      end
    $fclose(f);
`ifndef PPU_STUB
    if ($value$plusargs("picture=%s", picture_file)) begin
      @(posedge vb);                    // the next whole picture
      capture = 1'b1;
      @(posedge vb);
      if (pixels < 256 * LINES) begin
        $display("FAIL: %0d pixels in the picture, expected %0d", pixels, 256 * LINES);
        $fatal(1);
      end
      g = $fopen(picture_file, "w");
      for (row = 0; row < LINES; row = row + 1) begin
        for (col = 0; col < 256; col = col + 1) begin
          i = row * 256 + col;
          if (col != 0) $fwrite(g, " ");
          $fwrite(g, "%b:%h:0:0 %b:%h:0:0", even[i], br[i], odd[i], br[i]);
        end
        $fwrite(g, "\n");
      end
      $fclose(g);
    end
`endif
    $display("benchmark: done after %0d clocks, %0d pictures", cycles, frame);
    $finish(0);
  end
endmodule
