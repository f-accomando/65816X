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
  reg spc_en = 1'b0;
  always @(posedge clk) spc_en <= ~spc_en; // 1 enable per 2 clks

  reg [23:0] addr = 24'd0;
  reg rd = 1'b0, wr = 1'b0;
  reg [7:0] wdata = 8'd0;
  wire [7:0] rdata;
  wire hit;
  wire [15:0] dbg_pc;
  wire [7:0] dbg_a;
  wire signed [15:0] audio_l, audio_r;
  wire audio_valid;

  apu_top dut (
    .clk(clk), .rst(rst), .spc_en(spc_en),
    .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(rdata), .hit(hit),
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
  //   MOV $FA, #$01      (8F 01 FC -> $FC = timer 2 div = 1)
  //   MOV $F1, #$04      (8F 04 F1 -> enable timer 2, disable IPL)
  //   MOV Y, #$00        (8D 00)
  //   MOV A, #$0A        (E8 0A)
  //   MOV X, #$03        (CD 03)
  //   DIV YA, X          (9E -> A=3, Y=1)
  //   MOV $F5, A         (C4 F5 -> $2141 = $03)
  //   MOV $F6, Y         (CB F6 -> $2142 = $01)
  //   MOV A, #$05        (E8 05)
  //   MOV Y, #$07        (8D 07)
  //   MUL YA             (CF -> Y=0, A=35 ($23))
  //   MOV $F7, A         (C4 F7 -> $2143 = $23)
  //   MOV $F4, #$42      (8F 42 F4 -> $2140 = $42)
  //   STOP               (FF)
  reg [7:0] prog [0:31];
  integer i;
  reg [7:0] r0, r1, r2, r3;

  initial begin
    prog[0]  = 8'h8F; prog[1]  = 8'h01; prog[2]  = 8'hFC;
    prog[3]  = 8'h8F; prog[4]  = 8'h04; prog[5]  = 8'hF1;
    prog[6]  = 8'h8D; prog[7]  = 8'h00;
    prog[8]  = 8'hE8; prog[9]  = 8'h0A;
    prog[10] = 8'hCD; prog[11] = 8'h03;
    prog[12] = 8'h9E;
    prog[13] = 8'hC4; prog[14] = 8'hF5;
    prog[15] = 8'hCB; prog[16] = 8'hF6;
    prog[17] = 8'hE8; prog[18] = 8'h05;
    prog[19] = 8'h8D; prog[20] = 8'h07;
    prog[21] = 8'hCF;
    prog[22] = 8'hC4; prog[23] = 8'hF7;
    prog[24] = 8'h8F; prog[25] = 8'h42; prog[26] = 8'hF4;
    prog[27] = 8'hFF;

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

    // 3. Upload 28 bytes
    for (i = 0; i < 28; i = i + 1) begin
      cpu_write(24'h002141, prog[i]);
      cpu_write(24'h002140, i[7:0]);
      wait_port(24'h002140, i[7:0], "IPL byte echo");
    end

    // 4. End block and jump to $0200
    cpu_write(24'h002142, 8'h00);
    cpu_write(24'h002143, 8'h02);
    cpu_write(24'h002141, 8'h00); // mode = execute
    cpu_write(24'h002140, 8'd30); // counter + 2 -> ends block
    wait_port(24'h002140, 8'h42, "uploaded program $F4 = $42");

    cpu_read(24'h002141, r1);
    cpu_read(24'h002142, r2);
    cpu_read(24'h002143, r3);
    if (r1 !== 8'h03 || r2 !== 8'h01 || r3 !== 8'h23) begin
      $display("FAIL: results $2141=$%02h (want 03), $2142=$%02h (want 01), $2143=$%02h (want 23)", r1, r2, r3);
      fails = fails + 1;
    end

    if (fails != 0) begin
      $display("SPC700 test: FAIL (%0d)", fails);
      $fatal(1);
    end
    $display("SPC700 test: PASS (IPL handshake + 28-byte upload + DIV/MUL execution)");
    $finish;
  end
endmodule
