// board_sdram.vh - for a bench of the board top (the instance "board"): the model of its SDRAM, a
// short memory test, and the task "board_start". The system stays in reset until the bench calls
// board_start: the task waits for the end of the memory test, loads rom.hex into the chip, and lets
// the system go. Define BOARD_FAST when the clock of the bench is 4 times as fast as on the board.
// Include it before "board", and put `BOARD_PINS inside the port list of "board".
  wire sdram_clk, sdram_cke, sdram_csn, sdram_rasn, sdram_casn, sdram_wen;
  wire [1:0] sdram_ba, sdram_dqm;
  wire [12:0] sdram_a;
  wire [15:0] sdram_d;
`ifdef BOARD_FAST
  sdram_model #(.T_START(25000.0), .TRCD(5.0), .TRP(5.0), .TRAS(11.25), .TRC(17.5), .TRFC(17.5),
                .TAC(1.75), .TOH(0.625), .TREF(16000000.0), .PAGES(128)) sdram (
`else
  sdram_model #(.PAGES(128)) sdram (
`endif
    .clk(sdram_clk), .cke(sdram_cke), .cs_n(sdram_csn), .ras_n(sdram_rasn), .cas_n(sdram_casn),
    .we_n(sdram_wen), .ba(sdram_ba), .a(sdram_a), .dqm(sdram_dqm), .dq(sdram_d));

  // the switch and the SD card: off and without a card, unless the bench changes them
  reg board_switch = 1'b0;
  wire card_clk, card_mosi, card_cs_n, card_miso;
  pullup (card_miso);

  reg [7:0] board_image [0:65535];
  integer board_word;
  initial begin
    force board.sys_rst = 1'b1;
    force board.u_bist.last = 25'd1023;       // the whole chip would take minutes of simulation
  end
  task board_start;
    begin
      while (board.bist_done !== 1'b1) @(posedge board.clk_25mhz);
      if (board.bist_pass !== 1'b1) begin
        $display("FAIL: the memory test of the board");
        $fatal(1);
      end
      $readmemh("rom.hex", board_image);
      for (board_word = 0; board_word < 32768; board_word = board_word + 1)
        sdram.poke(board_word, {board_image[2 * board_word + 1], board_image[2 * board_word]});
      @(negedge board.clk_25mhz);
      force board.host_run = 1'b1;              // as after the command that starts the system
      release board.sys_rst;
    end
  endtask
`define BOARD_PINS .sdram_clk(sdram_clk), .sdram_cke(sdram_cke), .sdram_csn(sdram_csn), \
    .sdram_rasn(sdram_rasn), .sdram_casn(sdram_casn), .sdram_wen(sdram_wen), .sdram_ba(sdram_ba), \
    .sdram_a(sdram_a), .sdram_dqm(sdram_dqm), .sdram_d(sdram_d), .sw_boot(board_switch), \
    .card_clk(card_clk), .card_mosi(card_mosi), .card_cs_n(card_cs_n), .card_miso(card_miso)
