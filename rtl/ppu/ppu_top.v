// ppu_top.v - PPU1 and PPU2: the line and frame timing (ppu_timing.v), the registers and the
// memories (ppu_regs.v), the backgrounds of modes 0 to 6 (ppu_bgfetch.v, ppu_bgpix.v), the
// background of mode 7 (ppu_m7.v), the mosaic (ppu_mosaic.v), the sprites (ppu_obj.v), the windows (ppu_win.v), the priorities
// (ppu_prio.v), and the colour math with the pixel stream (ppu_math.v).
// docs/design/ppu-plan.md has the next steps.
module ppu_top (
  input clk,
  input rst,
  input mce,          // master clock enable
  input pal,
  input hv_gate,      // bit 7 of $4201: 1 lets $2137 latch the counters
  input [23:0] addr,
  input rd,
  input wr,
  input [7:0] wdata,
  output [7:0] rdata,
  output hit,
  output vblank,
  // position, for the timer of the 5A22
  output [10:0] pos_clk, // master clock in the line
  output [8:0] pos_line,
  output pos_tick,      // first clk of a new master clock
  output pos_hblank,
  output pos_skip153,
  // pixel stream, one pulse for each visible dot (ppu_math.v)
  output pix_valid,
  output [8:0] pix_x,
  output [8:0] pix_y,
  output [14:0] pix_even,
  output [14:0] pix_odd,
  output pix_hires,
  output [3:0] bright,
  // for a video output: the frames of the picture
  output vid_frame_start,   // one clk pulse: first clk of line 0
  output vid_field,
  output vid_interlace,
  output vid_overscan,
  input in3d_en,
  input [1:0] in3d_prio,
  input [15:0] in3d_pix,
  output [3:0] dbg_layer,
  output [2:0] dbg_sub
);
  // The other outputs get their readers with the next steps (H/V IRQ, HDMA).
  wire [7:0] setini;                    // $2133
  wire interlace = setini[0];
  wire obj_interlace = setini[1];
  wire overscan = setini[2];
  wire pseudo_hires = setini[3];
  wire [10:0] hclk;
  wire [8:0] hdot, vcnt;
  wire field, dot_en, tick, hblank, frame_start;

  assign pos_clk = hclk;
  assign pos_line = vcnt;
  assign pos_tick = tick;
  assign pos_hblank = hblank;
  assign vid_frame_start = frame_start;
  assign vid_field = field;
  assign vid_interlace = interlace;
  assign vid_overscan = overscan;

  ppu_timing u_timing (
    .clk(clk), .rst(rst), .mce(mce), .pal(pal), .interlace(interlace), .overscan(overscan),
    .hclk(hclk), .hdot(hdot), .vcnt(vcnt), .field(field), .dot_en(dot_en),
    .tick(tick), .hblank(hblank), .vblank(vblank), .frame_start(frame_start),
    .skip_dot153(pos_skip153)
  );

  wire [7:0] inidisp, bgmode, bg1sc, bg2sc, bg3sc, bg4sc, bg12nba, bg34nba, tm, ts, cgwsel;
  wire [9:0] bg1hofs, bg2hofs, bg3hofs, bg4hofs, bg1vofs, bg2vofs, bg3vofs, bg4vofs;
  wire [14:0] bg_vaddr, render_vaddr, colour;
  wire [7:0] obsel, oam_qh, mosaic;
  wire mosaic_write;
  wire [7:0] m7sel;
  wire [15:0] m7a, m7b, m7c, m7d;
  wire [12:0] m7x, m7y, m7hofs, m7vofs;
  wire [7:0] cgadsub, w12sel, w34sel, wobjsel, wh0, wh1, wh2, wh3, wbglog, wobjlog, tmw, tsw;
  wire [14:0] fixed_colour;
  wire [6:0] first_sprite;
  wire [7:0] oam_word;
  wire [4:0] oam_high;
  wire [15:0] oam_q;
  wire range_over, time_over, oam_write, vram_write;
  wire [15:0] bg_vdata;
  wire [7:0] main_index, sub_index, cg_number;
  ppu_regs u_regs (
    .clk(clk), .rst(rst), .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(rdata), .hit(hit),
    .hdot(hdot), .vcnt(vcnt), .field(field), .vblank(vblank), .overscan(overscan), .pal(pal),
    .hv_gate(hv_gate), .inidisp(inidisp), .bgmode(bgmode),
    .bg1sc(bg1sc), .bg2sc(bg2sc), .bg3sc(bg3sc), .bg4sc(bg4sc), .bg12nba(bg12nba), .bg34nba(bg34nba),
    .bg1hofs(bg1hofs), .bg2hofs(bg2hofs), .bg3hofs(bg3hofs), .bg4hofs(bg4hofs),
    .bg1vofs(bg1vofs), .bg2vofs(bg2vofs), .bg3vofs(bg3vofs), .bg4vofs(bg4vofs), .tm(tm), .ts(ts), .cgwsel(cgwsel),
    .bg_vaddr(render_vaddr), .bg_vdata(bg_vdata), .cg_raddr(cg_number), .cg_rdata(colour),
    .cgadsub(cgadsub), .fixed_colour(fixed_colour), .w12sel(w12sel), .w34sel(w34sel),
    .wobjsel(wobjsel), .wh0(wh0), .wh1(wh1), .wh2(wh2), .wh3(wh3), .wbglog(wbglog),
    .wobjlog(wobjlog), .tmw(tmw), .tsw(tsw), .mosaic(mosaic), .mosaic_write(mosaic_write),
    .m7sel(m7sel), .m7a(m7a), .m7b(m7b), .m7c(m7c), .m7d(m7d), .m7x(m7x), .m7y(m7y),
    .m7hofs(m7hofs), .m7vofs(m7vofs), .setini(setini),
    .obsel(obsel),.first_sprite(first_sprite), .obj_word(oam_word), .obj_high(oam_high),
    .obj_q(oam_q), .obj_qh(oam_qh), .obj_oam_write(oam_write), .obj_vram_write(vram_write),
    .range_over(range_over), .time_over(time_over)
  );

  // ---- sprites: they use the video memory in the dots after the backgrounds ----
  wire obj_busy;
  wire [14:0] obj_vaddr;
  wire [8:0] sprite_pixel;
  ppu_obj u_obj (
    .clk(clk), .rst(rst), .dot_en(dot_en), .hdot(hdot), .vcnt(vcnt), .overscan(overscan),
    .inidisp(inidisp), .obsel(obsel), .first_sprite(first_sprite),
    .oam_word(oam_word), .oam_high(oam_high), .oam_q(oam_q), .oam_qh(oam_qh),
    .oam_write(oam_write), .vram_write(vram_write), .vaddr(obj_vaddr), .busy(obj_busy), .vdata(bg_vdata),
    .interlace(obj_interlace), .field(field),
    .range_over(range_over), .time_over(time_over), .pixel(sprite_pixel)
  );
  wire m7_busy;
  wire [14:0] m7_vaddr;
  assign render_vaddr = obj_busy ? obj_vaddr : (m7_busy ? m7_vaddr : bg_vaddr);

  // ---- backgrounds ----
  wire slot_start;
  wire [3:0] load;
  wire [4:0] attr;
  wire [63:0] planes;
  wire hires = (bgmode[2:0] == 3'd5) || (bgmode[2:0] == 3'd6);
  wire mosaic_first;
  wire [3:0] mosaic_line;
  ppu_mosaic u_mosaic (.clk(clk), .rst(rst), .dot_en(dot_en), .hdot(hdot), .vcnt(vcnt),
    .size(mosaic[7:4]), .restart(mosaic_write), .first(mosaic_first), .voffset(mosaic_line));
  ppu_bgfetch u_bgfetch (
    .clk(clk), .rst(rst), .dot_en(dot_en), .hdot(hdot), .vcnt(vcnt), .overscan(overscan),
    .bgmode(bgmode), .bg1sc(bg1sc), .bg2sc(bg2sc), .bg3sc(bg3sc), .bg4sc(bg4sc),
    .bg12nba(bg12nba), .bg34nba(bg34nba),
    .bg1hofs(bg1hofs), .bg2hofs(bg2hofs), .bg3hofs(bg3hofs), .bg4hofs(bg4hofs),
    .bg1vofs(bg1vofs), .bg2vofs(bg2vofs), .bg3vofs(bg3vofs), .bg4vofs(bg4vofs),
    .mosaic_on(mosaic[3:0]), .mosaic_line(mosaic_line), .interlace(interlace), .field(field),
    .vaddr(bg_vaddr), .vdata(bg_vdata), .slot_start(slot_start), .load(load), .attr(attr),
    .planes(planes)
  );

  // ---- mode 7: one pixel value for each dot, for layer 1, and with EXTBG for layer 2 ----
  wire mode7 = (bgmode[2:0] == 3'd7);
  wire extbg = mode7 && setini[6];
  wire [7:0] m7_pixel;
  ppu_m7 u_m7 (.clk(clk), .rst(rst), .dot_en(dot_en), .hdot(hdot), .vcnt(vcnt), .overscan(overscan),
    .active(mode7), .m7sel(m7sel), .m7a(m7a), .m7b(m7b), .m7c(m7c), .m7d(m7d), .m7x(m7x),
    .m7y(m7y), .m7hofs(m7hofs), .m7vofs(m7vofs), .mosaic_down(mosaic[0]), .mosaic_line(mosaic_line),
    .busy(m7_busy), .vaddr(m7_vaddr), .vdata(bg_vdata), .pixel(m7_pixel));
  // mosaic across: bit 0 for layer 1, bit 1 for layer 2
  wire m7_take = dot_en && mosaic_first;
  reg [7:0] m7_held;
  always @(posedge clk) if (m7_take) m7_held <= m7_pixel;
  wire [7:0] m7_one = (mosaic[0] && !m7_take) ? m7_held : m7_pixel;
  wire [7:0] m7_two = (mosaic[1] && !m7_take) ? m7_held : m7_pixel;

  // one wire for each output: sim/vsim.py does not connect an output to one bit of a vector
  wire om1, om2, om3, om4, os1, os2, os3, os4, pr1, pr2, pr3, pr4;
  wire [3:0] opaque_main = {om4, om3, om2, om1};
  wire [3:0] opaque_sub = {os4, os3, os2, os1};
  wire [3:0] pri = {pr4, pr3, pr2, pr1};
  wire [2:0] pal1, pal2, pal3, pal4;
  wire [7:0] m1, m2, m3, m4, s1, s2, s3, s4;
  ppu_bgpix u_bg1 (.clk(clk), .dot_en(dot_en), .mosaic(mosaic[0]), .first(mosaic_first),
    .slot_start(slot_start), .load(load[0]), .attr(attr), .planes(planes),
    .hires(hires), .hdot(hdot), .fine(bg1hofs[2:0]), .opaque_main(om1), .opaque_sub(os1),
    .priority_bit(pr1), .palette(pal1), .number_main(m1), .number_sub(s1));
  ppu_bgpix u_bg2 (.clk(clk), .dot_en(dot_en), .mosaic(mosaic[1]), .first(mosaic_first),
    .slot_start(slot_start), .load(load[1]), .attr(attr), .planes(planes),
    .hires(hires), .hdot(hdot), .fine(bg2hofs[2:0]), .opaque_main(om2), .opaque_sub(os2),
    .priority_bit(pr2), .palette(pal2), .number_main(m2), .number_sub(s2));
  ppu_bgpix u_bg3 (.clk(clk), .dot_en(dot_en), .mosaic(mosaic[2]), .first(mosaic_first),
    .slot_start(slot_start), .load(load[2]), .attr(attr), .planes(planes),
    .hires(1'b0), .hdot(hdot), .fine(bg3hofs[2:0]), .opaque_main(om3), .opaque_sub(os3),
    .priority_bit(pr3), .palette(pal3), .number_main(m3), .number_sub(s3));
  ppu_bgpix u_bg4 (.clk(clk), .dot_en(dot_en), .mosaic(mosaic[3]), .first(mosaic_first),
    .slot_start(slot_start), .load(load[3]), .attr(attr), .planes(planes),
    .hires(1'b0), .hdot(hdot), .fine(bg4hofs[2:0]), .opaque_main(om4), .opaque_sub(os4),
    .priority_bit(pr4), .palette(pal4), .number_main(m4), .number_sub(s4));

  // ---- windows: for the pixel of this dot ----
  wire [8:0] x_now = hdot - 9'd22;
  wire [5:0] in_win;
  ppu_win u_win (.x(x_now[7:0]), .wh0(wh0), .wh1(wh1), .wh2(wh2), .wh3(wh3), .w12sel(w12sel),
    .w34sel(w34sel), .wobjsel(wobjsel), .wbglog(wbglog), .wobjlog(wobjlog), .in_win(in_win));
  // $212E and $212F: a window hides a layer on the main or on the sub screen
  wire [4:0] main_on = tm[4:0] & ~(tmw[4:0] & in_win[4:0]);
  wire [4:0] sub_on = ts[4:0] & ~(tsw[4:0] & in_win[4:0]);

  wire [2:0] main_layer, sub_layer;
  wire main_direct, sub_direct;
  wire [14:0] main_dcolour, sub_dcolour;
  // the layers 1 and 2 of mode 7 take the places of the tile layers
  wire [3:0] m7_opaque = {2'b00, m7_two[6:0] != 7'd0, m7_one != 8'd0};
  wire [3:0] main_opaque = mode7 ? m7_opaque : opaque_main;
  wire [3:0] sub_opaque = mode7 ? m7_opaque : opaque_sub;
  wire [3:0] layer_pri = mode7 ? {2'b00, m7_two[7], 1'b0} : pri;
  wire [2:0] first_pal = mode7 ? 3'd0 : pal1;
  wire [7:0] main_num1 = mode7 ? m7_one : m1;
  wire [7:0] main_num2 = mode7 ? {1'b0, m7_two[6:0]} : m2;
  wire [7:0] sub_num1 = mode7 ? m7_one : s1;
  wire [7:0] sub_num2 = mode7 ? {1'b0, m7_two[6:0]} : s2;

  ppu_prio u_main (.mode(bgmode[2:0]), .bg3_front(bgmode[3]), .direct_on(cgwsel[0]), .extbg(extbg), .enable(main_on),
    .opaque(main_opaque), .pri(layer_pri), .pal1(first_pal), .pal2(pal2), .pal3(pal3), .pal4(pal4),
    .num1(main_num1), .num2(main_num2), .num3(m3), .num4(m4), .sprite(sprite_pixel), .layer(main_layer), .index(main_index),
    .direct(main_direct), .direct_colour(main_dcolour));
  ppu_prio u_sub (.mode(bgmode[2:0]), .bg3_front(bgmode[3]), .direct_on(cgwsel[0]), .extbg(extbg), .enable(sub_on),
    .opaque(sub_opaque), .pri(layer_pri), .pal1(first_pal), .pal2(pal2), .pal3(pal3), .pal4(pal4),
    .num1(sub_num1), .num2(sub_num2), .num3(s3), .num4(s4), .sprite(sprite_pixel), .layer(sub_layer), .index(sub_index),
    .direct(sub_direct), .direct_colour(sub_dcolour));

  // the colour memory serves the main screen in the first clk of a dot, then the sub screen
  reg [7:0] sub_index_q;
  always @(posedge clk) if (dot_en) sub_index_q <= sub_index;
  assign cg_number = dot_en ? main_index : sub_index_q;

  ppu_math u_math (
    .clk(clk), .rst(rst), .dot_en(dot_en), .hdot(hdot), .vcnt(vcnt), .overscan(overscan),
    .inidisp(inidisp), .hires(hires || pseudo_hires), .cgwsel(cgwsel), .cgadsub(cgadsub),
    .fixed_colour(fixed_colour), .colour_window(in_win[5]), .main_obj_high(main_index[6]),
    .main_layer(main_layer), .sub_layer(sub_layer),
    .main_direct(main_direct), .main_dcolour(main_dcolour), .sub_direct(sub_direct),
    .sub_dcolour(sub_dcolour), .colour_in(colour),
    .in3d_en(in3d_en), .in3d_prio(in3d_prio), .in3d_pix(in3d_pix),
    .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_even(pix_even), .pix_odd(pix_odd),
    .pix_hires(pix_hires), .bright(bright), .dbg_layer(dbg_layer), .dbg_sub(dbg_sub)
  );
endmodule
