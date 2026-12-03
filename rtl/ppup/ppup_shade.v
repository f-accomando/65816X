// ppup_shade.v - Toon shading, fog, and RGB555 intensity modulation (step X8).
module ppup_shade (
  input clk,
  input rst,
  input toon_we,
  input [4:0] toon_waddr,
  input [4:0] toon_wdata,
  input toon_en,
  input fog_en,
  input [14:0] fog_col,
  input [7:0] fog_start,
  input [14:0] base_col,
  input [7:0] intensity,
  input [7:0] z_hi,
  output [14:0] out_col
);
  reg [4:0] toon_tbl [0:31];

  // Default 3-step Wind-Waker toon ramp on reset (no for-loop for vsim.py compatibility)
  wire [4:0] idx = intensity[7:3];
  wire [4:0] tbl_q = toon_tbl[idx];
  wire [4:0] factor = toon_en ? tbl_q : intensity[7:3];

  wire [9:0] r_mul = {5'd0, base_col[4:0]} * {5'd0, factor};
  wire [9:0] g_mul = {5'd0, base_col[9:5]} * {5'd0, factor};
  wire [9:0] b_mul = {5'd0, base_col[14:10]} * {5'd0, factor};

  wire [4:0] r_sh = r_mul[9:5];
  wire [4:0] g_sh = g_mul[9:5];
  wire [4:0] b_sh = b_mul[9:5];

  wire fog_hit = fog_en && (z_hi >= fog_start);
  wire [4:0] r_out = fog_hit ? fog_col[4:0] : r_sh;
  wire [4:0] g_out = fog_hit ? fog_col[9:5] : g_sh;
  wire [4:0] b_out = fog_hit ? fog_col[14:10] : b_sh;
  assign out_col = {b_out, g_out, r_out};

  always @(posedge clk) begin
    if (rst) begin
      toon_tbl[0]  <= 5'd10; toon_tbl[1]  <= 5'd10; toon_tbl[2]  <= 5'd10; toon_tbl[3]  <= 5'd10;
      toon_tbl[4]  <= 5'd10; toon_tbl[5]  <= 5'd10; toon_tbl[6]  <= 5'd10; toon_tbl[7]  <= 5'd10;
      toon_tbl[8]  <= 5'd18; toon_tbl[9]  <= 5'd18; toon_tbl[10] <= 5'd18; toon_tbl[11] <= 5'd18;
      toon_tbl[12] <= 5'd18; toon_tbl[13] <= 5'd18; toon_tbl[14] <= 5'd18; toon_tbl[15] <= 5'd18;
      toon_tbl[16] <= 5'd18; toon_tbl[17] <= 5'd18; toon_tbl[18] <= 5'd18; toon_tbl[19] <= 5'd18;
      toon_tbl[20] <= 5'd31; toon_tbl[21] <= 5'd31; toon_tbl[22] <= 5'd31; toon_tbl[23] <= 5'd31;
      toon_tbl[24] <= 5'd31; toon_tbl[25] <= 5'd31; toon_tbl[26] <= 5'd31; toon_tbl[27] <= 5'd31;
      toon_tbl[28] <= 5'd31; toon_tbl[29] <= 5'd31; toon_tbl[30] <= 5'd31; toon_tbl[31] <= 5'd31;
    end else if (toon_we) begin
      toon_tbl[toon_waddr] <= toon_wdata;
    end
  end
endmodule
