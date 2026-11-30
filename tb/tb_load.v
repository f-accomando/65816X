// tb_load.v - the demo ROM from the computer to the picture: the board top (rtl/board/ulx3s_top.v)
// with the model of its SDRAM. The memory test runs on a short range. The bench then sends the
// bytes of the file +send=<file> on the serial line (sim/load_run.py makes them with the commands
// of sim/host_load.py), takes one 'K' for each of +answers=<n> commands, and keeps picture
// +frames=<n> after the start in the file +out=<file>, in the format of tb_snes_run.v.
// The line runs at 4 clocks a bit here (25 on the board).
`timescale 1ns/1ps
module tb_load;
  localparam BIT = 4;
  reg clk = 1'b0;
  always #20 clk = ~clk;                       // 25 MHz
  reg button = 1'b0, line = 1'b1;
  wire back, gpio0;
  wire [7:0] led;
  wire [3:0] pins;
  `include "board_sdram.vh"
  ulx3s_top board (`BOARD_PINS, .clk_25mhz(clk), .btn1(button), .led(led), .gpdi_dp(pins), .wifi_gpio0(gpio0),
                   .ftdi_txd(line), .ftdi_rxd(back));

  localparam LINES = 224;
  reg [14:0] even [0:256*LINES-1];
  reg [14:0] odd [0:256*LINES-1];
  reg [3:0] br [0:256*LINES-1];
  reg [8*512-1:0] send_file, out_file;
  integer frames, answers, got_answers = 0, bytes = 0;
  integer frame = 0, pixels = 0, i, row, col, f, source, value, started = 0, j;
  reg vb_before = 1'b0;
  reg [7:0] shift;

  initial forever begin                       // the answers of the board
    @(negedge back);
    repeat (BIT + BIT / 2) @(posedge clk);
    for (j = 0; j < 8; j = j + 1) begin
      shift[j] = back;
      repeat (BIT) @(posedge clk);
    end
    if (shift !== "K") begin
      $display("FAIL: the board answered %h after %0d bytes", shift, bytes);
      $fatal(1);
    end
    got_answers = got_answers + 1;
  end

  task put;
    input [7:0] byte_out;
    integer k;
    begin
      line = 1'b0;
      repeat (BIT) @(posedge clk);
      for (k = 0; k < 8; k = k + 1) begin
        line = byte_out[k];
        repeat (BIT) @(posedge clk);
      end
      line = 1'b1;
      repeat (BIT) @(posedge clk);
    end
  endtask

  always @(posedge clk) begin
    if (started && board.sys_rst === 1'b0) begin
      vb_before <= board.vblank;
      if (board.vblank && !vb_before) frame <= frame + 1;
      if (board.pix_valid && frame == frames && board.pix_y < LINES) begin
        i = board.pix_y * 256 + board.pix_x;
        even[i] <= board.pix_even;
        odd[i] <= board.pix_odd;
        br[i] <= board.bright;
        pixels <= pixels + 1;
      end
      if (board.illegal === 1'b1) begin
        $display("FAIL: unknown instruction at pc = %h", board.pc);
        $fatal(1);
      end
    end
  end

  initial begin
    if (!$value$plusargs("send=%s", send_file)) send_file = "send.hex";
    if (!$value$plusargs("answers=%d", answers)) answers = 0;
    if (!$value$plusargs("frames=%d", frames)) frames = 1;
    if (!$value$plusargs("out=%s", out_file)) out_file = "frame.out";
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
    #1;                                   // after board_sdram.vh held the system
    force board.u_system.u_mem.host_divider = 8'd4;
    // the system stays in reset until the computer starts it
    release board.sys_rst;
    while (board.bist_done !== 1'b1) @(posedge clk);
    // the chip starts with zeros where the ROM goes: the program does not send blocks of zeros
    for (i = 0; i < 32768; i = i + 1) sdram.poke(i, 16'h0000);
    repeat (100) @(posedge clk);
    if (board.sys_rst !== 1'b1) begin
      $display("FAIL: the system runs before the computer starts it");
      $fatal(1);
    end
    source = $fopen(send_file, "r");
    while ($fscanf(source, "%h", value) == 1) begin
      put(value[7:0]);
      bytes = bytes + 1;
    end
    started = 1;
    wait (got_answers == answers);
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
    $display("picture %0d of the loaded ROM: %0d bytes sent, %0d answers", frames, bytes, got_answers);
    $finish(0);
  end
  initial begin
    #2000000000;
    $display("FAIL: no picture: %0d bytes sent, %0d of %0d answers, frame %0d", bytes, got_answers, answers, frame);
    $fatal(1);
  end
endmodule
