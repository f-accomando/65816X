// ppup_raster.v - PPU+ command decoder, quad blitter (X5), and triangle rasterizer (X6).
// Processes 16-bit commands from ppup_fifo for a 16-line band [band_y..band_y+15].
module ppup_raster (
  input clk,
  input rst,
  input enable,
  // Command FIFO read interface
  input fifo_empty,
  input [15:0] fifo_rdata,
  output reg fifo_rd,
  // Band buffer interface
  output reg clr_start,
  input clr_busy,
  output reg px_wr,
  output reg [7:0] px_x,
  output reg [3:0] px_y,
  output reg [15:0] px_z,
  output reg [15:0] px_col,
  output reg [7:0] px_oid,
  input px_busy,
  // Write-back & frame control
  output reg wb_start,
  input wb_busy,
  output reg [7:0] band_y,
  output reg frame_done,
  output busy,
  // Shading inputs (connected to ppup_shade)
  output [14:0] sh_base_col,
  output [7:0] sh_intensity,
  output [7:0] sh_z_hi,
  input [14:0] sh_out_col
);
  localparam ST_IDLE = 4'd0, ST_WAIT_CMD = 4'd8, ST_FETCH = 4'd1, ST_LOAD = 4'd2, ST_WAIT_CLR = 4'd3,
             ST_QUAD = 4'd4, ST_TRI_SETUP = 4'd5, ST_TRI_WALK = 4'd6, ST_WB = 4'd7;

  reg [3:0] st;
  reg [4:0] argc, argi;
  reg fifo_wait;
  reg [15:0] cmd;
  reg [15:0] args [0:18];

  // Quad / Triangle bounding-box walk registers
  reg [8:0] rx, rx0, rx1;
  reg [8:0] ry, ry0, ry1;
  reg wait_px;

  // Signed 32-bit edge function helper using 2's complement
  reg [15:0] x0, y0, z0, x1, y1, z1, x2, y2, z2;
  reg [7:0] i0, obj_id;
  reg [14:0] tri_col;
  reg [15:0] quad_col;

  // Integer pixel centers (12.4 -> integer in [15:4])
  wire [11:0] px0 = x0[15:4]; wire [11:0] py0 = y0[15:4];
  wire [11:0] px1 = x1[15:4]; wire [11:0] py1 = y1[15:4];
  wire [11:0] px2 = x2[15:4]; wire [11:0] py2 = y2[15:4];

  // Unsigned-magnitude signed multiply for edge functions: (a - b) * (c - d)
  // Edge 0: (rx - px0)*(py1 - py0) - (ry - py0)*(px1 - px0)
  wire [15:0] e0_dx = {4'd0, px1} - {4'd0, px0};
  wire [15:0] e0_dy = {4'd0, py1} - {4'd0, py0};
  wire [15:0] e1_dx = {4'd0, px2} - {4'd0, px1};
  wire [15:0] e1_dy = {4'd0, py2} - {4'd0, py1};
  wire [15:0] e2_dx = {4'd0, px0} - {4'd0, px2};
  wire [15:0] e2_dy = {4'd0, py0} - {4'd0, py2};

  wire [15:0] q0_x = {7'd0, rx} - {4'd0, px0};
  wire [15:0] q0_y = {7'd0, ry} - {4'd0, py0};
  wire [15:0] q1_x = {7'd0, rx} - {4'd0, px1};
  wire [15:0] q1_y = {7'd0, ry} - {4'd0, py1};
  wire [15:0] q2_x = {7'd0, rx} - {4'd0, px2};
  wire [15:0] q2_y = {7'd0, ry} - {4'd0, py2};

  // Sign-magnitude 16x16 products
  wire [15:0] m0a = q0_x[15] ? (16'd0 - q0_x) : q0_x;
  wire [15:0] m0b = e0_dy[15] ? (16'd0 - e0_dy) : e0_dy;
  wire [31:0] p0a = (q0_x[15] ^ e0_dy[15]) ? (32'd0 - ({16'd0, m0a} * {16'd0, m0b})) : ({16'd0, m0a} * {16'd0, m0b});

  wire [15:0] n0a = q0_y[15] ? (16'd0 - q0_y) : q0_y;
  wire [15:0] n0b = e0_dx[15] ? (16'd0 - e0_dx) : e0_dx;
  wire [31:0] p0b = (q0_y[15] ^ e0_dx[15]) ? (32'd0 - ({16'd0, n0a} * {16'd0, n0b})) : ({16'd0, n0a} * {16'd0, n0b});

  wire [15:0] m1a = q1_x[15] ? (16'd0 - q1_x) : q1_x;
  wire [15:0] m1b = e1_dy[15] ? (16'd0 - e1_dy) : e1_dy;
  wire [31:0] p1a = (q1_x[15] ^ e1_dy[15]) ? (32'd0 - ({16'd0, m1a} * {16'd0, m1b})) : ({16'd0, m1a} * {16'd0, m1b});

  wire [15:0] n1a = q1_y[15] ? (16'd0 - q1_y) : q1_y;
  wire [15:0] n1b = e1_dx[15] ? (16'd0 - e1_dx) : e1_dx;
  wire [31:0] p1b = (q1_y[15] ^ e1_dx[15]) ? (32'd0 - ({16'd0, n1a} * {16'd0, n1b})) : ({16'd0, n1a} * {16'd0, n1b});

  wire [15:0] m2a = q2_x[15] ? (16'd0 - q2_x) : q2_x;
  wire [15:0] m2b = e2_dy[15] ? (16'd0 - e2_dy) : e2_dy;
  wire [31:0] p2a = (q2_x[15] ^ e2_dy[15]) ? (32'd0 - ({16'd0, m2a} * {16'd0, m2b})) : ({16'd0, m2a} * {16'd0, m2b});

  wire [15:0] n2a = q2_y[15] ? (16'd0 - q2_y) : q2_y;
  wire [15:0] n2b = e2_dx[15] ? (16'd0 - e2_dx) : e2_dx;
  wire [31:0] p2b = (q2_y[15] ^ e2_dx[15]) ? (32'd0 - ({16'd0, n2a} * {16'd0, n2b})) : ({16'd0, n2a} * {16'd0, n2b});

  wire [31:0] edge0 = p0a - p0b;
  wire [31:0] edge1 = p1a - p1b;
  wire [31:0] edge2 = p2a - p2b;

  // Registered product + edge stages to keep critical path well above 25 MHz on ECP5
  reg [31:0] p0a_q, p0b_q, p1a_q, p1b_q, p2a_q, p2b_q;
  reg [31:0] edge0_q, edge1_q, edge2_q;
  reg [1:0] edge_phase;

  // Top-left fill rule bias: top edge (dy == 0 && dx > 0) or left edge (dy < 0)
  wire tl0 = (e0_dy == 16'd0 && !e0_dx[15] && e0_dx != 16'd0) || e0_dy[15];
  wire tl1 = (e1_dy == 16'd0 && !e1_dx[15] && e1_dx != 16'd0) || e1_dy[15];
  wire tl2 = (e2_dy == 16'd0 && !e2_dx[15] && e2_dx != 16'd0) || e2_dy[15];

  wire in_e0 = !edge0_q[31] && (tl0 || (edge0_q != 32'd0));
  wire in_e1 = !edge1_q[31] && (tl1 || (edge1_q != 32'd0));
  wire in_e2 = !edge2_q[31] && (tl2 || (edge2_q != 32'd0));
  wire tri_hit = in_e0 && in_e1 && in_e2;

  assign sh_base_col = tri_col;
  assign sh_intensity = i0;
  assign sh_z_hi = z0[15:8];
  assign busy = (st != ST_IDLE);

  wire [15:0] a0 = args[0]; wire [15:0] a1 = args[1]; wire [15:0] a2 = args[2];
  wire [15:0] a3 = args[3]; wire [15:0] a4 = args[4]; wire [15:0] a5 = args[5];
  wire [15:0] a6 = args[6]; wire [15:0] a7 = args[7]; wire [15:0] a8 = args[8];
  wire [15:0] a9 = args[9]; wire [15:0] a13 = args[13]; wire [15:0] a14 = args[14];
  wire [15:0] a15 = args[15];

  always @(posedge clk) begin
    fifo_rd <= 1'b0;
    clr_start <= 1'b0;
    px_wr <= 1'b0;
    wb_start <= 1'b0;
    if (rst || !enable) begin
      st <= ST_IDLE;
      argc <= 5'd0; argi <= 5'd0; fifo_wait <= 1'b0; cmd <= 16'd0;
      rx <= 9'd0; rx0 <= 9'd0; rx1 <= 9'd0;
      ry <= 9'd0; ry0 <= 9'd0; ry1 <= 9'd0;
      wait_px <= 1'b0;
      edge_phase <= 2'd0;
      p0a_q <= 32'd0; p0b_q <= 32'd0; p1a_q <= 32'd0; p1b_q <= 32'd0; p2a_q <= 32'd0; p2b_q <= 32'd0;
      edge0_q <= 32'd0; edge1_q <= 32'd0; edge2_q <= 32'd0;
      band_y <= 8'd0;
      frame_done <= 1'b0;
      px_x <= 8'd0; px_y <= 4'd0; px_z <= 16'd0; px_col <= 16'd0; px_oid <= 8'd0;
      x0 <= 16'd0; y0 <= 16'd0; z0 <= 16'd0;
      x1 <= 16'd0; y1 <= 16'd0; z1 <= 16'd0;
      x2 <= 16'd0; y2 <= 16'd0; z2 <= 16'd0;
      i0 <= 8'hFF; obj_id <= 8'd0; tri_col <= 15'h7FFF; quad_col <= 16'd0;
    end else begin
      case (st)
        ST_IDLE: begin
          if (!fifo_empty) begin
            fifo_rd <= 1'b1;
            frame_done <= 1'b0;
            st <= ST_WAIT_CMD;
          end
        end
        ST_WAIT_CMD: begin
          st <= ST_FETCH;
        end
        ST_FETCH: begin
          cmd <= fifo_rdata;
          argi <= 5'd0;
          fifo_wait <= 1'b0;
          if (fifo_rdata == 16'h0001) begin
            clr_start <= 1'b1;
            st <= ST_WAIT_CLR;
          end else if (fifo_rdata == 16'h0002) begin
            argc <= 5'd5;
            st <= ST_LOAD;
          end else if (fifo_rdata == 16'h0003) begin
            argc <= 5'd19;
            st <= ST_LOAD;
          end else if (fifo_rdata == 16'h0004) begin
            argc <= 5'd2;
            st <= ST_LOAD;
          end else if (fifo_rdata == 16'h0005) begin
            wb_start <= 1'b1;
            st <= ST_WB;
          end else begin
            st <= ST_IDLE;
          end
        end
        ST_LOAD: begin
          if (!fifo_empty && !fifo_rd && !fifo_wait) begin
            fifo_rd <= 1'b1;
          end else if (fifo_rd) begin
            fifo_wait <= 1'b1;
          end else if (fifo_wait) begin
            fifo_wait <= 1'b0;
            args[argi] <= fifo_rdata;
            if (argi + 5'd1 == argc) begin
              if (cmd == 16'h0002) begin
                // QUAD: a0=x0, a1=y0, a2=w, a3=h, a4=color
                rx0 <= a0[8:0];
                rx1 <= a0[8:0] + a2[8:0];
                ry0 <= a1[8:0];
                ry1 <= a1[8:0] + a3[8:0];
                rx <= a0[8:0];
                ry <= a1[8:0];
                quad_col <= fifo_rdata;
                wait_px <= 1'b0;
      edge_phase <= 2'd0;
      p0a_q <= 32'd0; p0b_q <= 32'd0; p1a_q <= 32'd0; p1b_q <= 32'd0; p2a_q <= 32'd0; p2b_q <= 32'd0;
      edge0_q <= 32'd0; edge1_q <= 32'd0; edge2_q <= 32'd0;
                st <= ST_QUAD;
              end else if (cmd == 16'h0003) begin
                // TRI: a0={obj_id, flags}, then 3*(x,y,z,u,v,i)
                obj_id <= a0[15:8];
                x0 <= a1; y0 <= a2; z0 <= a3; i0 <= a6[7:0];
                x1 <= a7; y1 <= a8; z1 <= a9;
                x2 <= a13; y2 <= a14; z2 <= a15;
                tri_col <= {fifo_rdata[14:0]};
                st <= ST_TRI_SETUP;
              end else begin
                st <= ST_IDLE;
              end
            end else begin
              argi <= argi + 5'd1;
            end
          end
        end
        ST_WAIT_CLR: begin
          if (!clr_busy && !clr_start) st <= ST_IDLE;
        end
        ST_QUAD: begin
          if (ry >= ry1 || ry >= 9'd224) begin
            st <= ST_IDLE;
          end else if (wait_px) begin
            if (!px_busy) begin
              wait_px <= 1'b0;
      edge_phase <= 2'd0;
      p0a_q <= 32'd0; p0b_q <= 32'd0; p1a_q <= 32'd0; p1b_q <= 32'd0; p2a_q <= 32'd0; p2b_q <= 32'd0;
      edge0_q <= 32'd0; edge1_q <= 32'd0; edge2_q <= 32'd0;
              if (rx + 9'd1 >= rx1 || rx == 9'd255) begin
                rx <= rx0;
                ry <= ry + 9'd1;
              end else begin
                rx <= rx + 9'd1;
              end
            end
          end else if (rx < rx1 && rx < 9'd256 && ry >= {1'b0, band_y} && ry < ({1'b0, band_y} + 9'd16)) begin
            px_wr <= 1'b1;
            px_x <= rx[7:0];
            px_y <= ry[3:0];
            px_z <= 16'h0001;
            px_col <= quad_col;
            px_oid <= 8'd0;
            wait_px <= 1'b1;
          end else begin
            if (rx + 9'd1 >= rx1 || rx == 9'd255) begin
              rx <= rx0;
              ry <= ry + 9'd1;
            end else begin
              rx <= rx + 9'd1;
            end
          end
        end
        ST_TRI_SETUP: begin
          // Bounding box clipped to 256 x 224 and current band
          rx0 <= (px0[8:0] < px1[8:0]) ? ((px0[8:0] < px2[8:0]) ? px0[8:0] : px2[8:0])
                                       : ((px1[8:0] < px2[8:0]) ? px1[8:0] : px2[8:0]);
          rx1 <= (px0[8:0] > px1[8:0]) ? ((px0[8:0] > px2[8:0]) ? px0[8:0] : px2[8:0])
                                       : ((px1[8:0] > px2[8:0]) ? px1[8:0] : px2[8:0]);
          ry0 <= (py0[8:0] < py1[8:0]) ? ((py0[8:0] < py2[8:0]) ? py0[8:0] : py2[8:0])
                                       : ((py1[8:0] < py2[8:0]) ? py1[8:0] : py2[8:0]);
          ry1 <= (py0[8:0] > py1[8:0]) ? ((py0[8:0] > py2[8:0]) ? py0[8:0] : py2[8:0])
                                       : ((py1[8:0] > py2[8:0]) ? py1[8:0] : py2[8:0]);
          rx <= (px0[8:0] < px1[8:0]) ? ((px0[8:0] < px2[8:0]) ? px0[8:0] : px2[8:0])
                                      : ((px1[8:0] < px2[8:0]) ? px1[8:0] : px2[8:0]);
          ry <= (py0[8:0] < py1[8:0]) ? ((py0[8:0] < py2[8:0]) ? py0[8:0] : py2[8:0])
                                      : ((py1[8:0] < py2[8:0]) ? py1[8:0] : py2[8:0]);
          wait_px <= 1'b0;
      edge_phase <= 2'd0;
      p0a_q <= 32'd0; p0b_q <= 32'd0; p1a_q <= 32'd0; p1b_q <= 32'd0; p2a_q <= 32'd0; p2b_q <= 32'd0;
      edge0_q <= 32'd0; edge1_q <= 32'd0; edge2_q <= 32'd0;
          st <= ST_TRI_WALK;
        end
        ST_TRI_WALK: begin
          if (ry > ry1 || ry >= 9'd224) begin
            st <= ST_IDLE;
          end else if (wait_px) begin
            if (!px_busy) begin
              wait_px <= 1'b0;
      edge_phase <= 2'd0;
      p0a_q <= 32'd0; p0b_q <= 32'd0; p1a_q <= 32'd0; p1b_q <= 32'd0; p2a_q <= 32'd0; p2b_q <= 32'd0;
      edge0_q <= 32'd0; edge1_q <= 32'd0; edge2_q <= 32'd0;
              if (rx >= rx1 || rx == 9'd255) begin
                rx <= rx0;
                ry <= ry + 9'd1;
              end else begin
                rx <= rx + 9'd1;
              end
            end
          end else if (edge_phase == 2'd0) begin
            p0a_q <= p0a; p0b_q <= p0b;
            p1a_q <= p1a; p1b_q <= p1b;
            p2a_q <= p2a; p2b_q <= p2b;
            edge_phase <= 2'd1;
          end else if (edge_phase == 2'd1) begin
            edge0_q <= p0a_q - p0b_q;
            edge1_q <= p1a_q - p1b_q;
            edge2_q <= p2a_q - p2b_q;
            edge_phase <= 2'd2;
          end else if (tri_hit && rx < 9'd256 && ry >= {1'b0, band_y} && ry < ({1'b0, band_y} + 9'd16)) begin
            px_wr <= 1'b1;
            px_x <= rx[7:0];
            px_y <= ry[3:0];
            px_z <= z0;
            px_col <= {1'b1, sh_out_col};
            px_oid <= obj_id;
            wait_px <= 1'b1;
          end else begin
            edge_phase <= 2'd0;
            if (rx >= rx1 || rx == 9'd255) begin
              rx <= rx0;
              ry <= ry + 9'd1;
            end else begin
              rx <= rx + 9'd1;
            end
          end
        end
        ST_WB: begin
          if (!wb_busy && !wb_start) begin
            frame_done <= 1'b1;
            st <= ST_IDLE;
          end
        end
        default: st <= ST_IDLE;
      endcase
    end
  end
endmodule
