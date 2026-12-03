// tb_ppu.v - the scene player of the PPU. sim/ppu_run.py starts it.
// +cmd=<file>     writes of the scene, sorted: "line dot address data" (decimal, decimal, hex, hex)
// +cgram=<file>   optional: the colour memory, loaded by the back door
// +vraml=<file> +vramh=<file>   optional: the video memory (low and high bytes), back door
// +oaml=<file> +oamh=<file>     optional: the sprite memory (low table as words, high table), back door
// +flags=<file>   the changes of the sprite flags in the compared frame: "line dot range time"
// +out=<file>     the pixels of the compared frame, in the format of sim/ppu_ref.py
// +mce=0|1|2      master clock enable: each clk, each second clk, pseudo-random
// +pal=0|1 +frames=n +compare=k
// A write of (line, dot) goes on the bus in the third clk of that dot (the second one in the
// fourth), in each frame: the video part reads its registers in the first clk, and the colour
// memory in the first two. The first write of memory data ($2104, $2118, $2119) of a dot goes
// earlier: in the first clk of an even dot, in the second of an odd one. It changes no register,
// and it meets the reads of the sprite unit.
`timescale 1ns/1ns
module tb_ppu;
  reg clk = 1'b0;
  reg rst = 1'b1;
  reg mce = 1'b0;
  reg pal = 1'b0;
  reg [23:0] addr = 24'h000000;
  reg rd = 1'b0;
  reg wr = 1'b0;
  reg [7:0] wdata = 8'h00;
  wire [7:0] rdata;
  wire hit, vblank;
  wire pix_valid, pix_hires;
  wire [8:0] pix_x, pix_y;
  wire [14:0] pix_even, pix_odd;
  wire [3:0] bright;
  wire [3:0] dbg_layer;
  wire [2:0] dbg_sub;

  ppu_top dut (
    .clk(clk), .rst(rst), .mce(mce), .pal(pal), .hv_gate(1'b1),
    .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(rdata), .hit(hit), .vblank(vblank),
    .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_even(pix_even), .pix_odd(pix_odd),
    .pix_hires(pix_hires), .bright(bright), .in3d_en(1'b0), .in3d_prio(2'd0), .in3d_pix(16'd0),
    .dbg_layer(dbg_layer), .dbg_sub(dbg_sub)
  );

  always #5 clk = ~clk;

  localparam MAXW = 32768;
  integer wv [0:MAXW-1], wh [0:MAXW-1], wa [0:MAXW-1], wd [0:MAXW-1];
  integer lines;
  integer nw, next, frame, frames, compare, mode, seed, count, x, y, f, code, v, h, a, d;
  reg [8*512-1:0] cmd_file, cgram_file, vraml_file, vramh_file, out_file, oaml_file, oamh_file, flags_file;
  integer ff = 0;
  reg [1:0] flags_before = 2'b00;
  reg [14:0] even [0:256*239-1], odd [0:256*239-1];
  reg [3:0] br [0:256*239-1];
  reg [3:0] layer [0:256*239-1];
  reg [2:0] under [0:256*239-1];

  // the pattern of mce
  always @(negedge clk) begin
    case (mode)
      0: mce <= 1'b1;
      1: mce <= !mce;
      default: mce <= (($random(seed) & 7) < 3);
    endcase
  end

  always @(posedge clk) begin
    if (!rst && pix_valid && frame == compare) begin
      x = pix_x;
      y = pix_y;
      even[y * 256 + x] = pix_even;
      odd[y * 256 + x] = pix_odd;
      br[y * 256 + x] = bright;
      layer[y * 256 + x] = dbg_layer;
      under[y * 256 + x] = dbg_sub;
      count = count + 1;
    end
  end

  // The sprite flags, and a check: the sprite unit leaves the video memory before the next line.
  always @(posedge clk) begin
    if (!rst) begin
      if ({dut.range_over, dut.time_over} !== flags_before) begin
        if (frame == compare && ff != 0)
          $fwrite(ff, "%0d %0d %0d %0d\n", dut.u_timing.vcnt, dut.u_timing.hdot, dut.range_over, dut.time_over);
        flags_before <= {dut.range_over, dut.time_over};
      end
      if (dut.u_timing.dot_en && dut.u_timing.hdot == 9'd0 && dut.obj_busy !== 1'b0) begin
        $display("FAIL: the sprite unit still reads at the start of line %0d", dut.u_timing.vcnt);
        $fatal(1);
      end
    end
  end

  // The player: it counts the clk of the current dot and writes in the clk 2 and 3.
  integer line_now, dot_now, phase;
  reg running = 1'b0;

  always @(negedge clk) begin
    wr = 1'b0;
    if (running) begin
      if (dut.u_timing.dot_en) begin
        phase = 0;
        line_now = dut.u_timing.vcnt;
        dot_now = dut.u_timing.hdot;
        if (line_now == 0 && dot_now == 0) begin
          frame = frame + 1;
          next = 0;
        end
      end else phase = phase + 1;
      while (next < nw && (wv[next] < line_now || (wv[next] == line_now && wh[next] < dot_now))) next = next + 1;
      if (frame < frames && next < nw && wv[next] == line_now && wh[next] == dot_now &&
          (phase == 2 || phase == 3 || (phase == (dot_now & 1) &&
           (wa[next] == 'h2104 || wa[next] == 'h2118 || wa[next] == 'h2119)))) begin
        addr = wa[next];
        wdata = wd[next];
        wr = 1'b1;
        next = next + 1;
      end
    end
  end

  initial begin
    mode = 0; seed = 340; frames = 2; compare = 1; count = 0; frame = 0; nw = 0; next = 0;
    if (!$value$plusargs("cmd=%s", cmd_file) || !$value$plusargs("out=%s", out_file)) begin
      $display("FAIL: +cmd and +out are necessary");
      $fatal(1);
    end
    if ($value$plusargs("mce=%d", mode)) begin end
    if ($value$plusargs("pal=%d", v)) pal = v;
    if ($value$plusargs("frames=%d", frames)) begin end
    if ($value$plusargs("compare=%d", compare)) begin end
    f = $fopen(cmd_file, "r");
    if (f == 0) begin
      $display("FAIL: cannot open the writes");
      $fatal(1);
    end
    code = $fscanf(f, "%d %d %h %h", v, h, a, d);
    while (code == 4) begin
      wv[nw] = v; wh[nw] = h; wa[nw] = a; wd[nw] = d;
      nw = nw + 1;
      code = $fscanf(f, "%d %d %h %h", v, h, a, d);
    end
    $fclose(f);
    #1;
    for (x = 0; x < 256; x = x + 1) dut.u_regs.u_cgram.mem[x] = 15'd0;
    if ($value$plusargs("cgram=%s", cgram_file)) $readmemh(cgram_file, dut.u_regs.u_cgram.mem);
    for (x = 0; x < 32768; x = x + 1) begin
      dut.u_regs.u_vram.vram_l[x] = 8'h00;
      dut.u_regs.u_vram.vram_h[x] = 8'h00;
    end
    if ($value$plusargs("vraml=%s", vraml_file)) $readmemh(vraml_file, dut.u_regs.u_vram.vram_l);
    if ($value$plusargs("vramh=%s", vramh_file)) $readmemh(vramh_file, dut.u_regs.u_vram.vram_h);
    for (x = 0; x < 256; x = x + 1) dut.u_regs.u_oam.low[x] = 16'h0000;
    for (x = 0; x < 32; x = x + 1) dut.u_regs.u_oam.high[x] = 8'h00;
    if ($value$plusargs("oaml=%s", oaml_file)) $readmemh(oaml_file, dut.u_regs.u_oam.low);
    if ($value$plusargs("oamh=%s", oamh_file)) $readmemh(oamh_file, dut.u_regs.u_oam.high);
    if ($value$plusargs("flags=%s", flags_file)) ff = $fopen(flags_file, "w");
    repeat (4) @(negedge clk);
    // after the reset the position is line 0, dot 0, without a dot_en pulse
    line_now = 0;
    dot_now = 0;
    phase = 0;
    rst = 1'b0;
    running = 1'b1;
    // the compared frame ends the run as soon as its last visible line is over
    while (frame < frames && !(frame == compare && line_now > (dut.u_regs.setini[2] ? 239 : 224)))
      @(negedge clk);
    running = 1'b0;
    lines = dut.u_regs.setini[2] ? 239 : 224;     // $2133 bit 2: overscan
    if (count != 256 * lines) begin
      $display("FAIL: %0d pixels in the compared frame, expected %0d", count, 256 * lines);
      $fatal(1);
    end
    f = $fopen(out_file, "w");
    for (y = 0; y < lines; y = y + 1) begin
      for (x = 0; x < 256; x = x + 1) begin
        if (x != 0) $fwrite(f, " ");
        $fwrite(f, "%b:%h:%0d:%0d %b:%h:%0d:%0d", even[y*256+x], br[y*256+x], layer[y*256+x], under[y*256+x],
                odd[y*256+x], br[y*256+x], layer[y*256+x], under[y*256+x]);
      end
      $fwrite(f, "\n");
    end
    $fclose(f);
    if (ff != 0) $fclose(ff);
    $finish;
  end
endmodule
