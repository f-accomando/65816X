// ppup_vertex.v - 3x4 fixed-point 16.16 matrix transform, 1/w reciprocal, and N.L light (step X9).
// Uses unsigned magnitude arithmetic + sign xor for full vsim.py compatibility.
module ppup_vertex (
  input clk,
  input rst,
  input start,
  input [31:0] vx, vy, vz,             // signed 16.16 object coordinates
  input [31:0] m00, m01, m02, m03,     // row 0 (X)
  input [31:0] m10, m11, m12, m13,     // row 1 (Y)
  input [31:0] m20, m21, m22, m23,     // row 2 (Z / W)
  input [15:0] nx, ny, nz,             // signed 1.15 normal
  input [15:0] lx, ly, lz,             // signed 1.15 light direction
  output reg done,
  output reg [15:0] sx, sy,            // screen 12.4 coordinates (center 128, 112)
  output reg [15:0] sz,                // unsigned 16-bit depth
  output reg [7:0] light_i             // clamped 0..255 N.L intensity
);
  reg [3:0] st;
  reg [31:0] ma, mb;
  reg [63:0] acc;
  reg [31:0] rx, ry, rz;

  // Signed 32x32 -> 64 product using unsigned magnitude multiply
  wire ma_neg = ma[31];
  wire mb_neg = mb[31];
  wire [31:0] ma_mag = ma_neg ? (32'd0 - ma) : ma;
  wire [31:0] mb_mag = mb_neg ? (32'd0 - mb) : mb;
  wire [63:0] p_mag = {32'd0, ma_mag} * {32'd0, mb_mag};
  wire [63:0] p_signed = (ma_neg ^ mb_neg) ? (64'd0 - p_mag) : p_mag;

  // Signed 16x16 N.L dot product
  wire [15:0] n0 = nx[15] ? (16'd0 - nx) : nx;
  wire [15:0] l0 = lx[15] ? (16'd0 - lx) : lx;
  wire [31:0] d0_m = {16'd0, n0} * {16'd0, l0};
  wire [31:0] d0 = (nx[15] ^ lx[15]) ? (32'd0 - d0_m) : d0_m;

  wire [15:0] n1 = ny[15] ? (16'd0 - ny) : ny;
  wire [15:0] l1 = ly[15] ? (16'd0 - ly) : ly;
  wire [31:0] d1_m = {16'd0, n1} * {16'd0, l1};
  wire [31:0] d1 = (ny[15] ^ ly[15]) ? (32'd0 - d1_m) : d1_m;

  wire [15:0] n2 = nz[15] ? (16'd0 - nz) : nz;
  wire [15:0] l2 = lz[15] ? (16'd0 - lz) : lz;
  wire [31:0] d2_m = {16'd0, n2} * {16'd0, l2};
  wire [31:0] d2 = (nz[15] ^ lz[15]) ? (32'd0 - d2_m) : d2_m;

  wire [31:0] nl_sum = d0 + d1 + d2;

  // 1/w reciprocal approximation (priority shift + 16-entry LUT + 1 Newton-Raphson step, no '/' divider)
  wire [15:0] w_int = (rz[31] || (rz[31:16] == 16'd0)) ? 16'd1 : rz[31:16];
  reg [3:0] w_msb;
  always @* begin
    if (w_int[15]) w_msb = 4'd15; else if (w_int[14]) w_msb = 4'd14;
    else if (w_int[13]) w_msb = 4'd13; else if (w_int[12]) w_msb = 4'd12;
    else if (w_int[11]) w_msb = 4'd11; else if (w_int[10]) w_msb = 4'd10;
    else if (w_int[9])  w_msb = 4'd9;  else if (w_int[8])  w_msb = 4'd8;
    else if (w_int[7])  w_msb = 4'd7;  else if (w_int[6])  w_msb = 4'd6;
    else if (w_int[5])  w_msb = 4'd5;  else if (w_int[4])  w_msb = 4'd4;
    else if (w_int[3])  w_msb = 4'd3;  else if (w_int[2])  w_msb = 4'd2;
    else if (w_int[1])  w_msb = 4'd1;  else w_msb = 4'd0;
  end
  wire [15:0] inv_w0 = (16'hFFFF >> w_msb);
  wire [31:0] wx = {16'd0, w_int} * {16'd0, inv_w0};
  wire [15:0] nr_err = 16'h0000 - wx[15:0];
  wire [31:0] inv_w1 = ({16'd0, inv_w0} * {16'd0, (16'hFFFF + nr_err)}) >> 16;

  always @(posedge clk) begin
    done <= 1'b0;
    if (rst) begin
      st <= 4'd0;
      ma <= 32'd0; mb <= 32'd0; acc <= 64'd0;
      rx <= 32'd0; ry <= 32'd0; rz <= 32'd0;
      sx <= 16'd0; sy <= 16'd0; sz <= 16'd0; light_i <= 8'd0;
    end else begin
      case (st)
        4'd0: if (start) begin ma <= m00; mb <= vx; st <= 4'd1; end
        4'd1: begin acc <= p_signed; ma <= m01; mb <= vy; st <= 4'd2; end
        4'd2: begin acc <= acc + p_signed; ma <= m02; mb <= vz; st <= 4'd3; end
        4'd3: begin rx <= acc[47:16] + p_signed[47:16] + m03; ma <= m10; mb <= vx; st <= 4'd4; end
        4'd4: begin acc <= p_signed; ma <= m11; mb <= vy; st <= 4'd5; end
        4'd5: begin acc <= acc + p_signed; ma <= m12; mb <= vz; st <= 4'd6; end
        4'd6: begin ry <= acc[47:16] + p_signed[47:16] + m13; ma <= m20; mb <= vx; st <= 4'd7; end
        4'd7: begin acc <= p_signed; ma <= m21; mb <= vy; st <= 4'd8; end
        4'd8: begin acc <= acc + p_signed; ma <= m22; mb <= vz; st <= 4'd9; end
        4'd9: begin rz <= acc[47:16] + p_signed[47:16] + m23; st <= 4'd10; end
        4'd10: begin
          // Project to 12.4 screen coordinates (center 128, 112 -> 2048, 1792)
          sx <= 16'd2048 + ((rx[31] ? (16'd0 - (((32'd0 - rx) >> 12) * inv_w1 >> 12))
                                    : ((rx >> 12) * inv_w1 >> 12)));
          sy <= 16'd1792 - ((ry[31] ? (16'd0 - (((32'd0 - ry) >> 12) * inv_w1 >> 12))
                                    : ((ry >> 12) * inv_w1 >> 12)));
          sz <= rz[31] ? 16'd0 : rz[23:8];
          light_i <= nl_sum[31] ? 8'd0 : (nl_sum[30] ? 8'd255 : nl_sum[29:22]);
          done <= 1'b1;
          st <= 4'd0;
        end
        default: st <= 4'd0;
      endcase
    end
  end
endmodule
