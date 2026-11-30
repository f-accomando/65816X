// vid_dvi.v - the three DVI symbols of each pixel of the video output (step P14). It takes the
// outputs of vid_top.v, scales the colour by the brightness (vid_level.v), and codes each colour
// (tmds_enc.v). The lane of blue carries hsync and vsync outside the picture. The symbols come
// 4 clocks after the pixel.
module vid_dvi (
  input clk,                    // pixel clock
  input rst,
  input de,
  input hsync,
  input vsync,
  input [14:0] colour,          // bbbbbgggggrrrrr
  input [3:0] bright,
  output [9:0] red,
  output [9:0] green,
  output [9:0] blue
);
  wire [7:0] level_red, level_green, level_blue;
  vid_level u_red (.clk(clk), .colour(colour[4:0]), .bright(bright), .level(level_red));
  vid_level u_green (.clk(clk), .colour(colour[9:5]), .bright(bright), .level(level_green));
  vid_level u_blue (.clk(clk), .colour(colour[14:10]), .bright(bright), .level(level_blue));

  // the sync signals wait for the levels
  reg [1:0] de_q, hsync_q, vsync_q;
  always @(posedge clk) begin
    if (rst) begin
      de_q <= 2'b00; hsync_q <= 2'b11; vsync_q <= 2'b11;
    end else begin
      de_q <= {de_q[0], de};
      hsync_q <= {hsync_q[0], hsync};
      vsync_q <= {vsync_q[0], vsync};
    end
  end

  tmds_enc u_enc_red (.clk(clk), .rst(rst), .de(de_q[1]), .c0(1'b0), .c1(1'b0), .d(level_red), .q(red));
  tmds_enc u_enc_green (.clk(clk), .rst(rst), .de(de_q[1]), .c0(1'b0), .c1(1'b0), .d(level_green),
                        .q(green));
  tmds_enc u_enc_blue (.clk(clk), .rst(rst), .de(de_q[1]), .c0(hsync_q[1]), .c1(vsync_q[1]),
                       .d(level_blue), .q(blue));
endmodule
