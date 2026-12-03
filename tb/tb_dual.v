// tb_dual.v - Testbench for phase F10: dual-core 65816X, mailboxes, semaphores,
// 2 KB I-cache, and 16-voice 44.1 kHz audio.
`timescale 1ns/1ps
module tb_dual;
  reg clk = 1'b0;
  always #20 clk = ~clk; // 25 MHz

  reg rst = 1'b1;
  reg ext_en = 1'b0;
  reg [23:0] addr = 24'd0;
  reg rd = 1'b0, wr = 1'b0;
  reg [7:0] wdata = 8'd0;
  wire [7:0] rdata;
  wire hit, cpu2_running, cpu2_illegal;
  wire [23:0] cpu2_pc;

  dual_core dut (
    .clk(clk), .rst(rst), .ext_en(ext_en),
    .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(rdata), .hit(hit),
    .cpu2_running(cpu2_running), .cpu2_pc(cpu2_pc), .cpu2_illegal(cpu2_illegal)
  );

  // I-cache test instance
  reg ic_inv = 1'b0, ic_rd = 1'b0, ic_fill = 1'b0;
  reg [21:0] ic_waddr = 22'd0, ic_faddr = 22'd0;
  reg [15:0] ic_fwdata = 16'd0;
  wire ic_hit;
  wire [15:0] ic_rdata;
  icache u_ic (
    .clk(clk), .rst(rst), .inv(ic_inv),
    .word_addr(ic_waddr), .rd(ic_rd), .hit(ic_hit), .rdata(ic_rdata),
    .fill_we(ic_fill), .fill_addr(ic_faddr), .fill_wdata(ic_fwdata)
  );

  // 16-voice 44.1 kHz audio check
  reg [4:0] spc_div = 5'd0;
  wire spc_en = (spc_div == 5'd20);
  always @(posedge clk) spc_div <= rst ? 5'd0 : (spc_div == 5'd20 ? 5'd0 : spc_div + 5'd1);
  wire [7:0] apu_ext_rdata;
  wire apu_ext_hit, audio_valid;
  wire [15:0] audio_l, audio_r;
  apu_top u_apu (
    .clk(clk), .rst(rst), .spc_en(spc_en), .ext_en(ext_en),
    .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(), .hit(),
    .ext_rdata(apu_ext_rdata), .ext_hit(apu_ext_hit),
    .dbg_spc_pc(), .dbg_spc_a(),
    .audio_l(audio_l), .audio_r(audio_r), .audio_valid(audio_valid)
  );

  integer fails = 0;
  integer i, val_cnt;
  reg [7:0] got;

  task bus_wr;
    input [23:0] a;
    input [7:0] d;
    begin
      @(negedge clk); addr = a; wdata = d; wr = 1'b1; rd = 1'b0;
      @(negedge clk); wr = 1'b0;
    end
  endtask

  task bus_rd;
    input [23:0] a;
    output [7:0] d;
    begin
      @(negedge clk); addr = a; rd = 1'b1; wr = 1'b0;
      @(posedge clk); #1; d = rdata;
      @(negedge clk); rd = 1'b0;
    end
  endtask

  task check;
    input ok;
    input [255:0] msg;
    begin
      if (!ok) begin
        fails = fails + 1;
        $display("FAIL: %0s", msg);
      end
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk) rst = 1'b0;

    // 1. Gated in mode 0
    bus_wr(24'h005F80, 8'h01);
    check(hit === 1'b0 && cpu2_running === 1'b0, "dual core gated in mode 0");

    // 2. I-cache miss -> fill -> hit -> inv -> miss
    @(negedge clk); ic_waddr = 22'h001234; ic_rd = 1'b1;
    @(posedge clk); #1;
    check(ic_hit === 1'b0, "icache cold miss");
    @(negedge clk); ic_rd = 1'b0; ic_fill = 1'b1; ic_faddr = 22'h001234; ic_fwdata = 16'hBEEF;
    @(negedge clk); ic_fill = 1'b0; ic_waddr = 22'h001234; ic_rd = 1'b1;
    @(posedge clk); #1;
    check(ic_hit === 1'b1 && ic_rdata === 16'hBEEF, "icache hit after fill");
    @(negedge clk); ic_rd = 1'b0; ic_inv = 1'b1;
    @(negedge clk); ic_inv = 1'b0; ic_waddr = 22'h001234; ic_rd = 1'b1;
    @(posedge clk); #1;
    check(ic_hit === 1'b0, "icache miss after inv");
    @(negedge clk); ic_rd = 1'b0;

    // 3. Enable extended mode: test semaphore test-and-set, mailbox, and Core 2 execution
    ext_en = 1'b1;
    bus_rd(24'h005F8C, got);
    check(got === 8'h00, "SEM0 initially unlocked");
    bus_rd(24'h005F8C, got);
    check(got === 8'h01, "SEM0 locked after read");
    bus_wr(24'h005F8C, 8'h00);
    bus_rd(24'h005F8C, got);
    check(got === 8'h00, "SEM0 unlocked after write 0");
    bus_wr(24'h005F8C, 8'h00);

    // Write 0xCAFEBABE to MBOX_1TO2
    bus_wr(24'h005F84, 8'hBE);
    bus_wr(24'h005F85, 8'hBA);
    bus_wr(24'h005F86, 8'hFE);
    bus_wr(24'h005F87, 8'hCA);

    // Load Core 2 program at RAM offset $000 (mapped at $F000):
    // $F000: AD 84 5F (LDA $5F84), 8D 88 5F (STA $5F88), AD 85 5F (LDA $5F85), 8D 89 5F (STA $5F89),
    //        80 FE (BRA $)
    bus_wr(24'h005F94, 8'h00); bus_wr(24'h005F95, 8'h00);
    bus_wr(24'h005F96, 8'hAD); bus_wr(24'h005F96, 8'h84); bus_wr(24'h005F96, 8'h5F);
    bus_wr(24'h005F96, 8'h8D); bus_wr(24'h005F96, 8'h88); bus_wr(24'h005F96, 8'h5F);
    bus_wr(24'h005F96, 8'hAD); bus_wr(24'h005F96, 8'h85); bus_wr(24'h005F96, 8'h5F);
    bus_wr(24'h005F96, 8'h8D); bus_wr(24'h005F96, 8'h89); bus_wr(24'h005F96, 8'h5F);
    bus_wr(24'h005F96, 8'h80); bus_wr(24'h005F96, 8'hFE);

    // Reset vector at $FFC ($FFFC): $F000
    bus_wr(24'h005F94, 8'hFC); bus_wr(24'h005F95, 8'h0F);
    bus_wr(24'h005F96, 8'h00); bus_wr(24'h005F96, 8'hF0);

    // Start Core 2 + enable 16-voice 44.1 kHz audio ($5FA0 = 3)
    bus_wr(24'h005F80, 8'h01);
    bus_wr(24'h005FA0, 8'h03);

    val_cnt = 0;
    for (i = 0; i < 1200; i = i + 1) begin
      @(posedge clk);
      if (audio_valid) val_cnt = val_cnt + 1;
    end
    check(cpu2_running === 1'b1 && cpu2_illegal === 1'b0, "Core 2 running cleanly");
    bus_rd(24'h005F88, got); check(got === 8'hBE, "MBOX_2TO1 low byte");
    bus_rd(24'h005F89, got); check(got === 8'hBA, "MBOX_2TO1 second byte");
    check(val_cnt >= 2, "44.1 kHz audio_valid pulses");

    if (fails != 0) begin
      $display("Dual/F10 test: %0d FAIL", fails);
      $fatal(1);
    end
    $display("Dual/F10 test: PASS");
    $finish;
  end
endmodule
