// dual_core.v - Second 65C816X core, 4 KB local BRAM, 32-bit mailboxes, and 8 hardware
// test-and-set semaphores at $5F80-$5F9F (phase F10, extended mode only).
module dual_core (
  input clk,
  input rst,
  input ext_en,               // $5F01 == 2
  // Core 1 bus ($5F80-$5F9F)
  input [23:0] addr,
  input rd,
  input wr,
  input [7:0] wdata,
  output reg [7:0] rdata,
  output hit,
  // Status outputs
  output cpu2_running,
  output [23:0] cpu2_pc,
  output cpu2_illegal
);
  wire in_range = !addr[22] && (addr[15:5] == 11'b01011111100); // $5F80-$5F9F
  assign hit = ext_en && in_range;

  reg [7:0] ctrl;             // [0] run, [1] soft_rst, [2] irq2
  reg [31:0] mbox_1to2;
  reg [31:0] mbox_2to1;
  reg [7:0] sems;             // 8 hardware semaphores
  reg [11:0] ram_addr;
  reg [7:0] ram [0:4095];     // 4 KB local BRAM for Core 2

  assign cpu2_running = ext_en && ctrl[0] && !ctrl[1];

  // Core 2 signals
  wire [23:0] c2_addr;
  wire [7:0] c2_wdata;
  wire c2_rd, c2_wr, c2_vda, c2_vpa, c2_sync, c2_cyc_end;
  wire [15:0] c2_pc16, c2_a, c2_x, c2_y;
  assign cpu2_pc = {8'h00, c2_pc16};
  wire c2_rst = rst || !ext_en || !ctrl[0] || ctrl[1];

  // Core 2 bus decode: $5F80-$5F9F = shared regs, else 4 KB local RAM
  wire c2_reg_hit = !c2_addr[22] && (c2_addr[15:5] == 11'b01011111100);
  reg [7:0] c2_ram_q, c2_reg_q;
  reg c2_reg_hit_q;
  wire [7:0] c2_rdata = c2_reg_hit_q ? c2_reg_q : c2_ram_q;

  // Single-port 4 KB RAM muxed between Core 1 loader (!cpu2_running) and Core 2 (cpu2_running)
  reg [7:0] c1_ram_q;
  wire c1_ram_wr = hit && wr && (addr[4:0] == 5'h16) && !cpu2_running;
  wire c2_ram_wr = c2_wr && !c2_reg_hit && !c2_rst;
  wire [11:0] ram_idx = cpu2_running ? c2_addr[11:0] : ram_addr;
  wire ram_we = cpu2_running ? c2_ram_wr : c1_ram_wr;
  wire [7:0] ram_wd = cpu2_running ? c2_wdata : wdata;

  c816_core u_cpu2 (
    .clk(clk), .rst(c2_rst), .halt(1'b0), .bus_wait(1'b0), .ext_en(1'b1),
    .nmi(1'b0), .irq(ctrl[2]), .din(c2_rdata),
    .addr(c2_addr), .rd(c2_rd), .wr(c2_wr), .wdata(c2_wdata),
    .vda(c2_vda), .vpa(c2_vpa), .sync(c2_sync), .cyc_end(c2_cyc_end),
    .dbg_illegal(cpu2_illegal), .dbg_pc(c2_pc16), .dbg_a(c2_a), .dbg_x(c2_x), .dbg_y(c2_y)
  );

  // Core 1 read mux
  reg [7:0] rb1;
  always @* begin
    rb1 = 8'h00;
    if (ext_en) begin
      case (addr[4:0])
        5'h00: rb1 = ctrl;
        5'h01: rb1 = {6'd0, cpu2_illegal, cpu2_running};
        5'h02: rb1 = cpu2_pc[7:0];
        5'h03: rb1 = cpu2_pc[15:8];
        5'h04: rb1 = mbox_1to2[7:0];
        5'h05: rb1 = mbox_1to2[15:8];
        5'h06: rb1 = mbox_1to2[23:16];
        5'h07: rb1 = mbox_1to2[31:24];
        5'h08: rb1 = mbox_2to1[7:0];
        5'h09: rb1 = mbox_2to1[15:8];
        5'h0A: rb1 = mbox_2to1[23:16];
        5'h0B: rb1 = mbox_2to1[31:24];
        5'h0C: rb1 = {7'd0, sems[0]};
        5'h0D: rb1 = {7'd0, sems[1]};
        5'h0E: rb1 = {7'd0, sems[2]};
        5'h0F: rb1 = {7'd0, sems[3]};
        5'h10: rb1 = {7'd0, sems[4]};
        5'h11: rb1 = {7'd0, sems[5]};
        5'h12: rb1 = {7'd0, sems[6]};
        5'h13: rb1 = {7'd0, sems[7]};
        5'h14: rb1 = ram_addr[7:0];
        5'h15: rb1 = {4'd0, ram_addr[11:8]};
        5'h16: rb1 = c1_ram_q;
        default: rb1 = 8'h00;
      endcase
    end
  end

  // Core 2 read mux
  reg [7:0] rb2;
  always @* begin
    rb2 = 8'h00;
    case (c2_addr[4:0])
      5'h04: rb2 = mbox_1to2[7:0];
      5'h05: rb2 = mbox_1to2[15:8];
      5'h06: rb2 = mbox_1to2[23:16];
      5'h07: rb2 = mbox_1to2[31:24];
      5'h08: rb2 = mbox_2to1[7:0];
      5'h09: rb2 = mbox_2to1[15:8];
      5'h0A: rb2 = mbox_2to1[23:16];
      5'h0B: rb2 = mbox_2to1[31:24];
      5'h0C: rb2 = {7'd0, sems[0]};
      5'h0D: rb2 = {7'd0, sems[1]};
      5'h0E: rb2 = {7'd0, sems[2]};
      5'h0F: rb2 = {7'd0, sems[3]};
      5'h10: rb2 = {7'd0, sems[4]};
      5'h11: rb2 = {7'd0, sems[5]};
      5'h12: rb2 = {7'd0, sems[6]};
      5'h13: rb2 = {7'd0, sems[7]};
      default: rb2 = 8'h00;
    endcase
  end

  always @(posedge clk) begin
    rdata <= rb1;
    c2_reg_q <= rb2;
    c2_reg_hit_q <= c2_reg_hit;

    if (ram_we) ram[ram_idx] <= ram_wd;
    c1_ram_q <= ram[ram_idx];
    c2_ram_q <= ram[ram_idx];

    if (rst || !ext_en) begin
      ctrl <= 8'h00;
      mbox_1to2 <= 32'd0;
      mbox_2to1 <= 32'd0;
      sems <= 8'h00;
      ram_addr <= 12'd0;
    end else begin
      // Core 1 writes
      if (hit && wr) begin
        case (addr[4:0])
          5'h00: ctrl <= wdata;
          5'h04: mbox_1to2[7:0]   <= wdata;
          5'h05: mbox_1to2[15:8]  <= wdata;
          5'h06: mbox_1to2[23:16] <= wdata;
          5'h07: mbox_1to2[31:24] <= wdata;
          5'h0C: if (wdata == 8'd0) sems[0] <= 1'b0;
          5'h0D: if (wdata == 8'd0) sems[1] <= 1'b0;
          5'h0E: if (wdata == 8'd0) sems[2] <= 1'b0;
          5'h0F: if (wdata == 8'd0) sems[3] <= 1'b0;
          5'h10: if (wdata == 8'd0) sems[4] <= 1'b0;
          5'h11: if (wdata == 8'd0) sems[5] <= 1'b0;
          5'h12: if (wdata == 8'd0) sems[6] <= 1'b0;
          5'h13: if (wdata == 8'd0) sems[7] <= 1'b0;
          5'h14: ram_addr[7:0] <= wdata;
          5'h15: ram_addr[11:8] <= wdata[3:0];
          5'h16: ram_addr <= ram_addr + 12'd1;
          default: ;
        endcase
      end else if (hit && rd) begin
        // Test-and-set on semaphore read ($5F8C-$5F93)
        if (addr[4:3] == 2'b01 && addr[2:0] <= 3'd7 && addr[4:0] >= 5'h0C)
          sems[addr[2:0] ^ 3'd4] <= 1'b1; // $5F8C=0..$5F8F=3, $5F90=4..$5F93=7
        if (addr[4:0] == 5'h16) ram_addr <= ram_addr + 12'd1;
      end

      // Core 2 writes & test-and-set
      if (c2_reg_hit && c2_wr && !c2_rst) begin
        case (c2_addr[4:0])
          5'h08: mbox_2to1[7:0]   <= c2_wdata;
          5'h09: mbox_2to1[15:8]  <= c2_wdata;
          5'h0A: mbox_2to1[23:16] <= c2_wdata;
          5'h0B: mbox_2to1[31:24] <= c2_wdata;
          5'h0C: if (c2_wdata == 8'd0) sems[0] <= 1'b0;
          5'h0D: if (c2_wdata == 8'd0) sems[1] <= 1'b0;
          5'h0E: if (c2_wdata == 8'd0) sems[2] <= 1'b0;
          5'h0F: if (c2_wdata == 8'd0) sems[3] <= 1'b0;
          5'h10: if (c2_wdata == 8'd0) sems[4] <= 1'b0;
          5'h11: if (c2_wdata == 8'd0) sems[5] <= 1'b0;
          5'h12: if (c2_wdata == 8'd0) sems[6] <= 1'b0;
          5'h13: if (c2_wdata == 8'd0) sems[7] <= 1'b0;
          default: ;
        endcase
      end else if (c2_reg_hit && c2_rd && !c2_rst) begin
        case (c2_addr[4:0])
          5'h0C: sems[0] <= 1'b1;
          5'h0D: sems[1] <= 1'b1;
          5'h0E: sems[2] <= 1'b1;
          5'h0F: sems[3] <= 1'b1;
          5'h10: sems[4] <= 1'b1;
          5'h11: sems[5] <= 1'b1;
          5'h12: sems[6] <= 1'b1;
          5'h13: sems[7] <= 1'b1;
          default: ;
        endcase
      end
    end
  end
endmodule
