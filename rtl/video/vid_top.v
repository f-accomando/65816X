// vid_top.v - the video output of the SNES picture (step P13, docs/design/ppu-plan.md, 1.3, 1.4).
// The system side writes the pixel stream of ppu_math.v into a ring of 8 lines (vid_linebuf.v). The
// pixel side shows it twice as large in the middle of a 640 x 480 picture, with the timing of
// vid_timing.v: 512 columns from column 64, and 448 lines from line 16 (478 lines from line 1 with
// overscan). With interlace, the picture of field 1 stands one line lower (bob).
// Across the two clocks go only: a toggle at each start of a frame, three bits of the settings, and
// the number of complete lines in Gray code. Each one passes two registers of the receiving clock.
// "late" sets when a line starts on the screen before the SNES wrote it all, "lost" when the SNES
// writes a line that the screen still shows. Both stay set until reset.
module vid_top (
  // system side
  input clk,
  input rst,
  input pix_valid,              // one clk pulse for each visible dot
  input [7:0] pix_x,            // 0 to 255
  input [7:0] pix_y,            // 0 to 238
  input [14:0] pix_even,        // the left half of the dot
  input [14:0] pix_odd,         // the right half
  input [3:0] bright,
  input frame_start,            // one clk pulse: first clk of line 0
  input field,
  input interlace,
  input overscan,
  output reg lost,
  // pixel side
  input vclk,
  input vrst,
  input pal,
  output reg vid_de,
  output reg vid_hsync,
  output reg vid_vsync,
  output [14:0] vid_colour,     // black outside the SNES picture
  output [3:0] vid_bright,
  output vid_locked,
  output reg late
);
  // ---- system side: the left half in the clk of the pixel, the right half in the next one
  reg second;
  reg [11:0] odd_addr;
  reg [18:0] odd_data;
  wire we = pix_valid || second;
  wire [11:0] waddr = pix_valid ? {pix_y[2:0], pix_x, 1'b0} : odd_addr;
  wire [18:0] wdata = pix_valid ? {bright, pix_even} : odd_data;

  reg frame_toggle;
  reg [7:0] done_lines;         // complete lines of this frame
  reg [7:0] done_gray;
  wire [7:0] done_next = pix_y + 8'd1;
  always @(posedge clk) begin
    if (rst) begin
      second <= 1'b0; odd_addr <= 12'd0; odd_data <= 19'd0; frame_toggle <= 1'b0;
      done_lines <= 8'd0; done_gray <= 8'd0;
    end else begin
      second <= pix_valid;
      if (pix_valid) begin
        odd_addr <= {pix_y[2:0], pix_x, 1'b1};
        odd_data <= {bright, pix_odd};
      end
      if (frame_start) begin
        frame_toggle <= !frame_toggle;
        done_lines <= 8'd0;
      end else if (second && (odd_addr[8:1] == 8'd255)) begin
        done_lines <= done_next;           // the right half of the last dot is written now
      end
      done_gray <= done_lines ^ {1'b0, done_lines[7:1]};
    end
  end

  // the line that the screen shows, back on the system side
  reg [7:0] shown_gray;
  reg shown_on;
  reg [8:0] shown_s1, shown_s2;
  wire [7:0] shown;
  assign shown[7] = shown_s2[7];
  assign shown[6] = shown[7] ^ shown_s2[6];
  assign shown[5] = shown[6] ^ shown_s2[5];
  assign shown[4] = shown[5] ^ shown_s2[4];
  assign shown[3] = shown[4] ^ shown_s2[3];
  assign shown[2] = shown[3] ^ shown_s2[2];
  assign shown[1] = shown[2] ^ shown_s2[1];
  assign shown[0] = shown[1] ^ shown_s2[0];
  always @(posedge clk) begin
    shown_s1 <= {shown_on, shown_gray};
    shown_s2 <= shown_s1;
    if (rst) lost <= 1'b0;
    else if (pix_valid && shown_s2[8] && ({1'b0, pix_y} >= {1'b0, shown} + 9'd8)) lost <= 1'b1;
  end

  // ---- pixel side
  reg [2:0] sync_toggle, sync_field, sync_interlace, sync_overscan;
  reg [7:0] done_s1, done_s2;
  wire snes_frame = sync_toggle[2] ^ sync_toggle[1];
  always @(posedge vclk) begin
    if (vrst) begin
      sync_toggle <= 3'd0; sync_field <= 3'd0; sync_interlace <= 3'd0; sync_overscan <= 3'd0;
      done_s1 <= 8'd0; done_s2 <= 8'd0;
    end else begin
      sync_toggle <= {sync_toggle[1:0], frame_toggle};
      sync_field <= {sync_field[1:0], field};
      sync_interlace <= {sync_interlace[1:0], interlace};
      sync_overscan <= {sync_overscan[1:0], overscan};
      done_s1 <= done_gray;
      done_s2 <= done_s1;
    end
  end
  wire [7:0] done;
  assign done[7] = done_s2[7];
  assign done[6] = done[7] ^ done_s2[6];
  assign done[5] = done[6] ^ done_s2[5];
  assign done[4] = done[5] ^ done_s2[4];
  assign done[3] = done[4] ^ done_s2[3];
  assign done[2] = done[3] ^ done_s2[2];
  assign done[1] = done[2] ^ done_s2[1];
  assign done[0] = done[1] ^ done_s2[0];

  wire [9:0] h, v;
  wire de, hsync, vsync;
  vid_timing u_timing (.clk(vclk), .rst(vrst), .pal(pal), .snes_frame(snes_frame),
                       .tall(sync_overscan[2]), .interlace(sync_interlace[2]), .h(h), .v(v), .de(de), .hsync(hsync), .vsync(vsync),
                       .locked(vid_locked));

  // the field and the settings of the picture hold from the line before the picture, after their
  // changes at the start of the SNES frame (the field changes at the end of dot 0)
  reg tall, lower;
  wire [9:0] take_line = sync_overscan[2] ? 10'd0 : 10'd12;
  always @(posedge vclk) begin
    if (vrst) begin
      tall <= 1'b0; lower <= 1'b0;
    end else if ((v == take_line) && (h == 10'd0)) begin
      tall <= sync_overscan[2];
      lower <= sync_interlace[2] && sync_field[2];
    end
  end

  wire [9:0] top = (tall ? 10'd1 : 10'd16) + {9'd0, lower};
  wire [9:0] height = tall ? 10'd478 : 10'd448;
  wire [9:0] row = v - top;
  wire [9:0] column = h - 10'd64;
  wire in_rows = (v >= top) && (row < height);
  wire in_picture = in_rows && (h >= 10'd64) && (h < 10'd576);
  wire [7:0] line = row[8:1];

  wire [18:0] q;
  vid_linebuf u_lines (.wclk(clk), .we(we), .waddr(waddr), .wdata(wdata), .rclk(vclk),
                       .raddr({line[2:0], column[8:0]}), .rdata(q));

  reg picture_q, rows_q;
  always @(posedge vclk) begin
    if (vrst) begin
      vid_de <= 1'b0; vid_hsync <= 1'b1; vid_vsync <= 1'b1; picture_q <= 1'b0;
      shown_gray <= 8'd0; rows_q <= 1'b0; shown_on <= 1'b0; late <= 1'b0;
    end else begin
      vid_de <= de;
      vid_hsync <= hsync;
      vid_vsync <= vsync;
      picture_q <= in_picture && vid_locked;
      // the flag follows the number of the line, so that the other side reads both settled
      rows_q <= in_rows && vid_locked;
      shown_on <= rows_q && in_rows;
      if (in_rows) shown_gray <= line ^ {1'b0, line[7:1]};
      // at the first column of a line of the picture, the SNES must have written that line
      if (in_picture && vid_locked && (h == 10'd64) && (done <= line)) late <= 1'b1;
    end
  end
  assign vid_colour = picture_q ? q[14:0] : 15'd0;
  assign vid_bright = picture_q ? q[18:15] : 4'd0;
endmodule
