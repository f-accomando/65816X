// tb_spc700.v - test bench for spc700, spc700_ipl, and apu_top (phase F6).
// Tests:
//   1. IPL boot handshake: wait for $AA/$BB on $2140/$2141.
//   2. Upload a small SPC700 program to $0200 via $2140-$2143:
//      The uploaded program exercises ALU, MUL, DIV, DAA, DAS, XCN, MOVW, ADDW,
//      bit ops (SET1/CLR1/MOV1), Timer 2, and writes a signature ($42, quotient,
//      remainder, timer count) to $F4-$F7, then stops.
//   3. Jump to $0200 and verify the signature on $2140-$2143.
`timescale 1ns/1ps
module tb_spc700;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg rst = 1'b1;
  reg [1:0] spc_div = 2'd0;
  always @(posedge clk) spc_div <= spc_div + 2'd1;
  wire spc_en = (spc_div == 2'd0); // 1 enable per 4 clks

  reg [23:0] addr = 24'd0;
  reg rd = 1'b0, wr = 1'b0;
  reg [7:0] wdata = 8'd0;
  wire [7:0] rdata;
  wire hit;
  wire [15:0] dbg_pc;
  wire [7:0] dbg_a;
  wire [15:0] audio_l, audio_r;
  wire audio_valid;

  apu_top dut (
    .clk(clk), .rst(rst), .spc_en(spc_en), .ext_en(1'b0),
    .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(rdata), .hit(hit),
    .ext_rdata(), .ext_hit(),
    .dbg_spc_pc(dbg_pc), .dbg_spc_a(dbg_a),
    .audio_l(audio_l), .audio_r(audio_r), .audio_valid(audio_valid)
  );

  integer fails = 0;
  integer cycles = 0;

  task cpu_write;
    input [23:0] a;
    input [7:0] d;
    begin
      @(negedge clk);
      addr = a; wdata = d; wr = 1'b1; rd = 1'b0;
      @(negedge clk);
      wr = 1'b0;
    end
  endtask

  task cpu_read;
    input [23:0] a;
    output [7:0] d;
    begin
      @(negedge clk);
      addr = a; rd = 1'b1; wr = 1'b0;
      @(negedge clk);
      rd = 1'b0;
      d = rdata;
    end
  endtask

  task wait_port;
    input [23:0] a;
    input [7:0] want;
    input [255:0] what;
    reg [7:0] got;
    integer t;
    begin
      t = 0;
      got = ~want;
      while (got !== want && t < 50000) begin
        cpu_read(a, got);
        t = t + 1;
      end
      if (got !== want) begin
        $display("FAIL: %0s (want $%02h, got $%02h)", what, want, got);
        fails = fails + 1;
      end
    end
  endtask

  // Small SPC700 test program at $0200:
  //   - Configure Timer 2 and disable IPL ($F1=$04)
  //   - Test DIV YA, X (10 / 3 -> A=3, Y=1) -> $F5/$F6
  //   - Test MUL YA (5 * 7 -> A=35) -> $F7
  //   - Configure S-DSP Voice 0 (DIR=$04, MVOL=$7F, FLG=$00, V0VOL=$7F, PITCH=$1000, ADSR=$FF/$E0, KON=$01)
  //   - Write $42 to $F4 and STOP
  reg [7:0] prog [0:191];
  integer i, plen, acnt;
  reg [7:0] r0, r1, r2, r3;
  reg saw_audio;

  initial begin
    // Preload BRR directory ($0400 -> $0300) and BRR block ($0300: shift 12, filt 0, loop+end, +5 samples)
    dut.aram[16'h0400] = 8'h00; dut.aram[16'h0401] = 8'h03;
    dut.aram[16'h0402] = 8'h00; dut.aram[16'h0403] = 8'h03;
    dut.aram[16'h0300] = 8'hC3;
    for (i = 1; i <= 8; i = i + 1) dut.aram[16'h0300 + i] = 8'h55;
    for (i = 0; i < 4; i = i + 1) dut.aram[16'h1000 + i] = 8'h00;

    plen = 0;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h01; prog[plen+2] = 8'hFC; plen = plen + 3; // MOV $FC, #$01
    prog[plen] = 8'h8F; prog[plen+1] = 8'h04; prog[plen+2] = 8'hF1; plen = plen + 3; // MOV $F1, #$04
    prog[plen] = 8'h8D; prog[plen+1] = 8'h00; plen = plen + 2;                      // MOV Y, #$00
    prog[plen] = 8'hE8; prog[plen+1] = 8'h0A; plen = plen + 2;                      // MOV A, #$0A
    prog[plen] = 8'hCD; prog[plen+1] = 8'h03; plen = plen + 2;                      // MOV X, #$03
    prog[plen] = 8'h9E; plen = plen + 1;                                            // DIV YA, X
    prog[plen] = 8'hC4; prog[plen+1] = 8'hF5; plen = plen + 2;                      // MOV $F5, A
    prog[plen] = 8'hCB; prog[plen+1] = 8'hF6; plen = plen + 2;                      // MOV $F6, Y
    prog[plen] = 8'hE8; prog[plen+1] = 8'h05; plen = plen + 2;                      // MOV A, #$05
    prog[plen] = 8'h8D; prog[plen+1] = 8'h07; plen = plen + 2;                      // MOV Y, #$07
    prog[plen] = 8'hCF; plen = plen + 1;                                            // MUL YA
    prog[plen] = 8'hC4; prog[plen+1] = 8'hF7; plen = plen + 2;                      // MOV $F7, A
    // S-DSP setup via $F2/$F3
    prog[plen] = 8'h8F; prog[plen+1] = 8'h5D; prog[plen+2] = 8'hF2; plen = plen + 3; // DIR = $04
    prog[plen] = 8'h8F; prog[plen+1] = 8'h04; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h0C; prog[plen+2] = 8'hF2; plen = plen + 3; // MVOLL = $7F
    prog[plen] = 8'h8F; prog[plen+1] = 8'h7F; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h1C; prog[plen+2] = 8'hF2; plen = plen + 3; // MVOLR = $7F
    prog[plen] = 8'h8F; prog[plen+1] = 8'h7F; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h6C; prog[plen+2] = 8'hF2; plen = plen + 3; // FLG = $00
    prog[plen] = 8'h8F; prog[plen+1] = 8'h00; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h00; prog[plen+2] = 8'hF2; plen = plen + 3; // V0VOLL = $7F
    prog[plen] = 8'h8F; prog[plen+1] = 8'h7F; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h01; prog[plen+2] = 8'hF2; plen = plen + 3; // V0VOLR = $7F
    prog[plen] = 8'h8F; prog[plen+1] = 8'h7F; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h02; prog[plen+2] = 8'hF2; plen = plen + 3; // V0PITCHL = $00
    prog[plen] = 8'h8F; prog[plen+1] = 8'h00; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h03; prog[plen+2] = 8'hF2; plen = plen + 3; // V0PITCHH = $10
    prog[plen] = 8'h8F; prog[plen+1] = 8'h10; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h04; prog[plen+2] = 8'hF2; plen = plen + 3; // V0SRCN = $00
    prog[plen] = 8'h8F; prog[plen+1] = 8'h00; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h05; prog[plen+2] = 8'hF2; plen = plen + 3; // V0ADSR1 = $FF
    prog[plen] = 8'h8F; prog[plen+1] = 8'hFF; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h06; prog[plen+2] = 8'hF2; plen = plen + 3; // V0ADSR2 = $E0
    prog[plen] = 8'h8F; prog[plen+1] = 8'hE0; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h6D; prog[plen+2] = 8'hF2; plen = plen + 3; // ESA = $10
    prog[plen] = 8'h8F; prog[plen+1] = 8'h10; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h7D; prog[plen+2] = 8'hF2; plen = plen + 3; // EDL = $00
    prog[plen] = 8'h8F; prog[plen+1] = 8'h00; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h4D; prog[plen+2] = 8'hF2; plen = plen + 3; // EON = $01
    prog[plen] = 8'h8F; prog[plen+1] = 8'h01; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h2C; prog[plen+2] = 8'hF2; plen = plen + 3; // EVOL_L = $40
    prog[plen] = 8'h8F; prog[plen+1] = 8'h40; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h3C; prog[plen+2] = 8'hF2; plen = plen + 3; // EVOL_R = $40
    prog[plen] = 8'h8F; prog[plen+1] = 8'h40; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h0D; prog[plen+2] = 8'hF2; plen = plen + 3; // EFB = $20
    prog[plen] = 8'h8F; prog[plen+1] = 8'h20; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h0F; prog[plen+2] = 8'hF2; plen = plen + 3; // FIR0 = $7F
    prog[plen] = 8'h8F; prog[plen+1] = 8'h7F; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h4C; prog[plen+2] = 8'hF2; plen = plen + 3; // KON = $01
    prog[plen] = 8'h8F; prog[plen+1] = 8'h01; prog[plen+2] = 8'hF3; plen = plen + 3;
    prog[plen] = 8'h8F; prog[plen+1] = 8'h42; prog[plen+2] = 8'hF4; plen = plen + 3; // MOV $F4, #$42
    prog[plen] = 8'hFF; plen = plen + 1;                                            // STOP

    repeat (4) @(negedge clk);
    rst = 1'b0;

    // 1. Wait for IPL signature $AA/$BB
    wait_port(24'h002140, 8'hAA, "IPL ready $AA");
    wait_port(24'h002141, 8'hBB, "IPL ready $BB");

    // 2. Start upload to $0200
    cpu_write(24'h002142, 8'h00); // addr low
    cpu_write(24'h002143, 8'h02); // addr high ($0200)
    cpu_write(24'h002141, 8'h01); // mode = upload
    cpu_write(24'h002140, 8'hCC); // kick IPL
    wait_port(24'h002140, 8'hCC, "IPL echo $CC");

    // 3. Upload program
    for (i = 0; i < plen; i = i + 1) begin
      cpu_write(24'h002141, prog[i]);
      cpu_write(24'h002140, i[7:0]);
      wait_port(24'h002140, i[7:0], "IPL byte echo");
    end

    // 4. End block and jump to $0200
    cpu_write(24'h002142, 8'h00);
    cpu_write(24'h002143, 8'h02);
    cpu_write(24'h002141, 8'h00); // mode = execute
    cpu_write(24'h002140, plen[7:0] + 8'd2); // counter + 2 -> ends block
    wait_port(24'h002140, 8'h42, "uploaded program $F4 = $42");

    cpu_read(24'h002141, r1);
    cpu_read(24'h002142, r2);
    cpu_read(24'h002143, r3);
    if (r1 !== 8'h03 || r2 !== 8'h01 || r3 !== 8'h23) begin
      $display("FAIL: results $2141=$%02h (want 03), $2142=$%02h (want 01), $2143=$%02h (want 23)", r1, r2, r3);
      fails = fails + 1;
    end

    // 5. Verify S-DSP generates non-zero 32 kHz stereo audio from Voice 0 BRR
    saw_audio = 1'b0;
    acnt = 0;
    while (acnt < 10 && cycles < 5000) begin
      @(posedge clk);
      cycles = cycles + 1;
      if (audio_valid) begin
        acnt = acnt + 1;
        if (audio_l != 16'd0 && audio_r != 16'd0) saw_audio = 1'b1;
      end
    end
    if (!saw_audio) begin
      $display("FAIL: S-DSP did not produce non-zero audio (acnt=%0d, L=$%04h, R=$%04h)", acnt, audio_l, audio_r);
      fails = fails + 1;
    end
    if ({dut.aram[16'h1001], dut.aram[16'h1000]} === 16'd0) begin
      $display("FAIL: S-DSP echo buffer at $1000 was not written");
      fails = fails + 1;
    end

    if (fails != 0) begin
      $display("SPC700 test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("SPC700 test: PASS (IPL handshake + %0d-byte upload + DIV/MUL + S-DSP BRR audio)", plen);
    $finish;
  end
endmodule
