// ppup_top.v - Top-level Enhanced PPU ("PPU+") engine for extended mode ($5F01 = 2).
// Integrates ppup_regs, ppup_fifo, ppup_scanout, adma, ppup_shade, ppup_band, ppup_raster,
// and ppup_vertex. Inactive (gated) in modes 0 and 1.
module ppup_top (
  input clk,
  input rst,
  input ext_en,               // $5F01 == 2
  // CPU bus ($5F40-$5F7F)
  input [23:0] addr,
  input rd,
  input wr,
  input [7:0] wdata,
  output [7:0] rdata,
  output hit,
  // PPU timing & compositor interface
  input [8:0] pos_line,
  input [10:0] pos_clk,
  input pos_tick,
  input [8:0] pix_x,
  input vblank,
  output in3d_en,
  output [1:0] in3d_prio,
  output [15:0] in3d_pix,
  // SDRAM scan-out client (highest priority in mode 2)
  output scan_req,
  output [24:0] scan_addr,
  output [3:0] scan_len,
  input scan_rdy,
  input scan_rvalid,
  input [15:0] scan_rdata,
  // SDRAM ADMA + write-back client
  output p_req,
  output p_we,
  output [24:0] p_addr,
  output [3:0] p_len,
  output [1:0] p_be,
  output [15:0] p_wdata,
  input p_rdy,
  input p_wnext,
  input p_rvalid,
  input [15:0] p_rdata
);
  wire [7:0] ctrl;
  wire [23:0] fb0_addr, fb1_addr, adma_addr;
  wire adma_start, adma_busy;
  wire [15:0] clear_col, outline_col, fog_col;
  wire [7:0] outline_z, fog_start;
  wire toon_we, pal_we;
  wire [4:0] toon_waddr, toon_wdata;
  wire [7:0] pal_waddr;
  wire [14:0] pal_wdata;
  wire [1:0] prio_slot;
  wire reg_fifo_wr;
  wire [15:0] reg_fifo_wdata;

  wire raster_busy, fifo_full, fifo_empty, frame_done;
  reg front_buf;
  reg vblank_q;
  wire vblank_rise = vblank && !vblank_q;

  wire [23:0] front_fb = front_buf ? fb1_addr : fb0_addr;
  wire [23:0] back_fb  = front_buf ? fb0_addr : fb1_addr;

  always @(posedge clk) begin
    if (rst || !ext_en) begin
      front_buf <= 1'b0;
      vblank_q <= 1'b0;
    end else begin
      vblank_q <= vblank;
      if (vblank_rise && (frame_done || ctrl[7])) front_buf <= ~front_buf;
    end
  end

  ppup_regs u_regs (
    .clk(clk), .rst(rst), .ext_en(ext_en),
    .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(rdata), .hit(hit),
    .busy(raster_busy), .fifo_full(fifo_full), .fifo_empty(fifo_empty),
    .frame_done(frame_done), .front_buf(front_buf), .adma_busy(adma_busy),
    .ctrl(ctrl), .fb0_addr(fb0_addr), .fb1_addr(fb1_addr),
    .adma_addr(adma_addr), .adma_start(adma_start),
    .clear_col(clear_col), .outline_col(outline_col), .outline_z(outline_z),
    .toon_we(toon_we), .toon_waddr(toon_waddr), .toon_wdata(toon_wdata),
    .fog_col(fog_col), .fog_start(fog_start),
    .pal_we(pal_we), .pal_waddr(pal_waddr), .pal_wdata(pal_wdata),
    .prio_slot(prio_slot), .fifo_wr(reg_fifo_wr), .fifo_wdata(reg_fifo_wdata)
  );

  wire adma_fifo_wr;
  wire [15:0] adma_fifo_wdata;
  wire fifo_rd;
  wire [15:0] fifo_rdata;
  wire fifo_wr = reg_fifo_wr || adma_fifo_wr;
  wire [15:0] fifo_wdata = adma_fifo_wr ? adma_fifo_wdata : reg_fifo_wdata;

  ppup_fifo u_fifo (
    .clk(clk), .rst(rst || !ext_en),
    .wr(fifo_wr), .wdata(fifo_wdata),
    .rd(fifo_rd), .rdata(fifo_rdata),
    .full(fifo_full), .empty(fifo_empty), .count()
  );

  assign in3d_en = ext_en && ctrl[0];
  assign in3d_prio = prio_slot;

  ppup_scanout u_scanout (
    .clk(clk), .rst(rst), .enable(in3d_en), .fb_base(front_fb),
    .pos_line(pos_line), .pos_clk(pos_clk), .pos_tick(pos_tick), .pix_x(pix_x),
    .pix_out(in3d_pix),
    .mp_req(scan_req), .mp_addr(scan_addr), .mp_len(scan_len),
    .mp_rdy(scan_rdy), .mp_rvalid(scan_rvalid), .mp_rdata(scan_rdata)
  );

  // Internal arbitration on p_* port between ADMA (higher) and band write-back
  wire adma_req, adma_we;
  wire [24:0] adma_mp_addr;
  wire [3:0] adma_len;
  wire [1:0] adma_be;
  wire [15:0] adma_wdata;

  wire wb_req, wb_we;
  wire [24:0] wb_addr;
  wire [3:0] wb_len;
  wire [1:0] wb_be;
  wire [15:0] wb_wdata;

  reg p_owner; // 0 = adma, 1 = wb
  wire p_sel = adma_req ? 1'b0 : wb_req ? 1'b1 : 1'b0;
  assign p_req   = p_sel ? wb_req   : adma_req;
  assign p_we    = p_sel ? wb_we    : adma_we;
  assign p_addr  = p_sel ? wb_addr  : adma_mp_addr;
  assign p_len   = p_sel ? wb_len   : adma_len;
  assign p_be    = p_sel ? wb_be    : adma_be;
  assign p_wdata = p_wnext ? (p_owner ? wb_wdata : adma_wdata) : (p_sel ? wb_wdata : adma_wdata);

  always @(posedge clk) begin
    if (rst) p_owner <= 1'b0;
    else if (p_req && p_rdy) p_owner <= p_sel;
  end

  adma u_adma (
    .clk(clk), .rst(rst), .enable(ext_en),
    .start(adma_start), .start_addr(adma_addr), .busy(adma_busy),
    .fifo_wr(adma_fifo_wr), .fifo_wdata(adma_fifo_wdata), .fifo_full(fifo_full),
    .mp_req(adma_req), .mp_we(adma_we), .mp_addr(adma_mp_addr), .mp_len(adma_len),
    .mp_be(adma_be), .mp_wdata(adma_wdata),
    .mp_rdy((!p_sel) && p_rdy), .mp_rvalid((!p_owner) && p_rvalid), .mp_rdata(p_rdata)
  );

  wire [14:0] sh_base_col, sh_out_col;
  wire [7:0] sh_intensity, sh_z_hi;

  ppup_shade u_shade (
    .clk(clk), .rst(rst),
    .toon_we(toon_we), .toon_waddr(toon_waddr), .toon_wdata(toon_wdata),
    .toon_en(ctrl[2]), .fog_en(ctrl[5]),
    .fog_col(fog_col[14:0]), .fog_start(fog_start),
    .base_col(sh_base_col), .intensity(sh_intensity), .z_hi(sh_z_hi),
    .out_col(sh_out_col)
  );

  wire clr_start, clr_busy, px_wr, px_busy, wb_start, wb_busy;
  wire [7:0] px_x, px_oid, band_y;
  wire [3:0] px_y;
  wire [15:0] px_z, px_col;

  ppup_band u_band (
    .clk(clk), .rst(rst),
    .clr_start(clr_start), .clear_col(clear_col), .clr_busy(clr_busy),
    .px_wr(px_wr), .px_x(px_x), .px_y(px_y), .px_z(px_z), .px_col(px_col), .px_oid(px_oid),
    .px_busy(px_busy),
    .wb_start(wb_start), .fb_base(back_fb), .band_y(band_y),
    .outline_en(ctrl[1]), .outline_col(outline_col), .outline_z(outline_z), .wb_busy(wb_busy),
    .mp_req(wb_req), .mp_we(wb_we), .mp_addr(wb_addr), .mp_len(wb_len),
    .mp_be(wb_be), .mp_wdata(wb_wdata),
    .mp_rdy(p_sel && p_rdy), .mp_wnext(p_owner && p_wnext)
  );

  ppup_raster u_raster (
    .clk(clk), .rst(rst), .enable(ext_en),
    .fifo_empty(fifo_empty), .fifo_rdata(fifo_rdata), .fifo_rd(fifo_rd),
    .clr_start(clr_start), .clr_busy(clr_busy),
    .px_wr(px_wr), .px_x(px_x), .px_y(px_y), .px_z(px_z), .px_col(px_col), .px_oid(px_oid),
    .px_busy(px_busy),
    .wb_start(wb_start), .wb_busy(wb_busy), .band_y(band_y),
    .frame_done(frame_done), .busy(raster_busy),
    .sh_base_col(sh_base_col), .sh_intensity(sh_intensity), .sh_z_hi(sh_z_hi),
    .sh_out_col(sh_out_col)
  );
endmodule
