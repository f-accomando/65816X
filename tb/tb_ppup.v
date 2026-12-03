// tb_ppup.v - Unit and integration testbench for PPU+ (steps X1-X9).
`timescale 1ns/1ps
module tb_ppup;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg rst = 1'b1;
  reg ext_en = 1'b0;
  reg [23:0] addr = 24'd0;
  reg rd = 1'b0, wr = 1'b0;
  reg [7:0] wdata = 8'd0;
  wire [7:0] rdata;
  wire hit;

  reg [8:0] pos_line = 9'd0;
  reg [10:0] pos_clk = 11'd0;
  reg pos_tick = 1'b0;
  reg [8:0] pix_x = 9'd0;
  reg vblank = 1'b0;
  wire in3d_en;
  wire [1:0] in3d_prio;
  wire [15:0] in3d_pix;

  wire scan_req, p_req, p_we;
  wire [24:0] scan_addr, p_addr;
  wire [3:0] scan_len, p_len;
  wire [1:0] p_be;
  wire [15:0] p_wdata;
  reg scan_rdy = 1'b0, scan_rvalid = 1'b0;
  reg p_rdy = 1'b0, p_wnext = 1'b0, p_rvalid = 1'b0;
  reg [15:0] scan_rdata = 16'd0, p_rdata = 16'd0;

  ppup_top dut (
    .clk(clk), .rst(rst), .ext_en(ext_en),
    .addr(addr), .rd(rd), .wr(wr), .wdata(wdata), .rdata(rdata), .hit(hit),
    .pos_line(pos_line), .pos_clk(pos_clk), .pos_tick(pos_tick), .pix_x(pix_x), .vblank(vblank),
    .in3d_en(in3d_en), .in3d_prio(in3d_prio), .in3d_pix(in3d_pix),
    .scan_req(scan_req), .scan_addr(scan_addr), .scan_len(scan_len),
    .scan_rdy(scan_rdy), .scan_rvalid(scan_rvalid), .scan_rdata(scan_rdata),
    .p_req(p_req), .p_we(p_we), .p_addr(p_addr), .p_len(p_len), .p_be(p_be), .p_wdata(p_wdata),
    .p_rdy(p_rdy), .p_wnext(p_wnext), .p_rvalid(p_rvalid), .p_rdata(p_rdata)
  );

  // Simple 2M-word SDRAM behavioral array for PPU+ write-back & ADMA
  reg [15:0] sdram [0:131071];
  integer i, b, fails;

  // Vertex transform instance
  reg v_start = 1'b0;
  wire v_done;
  wire [15:0] v_sx, v_sy, v_sz;
  wire [7:0] v_li;
  ppup_vertex u_vtx (
    .clk(clk), .rst(rst), .start(v_start),
    .vx(32'h00020000), .vy(32'h00010000), .vz(32'h00040000),
    .m00(32'h00010000), .m01(32'd0), .m02(32'd0), .m03(32'd0),
    .m10(32'd0), .m11(32'h00010000), .m12(32'd0), .m13(32'd0),
    .m20(32'd0), .m21(32'd0), .m22(32'h00010000), .m23(32'd0),
    .nx(16'h0000), .ny(16'h0000), .nz(16'h7FFF),
    .lx(16'h0000), .ly(16'h0000), .lz(16'h7FFF),
    .done(v_done), .sx(v_sx), .sy(v_sy), .sz(v_sz), .light_i(v_li)
  );

  task bus_wr;
    input [23:0] a;
    input [7:0] d;
    begin
      @(negedge clk); addr = a; wdata = d; wr = 1'b1; rd = 1'b0;
      @(negedge clk); wr = 1'b0;
    end
  endtask

  task push_w;
    input [15:0] w;
    begin
      bus_wr(24'h005F42, w[7:0]);
      bus_wr(24'h005F43, w[15:8]);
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

  // Respond to p_req / scan_req
  always @(posedge clk) begin
    p_rdy <= 1'b0;
    p_wnext <= 1'b0;
    p_rvalid <= 1'b0;
    scan_rdy <= 1'b0;
    scan_rvalid <= 1'b0;
    if (!rst) begin
      if (scan_req) begin
        scan_rdy <= 1'b1;
      end
      if (p_req) begin
        p_rdy <= 1'b1;
        if (p_we) begin
          sdram[p_addr[16:0]] <= p_wdata;
        end
      end
    end
  end

  integer burst_c, k;
  reg [24:0] wb_base_q;
  initial begin
    fails = 0;
    for (i = 0; i < 131072; i = i + 1) sdram[i] = 16'h0000;
    repeat (4) @(posedge clk);
    @(negedge clk) rst = 1'b0;

    // 1. Gate test: ext_en = 0 must ignore $5F40
    bus_wr(24'h005F40, 8'h07);
    check(hit === 1'b0 && in3d_en === 1'b0, "gated in mode 0");

    // 2. Enable PPU+ in mode 2
    ext_en = 1'b1;
    bus_wr(24'h005F40, 8'h07); // layer on, outline on, toon on
    bus_wr(24'h005F44, 8'h00); bus_wr(24'h005F45, 8'h00); bus_wr(24'h005F46, 8'h00); // FB0 = 0
    bus_wr(24'h005F48, 8'h00); bus_wr(24'h005F49, 8'h00); bus_wr(24'h005F4A, 8'h01); // FB1 = 0x10000
    bus_wr(24'h005F50, 8'h00); bus_wr(24'h005F51, 8'h80); // clear_col = 0x8000 (cov=1, black)

    // 3. Test vertex stage
    @(negedge clk) v_start = 1'b1;
    @(negedge clk) v_start = 1'b0;
    while (!v_done) @(posedge clk);
    check(v_li > 8'd200 && v_sz > 16'd0, "vertex transform + N.L");

    // 4. Push CLEAR_FRAME + QUAD + TRI + END_FRAME
    push_w(16'h0001); // CLEAR_FRAME
    push_w(16'h0002); // QUAD at (4, 4) size 4x4 color 0x83E0 (cov=1, green)
    push_w(16'd4); push_w(16'd4); push_w(16'd4); push_w(16'd4); push_w(16'h83E0);
    push_w(16'h0003); // TRI obj_id=1
    push_w(16'h0100);
    push_w(16'd2 << 4);  push_w(16'd2 << 4);  push_w(16'h0100); push_w(16'd0); push_w(16'd0); push_w(16'h00FF);
    push_w(16'd10 << 4); push_w(16'd2 << 4);  push_w(16'h0100); push_w(16'd0); push_w(16'd0); push_w(16'h00FF);
    push_w(16'd2 << 4);  push_w(16'd10 << 4); push_w(16'h0100); push_w(16'd0); push_w(16'd0); push_w(16'h7C1F);
    push_w(16'h0005); // END_FRAME

    // Wait for CLEAR + QUAD + TRI to finish and WB to start
    i = 0;
    while (!dut.wb_start && i < 20000) begin @(posedge clk); i = i + 1; end
    check(dut.wb_start === 1'b1 || dut.u_band.wb_busy === 1'b1, "write-back started");

    // Service 16-word bursts on p_req
    for (b = 0; b < 256; b = b + 1) begin
      i = 0;
      while (!p_req && i < 200) begin @(posedge clk); i = i + 1; end
      if (p_req && p_we) begin
        wb_base_q = p_addr;
        @(posedge clk);
        for (k = 1; k < 16; k = k + 1) begin
          @(negedge clk); p_wnext = 1'b1;
          @(posedge clk);
          sdram[wb_base_q[16:0] + k] <= p_wdata;
        end
        @(negedge clk); p_wnext = 1'b0;
      end
    end

    repeat (20) @(posedge clk);
    // Check that QUAD pixel (5,5) in FB1 (0x10000 + 5*256 + 5 = 0x10505) has green 0x83E0
    check(sdram[17'h10505] === 16'h83E0, "quad blitter pixel in SDRAM");
    // Check that TRI pixel (3,3) in FB1 (0x10000 + 3*256 + 3 = 0x10303) is covered
    check(sdram[17'h10303][15] === 1'b1, "triangle pixel covered in SDRAM");

    if (fails != 0) begin
      $display("PPU+ test: %0d FAIL", fails);
      $fatal(1);
    end
    $display("PPU+ test: PASS");
    $finish;
  end
endmodule
