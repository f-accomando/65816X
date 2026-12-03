// c816_ext.v - the WDM extensions of the c816 core (docs/design/cpu-core.md, section 5.2).
// go = 1 runs the operation sub in this clock. The core sets go only with ext_en = 1.
// Sub-opcodes: 1 MUL, 2 DIV, 3 MAC, 4 MACRD, 5 MACCLR, 6 MULS, 7 DIVS, 8 MACS, 9 MACLD,
// 10 DOT3, 11 CROSS3, $20-$27 WR0-WR7 (Rn = Y:A), $28-$2F RR0-RR7 (Y:A = Rn).
// The operations assume 16-bit A, X, and Y. MULS, DIVS, MACS, DOT3, and CROSS3 take signed numbers.
// One unsigned multiplier serves both kinds: a negative operand corrects the high half.
// The divider is sequential and works on magnitudes: start loads A, one quotient bit follows at
// each clock, and busy is 1 for 16 clocks. DOT3 (3 clocks) and CROSS3 (6 clocks) share the
// multiplier sequentially. The core repeats the second cycle while busy is 1.
module c816_ext (
  input clk,
  input rst,
  input go,
  input start,
  input [7:0] sub,
  input [15:0] a,
  input [15:0] x,
  input [15:0] y,
  output reg we_a,
  output reg we_y,
  output reg [15:0] a_out,
  output reg [15:0] y_out,
  output reg f_we,
  output reg f_n,
  output reg f_z,
  output reg fv_we,
  output reg f_v,
  output busy
);
  reg [31:0] acc;
  reg [31:0] r [0:7];
  reg [2:0] vec_left;
  reg vec_cross;
  wire vec_busy = (vec_left != 3'd0);
  reg [2:0] mul32_left;
  wire mul32_busy = (mul32_left != 3'd0);

  wire [31:0] r0 = r[0];
  wire [31:0] r1 = r[1];
  wire [31:0] r2 = r[2];
  wire [31:0] r3 = r[3];
  wire [31:0] rn = r[sub[2:0]];

  reg [15:0] mul_a, mul_b;
  always @* begin
    mul_a = a;
    mul_b = x;
    if (mul32_busy) begin
      case (mul32_left)
        3'd4: begin mul_a = r0[15:0];  mul_b = r1[15:0];  end
        3'd3: begin mul_a = r0[15:0];  mul_b = r1[31:16]; end
        3'd2: begin mul_a = r0[31:16]; mul_b = r1[15:0];  end
        default: begin mul_a = r0[31:16]; mul_b = r1[31:16]; end
      endcase
    end else if (vec_busy) begin
      if (!vec_cross) begin
        case (vec_left)
          3'd3: begin mul_a = r0[15:0];  mul_b = r2[15:0];  end
          3'd2: begin mul_a = r0[31:16]; mul_b = r2[31:16]; end
          default: begin mul_a = r1[15:0]; mul_b = r3[15:0]; end
        endcase
      end else begin
        case (vec_left)
          3'd6: begin mul_a = r0[31:16]; mul_b = r3[15:0];  end // Ay * Bz
          3'd5: begin mul_a = r1[15:0];  mul_b = r2[31:16]; end // Az * By
          3'd4: begin mul_a = r1[15:0];  mul_b = r2[15:0];  end // Az * Bx
          3'd3: begin mul_a = r0[15:0];  mul_b = r3[15:0];  end // Ax * Bz
          3'd2: begin mul_a = r0[15:0];  mul_b = r2[31:16]; end // Ax * By
          default: begin mul_a = r0[31:16]; mul_b = r2[15:0]; end // Ay * Bx
        endcase
      end
    end
  end

  wire [31:0] prod = {16'h0000, mul_a} * {16'h0000, mul_b};
  wire mul_signed = vec_busy || (sub == 8'h06) || (sub == 8'h08);
  wire [15:0] fix_a = (mul_signed && mul_a[15]) ? mul_b : 16'h0000;
  wire [15:0] fix_x = (mul_signed && mul_b[15]) ? mul_a : 16'h0000;
  wire [31:0] result = {prod[31:16] - fix_a - fix_x, prod[15:0]};

  // restoring division, one bit for each clock
  reg [15:0] quo, rem;
  reg [4:0] left;
  wire div_signed = (sub == 8'h07);
  wire [15:0] mag_a = (div_signed && a[15]) ? (16'h0000 - a) : a;
  wire [15:0] mag_x = (div_signed && x[15]) ? (16'h0000 - x) : x;
  wire [15:0] quo_s = (div_signed && (a[15] != x[15])) ? (16'h0000 - quo) : quo;
  wire [15:0] rem_s = (div_signed && a[15]) ? (16'h0000 - rem) : rem;
  // the only signed quotient that does not fit: -32768 / -1
  wire div_over = div_signed && (a == 16'h8000) && (x == 16'hFFFF);
  wire [16:0] trial = {rem, quo[15]};
  wire [16:0] diff = trial - {1'b0, mag_x};
  wire fits = !diff[16];

  // 32-bit restoring division (DIV32: R2 = R0 / R1, R3 = R0 % R1)
  reg [31:0] quo32, rem32;
  reg [5:0] left32;
  wire div32_busy = (left32 != 6'd0);
  wire [32:0] trial32 = {rem32, quo32[31]};
  wire [32:0] diff32 = trial32 - {1'b0, r1};
  wire fits32 = !diff32[32];

  wire [63:0] mul32_term = (mul32_left == 3'd4) ? {32'd0, prod} :
                           (mul32_left == 3'd1) ? {prod, 32'd0} :
                                                  {16'd0, prod, 16'd0};
  wire [63:0] mul32_next = (mul32_left == 3'd4) ? mul32_term : ({r3, r2} + mul32_term);

  assign busy = (left != 5'd0) || vec_busy || mul32_busy || div32_busy;

  always @(posedge clk) begin
    if (rst) begin
      quo <= 16'h0000;
      rem <= 16'h0000;
      left <= 5'd0;
    end else if (start && (sub == 8'h02 || sub == 8'h07)) begin
      quo <= mag_a;
      rem <= 16'h0000;
      left <= 5'd16;
    end else if (left != 5'd0) begin
      rem <= fits ? diff[15:0] : trial[15:0];
      quo <= {quo[14:0], fits};
      left <= left - 5'd1;
    end
  end

  always @* begin
    we_a = 1'b0;
    we_y = 1'b0;
    a_out = 16'h0000;
    y_out = 16'h0000;
    f_we = 1'b0;
    f_n = 1'b0;
    f_z = 1'b0;
    fv_we = 1'b0;
    f_v = 1'b0;
    if (go) begin
      if (sub[7:3] == 5'b00101) begin   // RR0-RR7 ($28-$2F): Y:A = Rn
        we_a = 1'b1; a_out = rn[15:0];
        we_y = 1'b1; y_out = rn[31:16];
      end else case (sub)
        8'h01, 8'h06: begin   // MUL, MULS: Y:A = A * X
          we_a = 1'b1; a_out = result[15:0];
          we_y = 1'b1; y_out = result[31:16];
          f_we = 1'b1; f_n = result[31]; f_z = (result == 32'd0);
        end
        8'h02, 8'h07: begin   // DIV, DIVS: A = A / X, Y = remainder; X = 0 gives A = $FFFF, Y = A, V = 1
          we_a = 1'b1;
          we_y = 1'b1;
          fv_we = 1'b1;
          if (x == 16'h0000) begin
            a_out = 16'hFFFF; y_out = a; f_v = 1'b1;
          end else begin
            a_out = quo_s; y_out = rem_s; f_v = div_over;
          end
        end
        8'h04: begin   // MACRD: A = low half, Y = high half of the total
          we_a = 1'b1; a_out = acc[15:0];
          we_y = 1'b1; y_out = acc[31:16];
        end
        8'h0D: begin   // DIV32: V = 1 if R1 == 0
          fv_we = 1'b1;
          f_v = (r1 == 32'd0);
        end
        default: ;
      endcase
    end
  end

  always @(posedge clk) begin
    if (rst) begin
      acc <= 32'd0;
      vec_left <= 3'd0;
      vec_cross <= 1'b0;
      mul32_left <= 3'd0;
      quo32 <= 32'd0;
      rem32 <= 32'd0;
      left32 <= 6'd0;
      r[0] <= 32'd0; r[1] <= 32'd0; r[2] <= 32'd0; r[3] <= 32'd0;
      r[4] <= 32'd0; r[5] <= 32'd0; r[6] <= 32'd0; r[7] <= 32'd0;
    end else begin
      if (start && (sub == 8'h0C)) begin
        mul32_left <= 3'd4;
      end else if (mul32_busy) begin
        mul32_left <= mul32_left - 3'd1;
        r[2] <= mul32_next[31:0];
        r[3] <= mul32_next[63:32];
      end else if (start && (sub == 8'h0D)) begin
        if (r1 == 32'd0) begin
          r[2] <= 32'hFFFFFFFF;
          r[3] <= r0;
        end else begin
          quo32 <= r0;
          rem32 <= 32'd0;
          left32 <= 6'd32;
        end
      end else if (div32_busy) begin
        rem32 <= fits32 ? diff32[31:0] : trial32[31:0];
        quo32 <= {quo32[30:0], fits32};
        left32 <= left32 - 6'd1;
        if (left32 == 6'd1) begin
          r[2] <= {quo32[30:0], fits32};
          r[3] <= fits32 ? diff32[31:0] : trial32[31:0];
        end
      end else if (start && (sub == 8'h0A || sub == 8'h0B)) begin
        vec_left <= (sub == 8'h0A) ? 3'd3 : 3'd6;
        vec_cross <= (sub == 8'h0B);
      end else if (vec_busy) begin
        vec_left <= vec_left - 3'd1;
        if (!vec_cross) begin
          acc <= (vec_left == 3'd3) ? result : (acc + result);
        end else begin
          case (vec_left)
            3'd6, 3'd4, 3'd2: acc <= result;
            3'd5: r[4] <= acc - result;
            3'd3: r[5] <= acc - result;
            3'd1: begin acc <= acc - result; r[6] <= acc - result; end
            default: ;
          endcase
        end
      end else if (go) begin
        if (sub == 8'h03 || sub == 8'h08) acc <= acc + result;   // MAC, MACS
        if (sub == 8'h05) acc <= 32'd0;                          // MACCLR
        if (sub == 8'h09) acc <= {y, a};                         // MACLD
        if (sub == 8'h0E) r[2] <= r0 + r1;                       // ADD32
        if (sub == 8'h0F) r[2] <= r0 - r1;                       // SUB32
        if (sub[7:3] == 5'b00100) r[sub[2:0]] <= {y, a};         // WR0-WR7 ($20-$27)
      end
    end
  end
endmodule
