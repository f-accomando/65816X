// tb_boot.v - the start from an SD card: the board top (rtl/board/ulx3s_top.v) with switch 1 on,
// the model of its SDRAM, and the model of a card (tb/sd_model.v). The card holds the bytes of the
// file +card=<hex file> (sim/card_image.py). The boot ROM must read the image into the SDRAM, turn
// itself off, and start the ROM: the bench checks the memory, the size of the ROM, the mode, and
// keeps picture +frames=<n> after the start in the file +out=<file>, in the format of tb_snes_run.v.
// The ROM has 32 KB << +size=<code>; with +frames=0 the bench keeps no picture. With +absent=1 no
// card answers; with +spoil=1 the first byte of the image is wrong. Then the boot ROM must stay on
// and show the colour +want=<hex>. The memory test runs on a short range. The clocks of the video output
// stand: tb_video.v tests that part, and the bench runs faster.
`timescale 1ns/1ps
module tb_boot;
  localparam MOST = 129;                       // the header and 64 KB
  localparam QUIET = 1000000;                  // clocks without a step of the start: it hangs
  reg clk = 1'b0;
  always #20 clk = ~clk;                       // 25 MHz
  reg button = 1'b0;
  wire gpio0;
  wire [7:0] led;
  wire [3:0] pins;
  `include "board_sdram.vh"
  ulx3s_top board (`BOARD_PINS, .clk_25mhz(clk), .btn1(button), .led(led), .gpdi_dp(pins), .wifi_gpio0(gpio0),
                   .ftdi_txd(1'b1), .ftdi_rxd());
  reg absent = 1'b0;
  sd_model #(.BYTES(MOST * 512)) card (.sck(card_clk), .mosi(card_mosi),
                                          .cs_n(card_cs_n | absent), .miso(card_miso));

  localparam LINES = 224;
  reg [14:0] even [0:256*LINES-1];
  reg [14:0] odd [0:256*LINES-1];
  reg [3:0] br [0:256*LINES-1];
  reg [8*512-1:0] card_file, out_file;
  integer frames, want, size, sectors, spoil = 0, was_absent = 0;
  integer frame = 0, pixels = 0, i, row, col, f, quiet = 0, reads_before = 0, clocks = 0;
  reg vb_before = 1'b0, started = 1'b0;

  task fail;
    input [511:0] what;
    input integer value;
    begin
      $display("FAIL: %0s (%0d) at %0t", what, value, $time);
      $fatal(1);
    end
  endtask

  always @(card.errors) if (card.errors != 0) fail("the SD card: a broken rule", card.code);
  always @(sdram.errors) if (sdram.errors != 0) fail("the SDRAM: a broken rule", sdram.code);
  // when the card gives sector n - 1, the sectors before n - 2 are in the memory
  integer w, base;
  always @(card.reads) begin
    if (card.reads > sectors) fail("a sector more than the image has", card.reads);
    if (want < 0 && card.reads >= 3) begin
      base = (card.reads - 3) * 256;
      for (w = base; w < base + 256; w = w + 1)
        if (chip_word(w) !== {card.image[512 + 2 * w + 1], card.image[512 + 2 * w]}) fail("a word of the memory", w);
    end
  end
  // a byte for the memory must not come while the one before waits
  always @(posedge clk) begin
    if (board.sys_rst === 1'b0 && board.u_system.bus_wr === 1'b1 && board.u_system.bus_addr[15:0] === 16'h5F13
        && board.u_system.w_req === 1'b1) fail("a byte of the card is lost", card.reads);
    if (board.sys_rst === 1'b0) clocks <= clocks + 1;
    if (board.sys_rst === 1'b0 && !started) begin
      quiet <= (card.reads == reads_before) ? quiet + 1 : 0;
      reads_before <= card.reads;
      if (quiet == QUIET) fail("the start hangs after sectors", card.reads);
    end
    if (started) begin
      vb_before <= board.vblank;
      if (board.vblank && !vb_before) frame <= frame + 1;
      if (board.pix_valid && frame == frames && board.pix_y < LINES) begin
        i = board.pix_y * 256 + board.pix_x;
        even[i] <= board.pix_even;
        odd[i] <= board.pix_odd;
        br[i] <= board.bright;
        pixels <= pixels + 1;
      end
      if (board.illegal === 1'b1) fail("unknown instruction at pc", board.pc);
    end
  end

  function [15:0] chip_word;                   // the word of the model at a word address
    input integer place;
    integer key;
    begin
      key = ((place >> 9) & 3) * 8192 + ((place >> 11) & 8191);
      chip_word = (sdram.page_of[key] < 0) ? 16'hxxxx : sdram.store[sdram.page_of[key] * 512 + (place & 511)];
    end
  endfunction

  initial begin
    if (!$value$plusargs("card=%s", card_file)) card_file = "card.hex";
    if (!$value$plusargs("frames=%d", frames)) frames = 2;
    if (!$value$plusargs("size=%d", size)) size = 0;
    sectors = (64 << size) + 1;
    if (!$value$plusargs("out=%s", out_file)) out_file = "frame.out";
    if (!$value$plusargs("want=%h", want)) want = -1;
    if ($value$plusargs("absent=%d", was_absent)) absent = (was_absent != 0);
    if (!$value$plusargs("spoil=%d", spoil)) spoil = 0;
    $readmemh(card_file, card.image, 0, sectors * 512 - 1);
    if (spoil != 0) card.image[0] = card.image[0] ^ 8'h01;
    board_switch = 1'b1;
    for (i = 0; i < 256 * LINES; i = i + 1) begin
      even[i] = 15'd0; odd[i] = 15'd0; br[i] = 4'd0;
    end
    for (i = 0; i < 32768; i = i + 1) begin
      board.u_system.u_ppu.u_regs.u_vram.vram_l[i] = 8'h00;
      board.u_system.u_ppu.u_regs.u_vram.vram_h[i] = 8'h00;
    end
    for (i = 0; i < 256; i = i + 1) begin
      board.u_system.u_ppu.u_regs.u_cgram.mem[i] = 15'd0;
      board.u_system.u_ppu.u_regs.u_oam.low[i] = 16'h0000;
    end
    for (i = 0; i < 32; i = i + 1) board.u_system.u_ppu.u_regs.u_oam.high[i] = 8'h00;
    force board.clk_pix = 1'b0;                // no video output: a faster run
    force board.clk_tmds = 1'b0;
    #1;                                        // after board_sdram.vh held the system
    release board.sys_rst;
    while (board.sys_rst !== 1'b0) @(posedge clk);
    if (board.u_system.boot_on !== 1'b1) fail("the system does not start with the boot ROM", 0);

    if (want >= 0) begin                       // a start that must end with a colour
      while (board.u_system.u_ppu.u_regs.u_cgram.mem[0] !== want[14:0]) @(posedge clk);
      quiet = 0;
      repeat (20000) @(posedge clk);
      if (board.u_system.boot_on !== 1'b1) fail("the boot ROM went off", 0);
      if (board.u_system.u_ppu.u_regs.u_cgram.mem[0] !== want[14:0]) fail("the colour changed", 0);
      $display("start from a card: the colour %h after %0d clocks", want[15:0], clocks);
      $finish(0);
    end

    while (board.u_system.boot_on !== 1'b0) begin
      @(posedge clk);
      if (board.u_system.u_ppu.u_regs.u_cgram.mem[0] === 15'h001F) fail("a red screen: the card", card.reads);
      if (board.u_system.u_ppu.u_regs.u_cgram.mem[0] === 15'h03FF) fail("a yellow screen: the image", 0);
      if (board.u_system.u_ppu.u_regs.u_cgram.mem[0] === 15'h7C1F) fail("a magenta screen: a sector", card.reads);
    end
    started = 1'b1;
    if (board.u_system.boot_sized !== 1'b1 || board.u_system.rom_mask !== (22'h008000 << size) - 22'd1)
      fail("the size of the ROM", board.u_system.rom_mask);
    if (board.u_system.ext_fast !== 1'b0) fail("the ROM starts in accelerated mode", 0);
    if (card.reads != sectors) fail("sectors read", card.reads);
    for (i = 0; i < (16384 << size); i = i + 1)
      if (chip_word(i) !== {card.image[512 + 2 * i + 1], card.image[512 + 2 * i]}) fail("a word of the memory", i);
    $display("start from a card: %0d sectors in %0d clocks, the memory equals the image", card.reads, clocks);
    if (frames == 0) begin
      repeat (2000) @(posedge clk);            // the first instructions of the ROM
      $finish(0);
    end
    wait (frame == frames + 1);
    if (pixels != 256 * LINES) fail("pixels in the picture", pixels);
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
    $finish(0);
  end
  initial begin
    #1200000000;
    fail("no end: sectors read", card.reads);
  end
endmodule
