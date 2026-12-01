// sdram_sim.vh - for a bench of the full system built with -DSDRAM: the model of the SDRAM on the
// pins of the instance "dut", and the task "sdram_start". Include it before "dut", put
// `SDRAM_PINS inside the port list of "dut", and call sdram_start before the reset of the system
// ends. The task releases the reset of the SDRAM, loads rom.hex into the chip, and waits until the
// controller takes requests.
// The clock of these benches is 4 times as fast as on the board: each time of the chip is a quarter.
  reg mem_rst = 1'b1;
  wire mem_ready, sd_cke, sd_csn, sd_rasn, sd_casn, sd_wen, sd_dq_oe;
  wire [1:0] sd_ba, sd_dqm;
  wire [12:0] sd_a;
  wire [15:0] sd_dq_o, sd_dq;
  assign sd_dq = sd_dq_oe ? sd_dq_o : 16'bz;
  sdram_model #(.T_START(25000.0), .TRCD(5.0), .TRP(5.0), .TRAS(11.25), .TRC(17.5), .TRFC(17.5),
                .TAC(1.75), .TOH(0.625), .TREF(16000000.0), .PAGES(256)) sdram (
    .clk(~clk), .cke(sd_cke), .cs_n(sd_csn), .ras_n(sd_rasn), .cas_n(sd_casn), .we_n(sd_wen),
    .ba(sd_ba), .a(sd_a), .dqm(sd_dqm), .dq(sd_dq));

  reg [7:0] sdram_image [0:65535];
  integer sdram_word;
  task sdram_start;
    begin
      #1 $readmemh("rom.hex", sdram_image);
      for (sdram_word = 0; sdram_word < 32768; sdram_word = sdram_word + 1)
        sdram.poke(sdram_word, {sdram_image[2 * sdram_word + 1], sdram_image[2 * sdram_word]});
      repeat (4) @(posedge clk);
      mem_rst = 1'b0;
      while (mem_ready !== 1'b1) @(posedge clk);
      @(negedge clk);
    end
  endtask
  // in SNES mode, each refresh comes from the clk before, in the refresh stop of the processor
  reg sdram_window = 1'b0;
  always @(posedge clk) sdram_window <= dut.u_cpu.ref_window;
  // a refresh that the controller sends in the last clk of the accelerated mode comes to the pins
  // after the change of the mode: it is a refresh of the accelerated mode
  reg sdram_was_fast = 1'b0;
  always @(posedge clk) sdram_was_fast <= dut.ext_fast;
  always @(negedge clk)
    if (dut.rst === 1'b0 && dut.ext_fast === 1'b0 && sdram_was_fast !== 1'b1
        && {sd_csn, sd_rasn, sd_casn, sd_wen} === 4'b0001 && !sdram_window) begin
      $display("FAIL: a refresh of the SDRAM outside the refresh stop at %0t", $time);
      $fatal(1);
    end
  // and each refresh stop in SNES mode holds 9 refreshes
  integer sdram_in_window = 0;
  reg sdram_window_snes = 1'b0;
  always @(negedge clk) begin
    if (sdram_window) begin
      if ({sd_csn, sd_rasn, sd_casn, sd_wen} === 4'b0001) sdram_in_window = sdram_in_window + 1;
      sdram_window_snes = (dut.rst === 1'b0 && dut.ext_fast === 1'b0);
    end else begin
      if (sdram_window_snes && sdram_in_window != 9) begin
        $display("FAIL: %0d refreshes of the SDRAM in a refresh stop at %0t", sdram_in_window, $time);
        $fatal(1);
      end
      sdram_window_snes = 1'b0;
      sdram_in_window = 0;
    end
  end
  // each broken rule of the chip stops the bench
  always @(sdram.errors) if (sdram.errors != 0) begin
    $display("FAIL: the SDRAM: rule %0d broken at %0t", sdram.code, $time);
    $fatal(1);
  end
`define SDRAM_PINS .mem_rst(mem_rst), .mem_ready(mem_ready), .sd_cke(sd_cke), .sd_csn(sd_csn), \
    .sd_rasn(sd_rasn), .sd_casn(sd_casn), .sd_wen(sd_wen), .sd_ba(sd_ba), .sd_a(sd_a), \
    .sd_dqm(sd_dqm), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq), \
    .mt_col10(1'b0), .mt_req(1'b0), .mt_we(1'b0), .mt_addr(25'd0), .mt_len(4'd0), .mt_be(2'b00), \
    .mt_wdata(16'd0), .uart_in(1'b1), .test_status(3'b011), .autoboot(1'b0), .card_miso(1'b1)
