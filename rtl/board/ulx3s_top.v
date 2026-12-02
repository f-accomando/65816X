// ulx3s_top.v - the system on the ULX3S board with the LFE5U-85F (phases F1b and P14). The system
// runs on the 25 MHz oscillator, and the cartridge is in the SDRAM of the board. The picture goes to
// the HDMI connector as DVI signals of 640 x 480 (rtl/video/). It has no controllers. After the
// start, a test of the SDRAM runs (sdram_bist.v). Then a computer loads a ROM through the USB serial
// port and starts the system (sim/host_load.py, rtl/host_port.v).
// With switch 1 of the board on at the power-up, the system starts at once from the SD card: the
// boot ROM reads the ROM into the SDRAM (rtl/boot_unit.v, tests/boot.asm). A computer on the USB
// serial port can still stop it and load another ROM.
//   sw_boot  switch 1: on = start from the SD card (read at the power-up)
//   btn1     reset while it is pressed
//   led 7    an unknown instruction
//   led 6    the vertical blank
//   led 5    a line of the picture was shown before the console drew it
//   led 4    the console wrote into a line that the screen showed
//   led 3    the video output follows the frames of the console
//   led 2    the test of the SDRAM is over
//   led 1    each word of the SDRAM came back
//   led 0    the SDRAM holds 64 MB (else 32 MB)
// Not run on a board.
module ulx3s_top (
  input clk_25mhz,
  input btn1,
  output [7:0] led,
  output [3:0] gpdi_dp,         // blue, green, red, clock; the other wire of each pair follows
  output sdram_clk,
  output sdram_cke,
  output sdram_csn,
  output sdram_rasn,
  output sdram_casn,
  output sdram_wen,
  output [1:0] sdram_ba,
  output [12:0] sdram_a,
  output [1:0] sdram_dqm,
  inout [15:0] sdram_d,
  input ftdi_txd,               // the USB serial port: from the computer
  output ftdi_rxd,              // to the computer
  input sw_boot,
  output card_clk,              // the SD card in its SPI mode: clock, data to the card,
  output card_mosi,             // selection, data from the card
  output card_cs_n,
  input card_miso,
  output [3:0] audio_l,
  output [3:0] audio_r,
  output wifi_gpio0
);
  // high: the second processor of the board does not take the board over
  assign wifi_gpio0 = 1'b1;

  // the reset lasts 128 clocks after the start and after the button
  reg [1:0] button = 2'b00;
  reg [7:0] count = 8'd0;
  always @(posedge clk_25mhz) begin
    button <= {button[0], btn1};
    if (button[1]) count <= 8'd0;
    else if (!count[7]) count <= count + 8'd1;
  end
  wire rst = !count[7];

  // the memory keeps its own reset: the button does not stop its refresh or its test again
  reg [7:0] power = 8'd0;
  always @(posedge clk_25mhz) if (!power[7]) power <= power + 8'd1;
  wire mem_rst = !power[7];
  // the switch of the start from the card, held from the end of the reset of the memory
  reg [1:0] turned = 2'b00;
  reg autoboot = 1'b0;
  always @(posedge clk_25mhz) begin
    turned <= {turned[0], sw_boot};
    if (mem_rst) autoboot <= turned[1];
  end
  // the system starts when the test of the memory is over
  wire bist_done, bist_pass, bist_wide;
  wire host_run;
  wire sys_rst = rst || !bist_done || !host_run;

  wire [15:0] pc, a, x, y;
  wire vblank, illegal, pix_valid, pix_hires;
  wire [8:0] pix_x, pix_y;
  wire [14:0] pix_even, pix_odd;
  wire [3:0] bright;
  wire frame_start, field, interlace, overscan;
  wire [15:0] dsp_audio_l, dsp_audio_r;
  wire dsp_audio_valid;
  // the master clock of the console, 21.47727 MHz: 25 MHz * 3689767234 / 2^32. The processor,
  // the DMA, and the HDMA count it too.
  wire mce;
  mclk_nco u_nco (.clk(clk_25mhz), .rst(sys_rst), .step(32'd3689767234), .mce(mce));

  wire mem_ready, sd_cke, sd_csn, sd_rasn, sd_casn, sd_wen, sd_dq_oe;
  wire [1:0] sd_ba, sd_dqm;
  wire [12:0] sd_a;
  wire [15:0] sd_dq_o, sd_dq_i;
  wire mt_col10, mt_req, mt_we, mt_rdy, mt_wnext, mt_rvalid;
  wire [24:0] mt_addr;
  wire [3:0] mt_len;
  wire [1:0] mt_be;
  wire [15:0] mt_wdata, mt_rdata;

  sdram_bist u_bist (
    .clk(clk_25mhz), .rst(mem_rst), .ready(mem_ready), .last(25'h1FFFFFF), .col10(mt_col10),
    .done(bist_done), .pass(bist_pass), .wide(bist_wide), .req(mt_req), .we(mt_we), .addr(mt_addr),
    .len(mt_len), .be(mt_be), .wdata(mt_wdata), .rdy(mt_rdy), .wnext(mt_wnext), .rvalid(mt_rvalid),
    .rdata(mt_rdata)
  );
  sdram_phy_ecp5 u_sdram (
    .clk(clk_25mhz), .cke(sd_cke), .csn(sd_csn), .rasn(sd_rasn), .casn(sd_casn), .wen(sd_wen),
    .ba(sd_ba), .a(sd_a), .dqm(sd_dqm), .dq_o(sd_dq_o), .dq_oe(sd_dq_oe), .dq_i(sd_dq_i),
    .sdram_clk(sdram_clk), .sdram_cke(sdram_cke), .sdram_csn(sdram_csn), .sdram_rasn(sdram_rasn),
    .sdram_casn(sdram_casn), .sdram_wen(sdram_wen), .sdram_ba(sdram_ba), .sdram_a(sdram_a),
    .sdram_dqm(sdram_dqm), .sdram_d(sdram_d)
  );

  snes_plus_top u_system (
    .mem_rst(mem_rst), .mem_ready(mem_ready), .sd_cke(sd_cke), .sd_csn(sd_csn), .sd_rasn(sd_rasn),
    .sd_casn(sd_casn), .sd_wen(sd_wen), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
    .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i), .mt_col10(mt_col10), .mt_req(mt_req),
    .mt_we(mt_we), .mt_addr(mt_addr), .mt_len(mt_len), .mt_be(mt_be), .mt_wdata(mt_wdata),
    .mt_rdy(mt_rdy), .mt_wnext(mt_wnext), .mt_rvalid(mt_rvalid), .mt_rdata(mt_rdata),
    .uart_in(ftdi_txd), .uart_out(ftdi_rxd), .test_status({bist_wide, bist_pass, bist_done}),
    .host_run(host_run), .autoboot(autoboot), .card_clk(card_clk),
    .card_mosi(card_mosi), .card_cs_n(card_cs_n), .card_miso(card_miso), .clk(clk_25mhz), .rst(sys_rst), .mce(mce), .dbg_pc(pc), .dbg_a(a), .dbg_x(x), .dbg_y(y), .dbg_vblank(vblank),
    .dbg_illegal(illegal), .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_even(pix_even),
    .pix_odd(pix_odd), .pix_hires(pix_hires), .bright(bright), .vid_frame_start(frame_start),
    .vid_field(field), .vid_interlace(interlace), .vid_overscan(overscan),
    .audio_l(dsp_audio_l), .audio_r(dsp_audio_r), .audio_valid(dsp_audio_valid)
  );

  // ---- the video output, with its own clocks
  wire clk_tmds, clk_pix, pll_locked;
  pll_video u_pll (.clk_25mhz(clk_25mhz), .clk_tmds(clk_tmds), .clk_pix(clk_pix), .locked(pll_locked));
  // the video output stays in reset until the PLL is locked
  reg [2:0] video_reset = 3'b111;
  always @(posedge clk_pix) video_reset <= {video_reset[1:0], rst || !pll_locked};
  wire vrst = video_reset[2];

  wire vid_de, vid_hsync, vid_vsync, vid_locked, lost, late;
  wire [14:0] vid_colour;
  wire [3:0] vid_bright;
  vid_top u_video (
    .clk(clk_25mhz), .rst(rst), .pix_valid(pix_valid), .pix_x(pix_x[7:0]), .pix_y(pix_y[7:0]),
    .pix_even(pix_even), .pix_odd(pix_odd), .bright(bright), .frame_start(frame_start), .field(field),
    .interlace(interlace), .overscan(overscan), .lost(lost), .vclk(clk_pix), .vrst(vrst), .pal(1'b0),
    .vid_de(vid_de), .vid_hsync(vid_hsync), .vid_vsync(vid_vsync), .vid_colour(vid_colour),
    .vid_bright(vid_bright), .vid_locked(vid_locked), .late(late)
  );

  wire [9:0] tmds_red, tmds_green, tmds_blue;
  vid_dvi u_dvi (.clk(clk_pix), .rst(vrst), .de(vid_de), .hsync(vid_hsync), .vsync(vid_vsync),
                 .colour(vid_colour), .bright(vid_bright), .red(tmds_red), .green(tmds_green),
                 .blue(tmds_blue));
  hdmi_phy_ecp5 u_phy (.clk_pix(clk_pix), .clk_tmds(clk_tmds), .red(tmds_red), .green(tmds_green),
                       .blue(tmds_blue), .pins(gpdi_dp));

  audio_dac u_dac_l (.clk(clk_25mhz), .rst(sys_rst), .sample(dsp_audio_l), .dac(audio_l));
  audio_dac u_dac_r (.clk(clk_25mhz), .rst(sys_rst), .sample(dsp_audio_r), .dac(audio_r));

  assign led = {illegal, vblank, late, lost, vid_locked, bist_done, bist_pass, bist_wide};
endmodule
