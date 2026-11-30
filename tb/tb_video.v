// tb_video.v - the video output (rtl/video/, step P13) behind the video timing of the SNES, with two
// clocks: 50 MHz for the system with the master clock of mclk_nco.v, and 25 MHz for the pixels.
// A source in the place of the PPU gives each visible dot of each frame a colour and a brightness
// that tell its frame, line, column, and half. The bench takes each pixel of the output and compares
// it with the picture of the SNES frame, twice as large, in the middle of 640 x 480. It checks the
// sync signals, the length of each line and frame, the place of each start of a SNES frame in the
// output, and the flags "late" and "lost".
// +pal=1, +interlace=1, +overscan=1 select the picture. +frames=<n> SNES frames (default 6).
// +flag=1: the source writes each line 12 lines of the SNES late, and "late" must set.
// +flag=2: the source writes two lines in the time of one, and "lost" must set.
`timescale 1ns/1ps
module tb_video;
  reg clk = 1'b0, vclk = 1'b0;
  reg rst = 1'b1, vrst = 1'b1;
  always #10 clk = ~clk;                       // 50 MHz
  initial begin
    #7;
    forever #20 vclk = ~vclk;                  // 25 MHz, with another phase
  end

  integer pal = 0, interlace = 0, overscan = 0, frames = 6, fails = 0, flag = 0;

  task check;
    input ok;
    input [255:0] what;
    input integer value;
    begin
      if (ok !== 1'b1) begin
        fails = fails + 1;
        if (fails < 12 && flag == 0) $display("FAIL: %0s (%0d) at %0t", what, value, $time);
      end
    end
  endtask

  // ---- the SNES side
  reg [31:0] step = 32'd0;
  wire mce;
  mclk_nco u_nco (.clk(clk), .rst(rst), .step(step), .mce(mce));
  wire [10:0] hclk;
  wire [8:0] hdot, vcnt;
  wire field, dot_en, tick, hblank, vblank, frame_start;
  ppu_timing u_timing (.clk(clk), .rst(rst), .mce(mce), .pal(pal[0]), .interlace(interlace[0]),
                       .overscan(overscan[0]), .hclk(hclk), .hdot(hdot), .vcnt(vcnt), .field(field),
                       .dot_en(dot_en), .tick(tick), .hblank(hblank), .vblank(vblank),
                       .frame_start(frame_start));

  // the colour of a place of a frame; the brightness changes with the line
  function [14:0] colour;
    input integer frame, line, column, half;
    begin
      colour = (frame * 4099 + line * 131 + column * 7 + half * 16411) & 32767;
    end
  endfunction
  function [3:0] level;
    input integer line;
    begin
      level = 1 + line % 15;
    end
  endfunction

  wire [8:0] last_line = overscan[0] ? 9'd239 : 9'd224;
  // the line of the picture that the source writes during line "vcnt" of the SNES
  wire [8:0] first_line = (flag == 1) ? 9'd13 : 9'd1;
  wire [8:0] source_line = (flag == 2) ? ((vcnt - 9'd1) << 1) : (vcnt - first_line);
  integer snes_frame = 0;
  reg pix_valid = 1'b0;
  reg [7:0] pix_x = 8'd0, pix_y = 8'd0;
  reg [14:0] pix_even = 15'd0, pix_odd = 15'd0;
  reg [3:0] bright = 4'd0;
  always @(posedge clk) begin
    pix_valid <= 1'b0;
    if (frame_start) snes_frame <= snes_frame + 1;
    if (dot_en && vcnt >= first_line && source_line < last_line && hdot >= 9'd22 && hdot <= 9'd277) begin
      pix_valid <= 1'b1;
      pix_x <= hdot - 9'd22;
      pix_y <= source_line;
      pix_even <= colour(snes_frame, source_line, hdot - 22, 0);
      pix_odd <= colour(snes_frame, source_line, hdot - 22, 1);
      bright <= level(source_line);
    end
  end

  // ---- the video output
  wire vid_de, vid_hsync, vid_vsync, vid_locked, lost, late;
  wire [14:0] vid_colour;
  wire [3:0] vid_bright;
  vid_top u_video (.clk(clk), .rst(rst), .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y),
                   .pix_even(pix_even), .pix_odd(pix_odd), .bright(bright), .frame_start(frame_start),
                   .field(field), .interlace(interlace[0]), .overscan(overscan[0]), .lost(lost),
                   .vclk(vclk), .vrst(vrst), .pal(pal[0]), .vid_de(vid_de), .vid_hsync(vid_hsync),
                   .vid_vsync(vid_vsync), .vid_colour(vid_colour), .vid_bright(vid_bright),
                   .vid_locked(vid_locked), .late(late));

  // the sync signals: one hsync in each line of 794 or 801 clocks, 96 clocks long and 16 after the
  // picture of its line; one vsync of 2 lines in each frame, from line 490
  integer line_clocks = 0, frame_lines = 0, hs_clocks = 0, vs_lines = 0, since_de = 100000;
  integer picture_lines = -1, frame_seen = 0;
  reg hs_before = 1'b1, vs_before = 1'b1, de_last = 1'b0;
  integer pictures = 0, checked = 0;
  always @(posedge vclk) begin
    if (!vrst) begin
      line_clocks = line_clocks + 1;
      since_de = (de_last && !vid_de) ? 0 : since_de + 1;
      if (!vid_hsync) hs_clocks = hs_clocks + 1;
      if (hs_before && !vid_hsync) begin
        if (frame_seen >= 3) begin
          check(line_clocks == (pal ? 801 : 794), "clocks of a line", line_clocks);
          if (since_de < 200) check(since_de == 16, "clocks from the picture to hsync", since_de);
        end
        line_clocks = 0;
        frame_lines = frame_lines + 1;
        if (picture_lines >= 0) picture_lines = picture_lines + 1;
        if (!vid_vsync) vs_lines = vs_lines + 1;
      end
      if (!hs_before && vid_hsync) begin
        if (frame_seen >= 3) check(hs_clocks == 96, "clocks of hsync", hs_clocks);
        hs_clocks = 0;
      end
      if (vs_before && !vid_vsync) begin
        if (frame_seen >= 3) begin
          check(frame_lines >= (pal ? 623 : 523) + interlace && frame_lines <= (pal ? 625 : 525) + interlace,
                "lines of a frame", frame_lines);
          check(picture_lines == 490, "lines from the picture to vsync", picture_lines);
        end
        frame_lines = 0;
        frame_seen = frame_seen + 1;
        picture_lines = -1;
        vs_lines = 0;
      end
      if (!vs_before && vid_vsync && frame_seen >= 3) check(vs_lines == 2, "lines of vsync", vs_lines);
      hs_before = vid_hsync;
      vs_before = vid_vsync;
      de_last = vid_de;
    end
  end

  // the pixels: line y of the output starts again at the first pixel with de after the blank
  integer out_x = 0, out_y = 0, blank_run = 0;
  integer shown_frame = 0, top, height, row, column, line, half, lock_line;
  reg de_before = 1'b0, want_inside;
  reg [14:0] want;
  reg [3:0] want_level;
  integer snes_field [0:63];
  // the field of each SNES frame, as it is after dot 0
  always @(posedge clk) if (dot_en && vcnt == 9'd1 && hdot == 9'd0) snes_field[snes_frame % 64] = field;
  always @(posedge vclk) begin
    if (!vrst) begin
      if (vid_de) begin
        if (!de_before) begin
          if (blank_run > 2000) begin          // a vertical blank before: line 0
            out_y = 0;
            pictures = pictures + 1;
            picture_lines = 0;
          end else out_y = out_y + 1;
          out_x = 0;
          blank_run = 0;
          // the SNES frame that this picture shows: the one that runs at the line before it
          if (out_y == (overscan ? 0 : 12)) shown_frame = snes_frame;
        end else out_x = out_x + 1;
        if (pictures >= 4 && vid_locked) begin
          top = overscan ? 1 : 16;
          height = overscan ? 478 : 448;
          if (interlace && snes_field[shown_frame % 64]) top = top + 1;
          row = out_y - top;
          column = out_x - 64;
          want_inside = row >= 0 && row < height && column >= 0 && column < 512;
          line = row / 2;
          half = column % 2;
          want = want_inside ? colour(shown_frame, line, column / 2, half) : 15'd0;
          want_level = want_inside ? level(line) : 4'd0;
          check(vid_colour === want && vid_bright === want_level, "a pixel", out_y * 1000 + out_x);
          checked = checked + 1;
        end
      end else begin
        blank_run = blank_run + 1;
        if (de_before && pictures >= 4) check(out_x == 639, "pixels of a line", out_x + 1);
      end
      de_before = vid_de;
    end
  end

  // each start of a SNES frame falls in the lock line of the output, or one line beside it
  always @(posedge vclk) begin
    if (!vrst && u_video.snes_frame && snes_frame >= 3) begin
      lock_line = overscan ? (pal ? 618 : 518) + interlace : 9;
      check(u_video.u_timing.v >= lock_line - 1 && u_video.u_timing.v <= lock_line + 1,
            "the line of a start of a SNES frame", u_video.u_timing.v);
    end
  end

  initial begin
    if ($value$plusargs("pal=%d", pal)) ;
    if ($value$plusargs("interlace=%d", interlace)) ;
    if ($value$plusargs("overscan=%d", overscan)) ;
    if ($value$plusargs("frames=%d", frames)) ;
    if ($value$plusargs("flag=%d", flag)) ;
    // the master clock from 50 MHz: step = frequency / 50 MHz * 2^32
    step = pal ? 32'd1828055763 : 32'd1844883617;
    repeat (20) @(posedge clk);
    rst = 1'b0;
    @(posedge vclk) vrst = 1'b0;
    wait (snes_frame == frames + 1);
    if (flag == 0) begin
      check(pictures >= frames - 1, "pictures of the output", pictures);
      check(checked > (frames - 4) * 307200, "pixels checked", checked);
      check(late === 1'b0, "a line shown before it was written", 0);
      check(lost === 1'b0, "a line written while it was shown", 0);
    end else begin
      fails = 0;                             // the picture is wrong on purpose
      check(flag != 1 || late === 1'b1, "no flag for a line written too late", 0);
      check(flag != 2 || lost === 1'b1, "no flag for a line written too early", 0);
    end
    if (fails != 0) begin
      $display("video test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("video test: PASS, pal %0d, interlace %0d, overscan %0d: %0d pictures, %0d pixels", pal,
             interlace, overscan, pictures, checked);
    $finish;
  end
endmodule
