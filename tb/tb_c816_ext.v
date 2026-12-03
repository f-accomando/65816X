// tb_c816_ext.v - the WDM unit against the signed and unsigned arithmetic of the simulator:
// random and corner operands for each sub-opcode. A difference ends with $fatal.
`timescale 1ns/1ns
module tb_c816_ext;
  reg clk = 1'b0;
  reg rst = 1'b1;
  reg go = 1'b0;
  reg start = 1'b0;
  reg [7:0] sub = 8'h00;
  reg [15:0] a = 16'h0000;
  reg [15:0] x = 16'h0000;
  reg [15:0] y = 16'h0000;
  wire we_a, we_y, f_we, f_n, f_z, fv_we, f_v, busy;
  wire [15:0] a_out, y_out;

  c816_ext dut (
    .clk(clk), .rst(rst), .go(go), .start(start), .sub(sub), .a(a), .x(x), .y(y),
    .we_a(we_a), .we_y(we_y), .a_out(a_out), .y_out(y_out),
    .f_we(f_we), .f_n(f_n), .f_z(f_z), .fv_we(fv_we), .f_v(f_v), .busy(busy)
  );

  always #5 clk = ~clk;

  integer n, seed, fails, clocks, k;
  reg [31:0] total, uprod, sprod, want;
  integer sa, sx, sq, sr;
  reg [15:0] eq, er;
  reg ev;

  function [15:0] pick;
    input [31:0] r;
    begin
      case (r[18:16])
        3'd0: pick = 16'h0000;
        3'd1: pick = 16'h0001;
        3'd2: pick = 16'hFFFF;
        3'd3: pick = 16'h8000;
        3'd4: pick = 16'h7FFF;
        default: pick = r[15:0];
      endcase
    end
  endfunction

  task bad;
    input [127:0] what;
    begin
      fails = fails + 1;
      if (fails < 10) $display("FAIL %0s sub=%h a=%h x=%h: A=%h Y=%h V=%b", what, sub, a, x, a_out, y_out, f_v);
    end
  endtask

  reg [31:0] ref_r [0:7];
  reg [2:0] ridx;
  reg [63:0] m64;
  integer ax, ay, az, bx, by, bz, cx, cy, cz, dot;
  initial begin
    seed = 65816;
    fails = 0;
    total = 32'd0;
    for (k = 0; k < 8; k = k + 1) ref_r[k] = 32'd0;
    repeat (3) @(posedge clk);
    @(negedge clk) rst = 1'b0;
    for (n = 0; n < 20000; n = n + 1) begin
      @(negedge clk);
      k = {$random(seed)} % 31;
      if (k < 9) sub = k + 1;
      else if (k < 15) sub = 8'h0A + (k - 9);
      else if (k < 23) sub = 8'h20 + (k - 15);
      else sub = 8'h28 + (k - 23);
      a = pick($random(seed));
      x = pick($random(seed));
      y = pick($random(seed));
      uprod = {16'h0000, a} * {16'h0000, x};
      sa = $signed(a);
      sx = $signed(x);
      sprod = sa * sx;
      if (sub == 8'h02 || sub == 8'h07 || sub == 8'h0A || sub == 8'h0B || sub == 8'h0C || sub == 8'h0D) begin
        start = 1'b1;
        @(negedge clk) start = 1'b0;
        clocks = 0;
        while (busy) begin
          @(negedge clk);
          clocks = clocks + 1;
        end
        if ((sub == 8'h02 || sub == 8'h07) && clocks != 16) bad("clocks");
        if (sub == 8'h0A && clocks != 3) bad("dot3 clocks");
        if (sub == 8'h0B && clocks != 6) bad("cross3 clocks");
        if (sub == 8'h0C && clocks != 4) bad("mul32 clocks");
        if (sub == 8'h0D && clocks != ((ref_r[1] == 32'd0) ? 0 : 32)) bad("div32 clocks");
      end
      go = 1'b1;
      #1;
      if (sub[7:3] == 5'b00101) begin
        ridx = sub[2:0];
        if (!we_a || !we_y || {y_out, a_out} !== ref_r[ridx]) bad("read Rn");
      end else case (sub)
        8'h01, 8'h06: begin
          want = (sub == 8'h06) ? sprod : uprod;
          if (!we_a || !we_y || {y_out, a_out} !== want) bad("product");
          if (!f_we || f_n !== want[31] || f_z !== (want == 32'd0)) bad("product flags");
        end
        8'h02, 8'h07: begin
          ev = 1'b0;
          if (x == 16'h0000) begin
            eq = 16'hFFFF; er = a; ev = 1'b1;
          end else if (sub == 8'h02) begin
            eq = a / x; er = a % x;
          end else begin
            sq = sa / sx;
            sr = sa % sx;
            eq = sq[15:0]; er = sr[15:0];
            ev = (sa == -32768) && (sx == -1);
          end
          if (!we_a || !we_y || a_out !== eq || y_out !== er) bad("quotient");
          if (!fv_we || f_v !== ev) bad("quotient flag");
        end
        8'h04: if ({y_out, a_out} !== total) bad("total");
        8'h0D: if (!fv_we || f_v !== (ref_r[1] == 32'd0)) bad("div32 flag");
        default: if (we_a || we_y) bad("write");
      endcase
      @(negedge clk) go = 1'b0;
      if (sub == 8'h03) total = total + uprod;
      if (sub == 8'h08) total = total + sprod;
      if (sub == 8'h05) total = 32'd0;
      if (sub == 8'h09) total = {y, a};
      if (sub == 8'h0C) begin
        m64 = {32'd0, ref_r[0]} * {32'd0, ref_r[1]};
        ref_r[2] = m64[31:0];
        ref_r[3] = m64[63:32];
      end
      if (sub == 8'h0D) begin
        if (ref_r[1] == 32'd0) begin
          ref_r[2] = 32'hFFFFFFFF;
          ref_r[3] = ref_r[0];
        end else begin
          ref_r[2] = ref_r[0] / ref_r[1];
          ref_r[3] = ref_r[0] % ref_r[1];
        end
      end
      if (sub == 8'h0E) ref_r[2] = ref_r[0] + ref_r[1];
      if (sub == 8'h0F) ref_r[2] = ref_r[0] - ref_r[1];
      if (sub[7:3] == 5'b00100) ref_r[sub[2:0]] = {y, a};
      if (sub == 8'h0A || sub == 8'h0B) begin
        ax = $signed(ref_r[0][15:0]); ay = $signed(ref_r[0][31:16]); az = $signed(ref_r[1][15:0]);
        bx = $signed(ref_r[2][15:0]); by = $signed(ref_r[2][31:16]); bz = $signed(ref_r[3][15:0]);
        if (sub == 8'h0A) begin
          dot = ax * bx + ay * by + az * bz;
          total = dot[31:0];
        end else begin
          cx = ay * bz - az * by;
          cy = az * bx - ax * bz;
          cz = ax * by - ay * bx;
          ref_r[4] = cx[31:0];
          ref_r[5] = cy[31:0];
          ref_r[6] = cz[31:0];
          total = cz[31:0];
        end
      end
    end
    if (fails != 0) begin
      $display("WDM unit: %0d differences", fails);
      $fatal(1);
    end
    $display("WDM unit: 20000 operations, 0 differences");
    $finish;
  end
endmodule
