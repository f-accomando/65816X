// ppu_obj.v - the sprites (PPU1): which sprites are on a line, their tile lines, and the line
// buffer. The sprites of screen line v + 1 are chosen on line v.
// Choice, dots 0 to 255: one sprite in 2 dots, from the first one of the priority rotation. A sprite
// that is on the line and on the screen goes into a list of 32 places.
// Fetch, from dot 278: the list from its end to its start, each sprite from left to right, one line
// of an 8 x 8 tile in 4 clk, at most 34 of them. A later write to a pixel replaces an earlier one,
// thus the first sprite of the list ends in front. At most 150 clk: done before the next line.
// Display, dots 22 to 277: the buffer gives one pixel for each dot, and then clears it.
// A black screen ($2100 bit 7) at dot 0 or at dot 278 gives a line without sprites.
// A render port does not read in the clk of a write of its memory (a write in a black screen).
// Then the choice and the fetch wait for the next clk.
// The sizes ($2101 bits 7-5), the sprite interlace ($2133 bit 1), and the first sprite of the
// rotation are taken at dot 0 of the line of the choice. The tile addresses ($2101 bits 4-0) are read during the fetch.
// Sources and open points: docs/design/ppu-plan.md, section 1.5.
module ppu_obj (
  input clk,
  input rst,
  input dot_en,
  input [8:0] hdot,
  input [8:0] vcnt,
  input overscan,
  input [7:0] inidisp,
  input [7:0] obsel,            // $2101
  input [6:0] first_sprite,     // the sprite with the highest priority
  output [7:0] oam_word,        // render port of the sprite memory: a word of the low table
  output [4:0] oam_high,        //   and a byte of the high table
  input [15:0] oam_q,           // the data, one clk after the address
  input [7:0] oam_qh,
  input oam_write,              // the sprite memory takes a write: its render port does not read
  input vram_write,             // the same for the video memory
  input interlace,              // $2133 bit 1: half as high, each field draws one row of two
  input field,
  output [14:0] vaddr,          // render port of the video memory
  output busy,                  // 1: the sprites use that port
  input [15:0] vdata,           // the word at vaddr, one clk later
  output reg range_over,        // $213E bit 6: more than 32 sprites on a line
  output reg time_over,         // $213E bit 7: more than 34 tile lines on a line
  output [8:0] pixel            // priority (2), palette (3), colour (4); colour 0: none. Valid in the
                                // first clk of a dot only
);
  wire [8:0] vlast = overscan ? 9'd239 : 9'd224;
  wire black = inidisp[7];
  wire eval_line = (vcnt < vlast);

  // ---- choice ----
  reg evaluating;
  wire line_start = dot_en && (hdot == 9'd0);
  wire eval_now = line_start ? (eval_line && !black) : evaluating;
  wire s0 = dot_en && eval_now && !hdot[8] && !hdot[0];      // dots 0, 2, ... 254
  reg s1, s2;
  reg want_a, want_b, kept;     // a read that waits for the end of a write
  reg [6:0] idx_q, first_q;
  reg [2:0] sizes;
  reg half_line;                // sprite interlace of this line of the choice
  wire [6:0] idx = (line_start ? first_sprite : first_q) + hdot[7:1];

  // the render port: word 0 of the sprite (position) in the first clk, then word 1 (tile)
  wire a_stage = s0 || want_a;
  wire a_go = a_stage && !oam_write;
  assign oam_word = a_stage ? {idx, 1'b0} : {idx_q, 1'b1};
  assign oam_high = a_stage ? idx[6:2] : idx_q[6:2];

  wire [7:0] high_bits = oam_qh >> {idx_q[1:0], 1'b0};
  wire [8:0] x9 = {high_bits[0], oam_q[7:0]};
  wire big_one = high_bits[1];

  // width and height as codes: 0: 8 pixels, 1: 16, 2: 32, 3: 64
  reg [1:0] wc, hc;
  always @* begin
    case ({sizes, big_one})
      4'b0000: begin wc = 2'd0; hc = 2'd0; end
      4'b0001: begin wc = 2'd1; hc = 2'd1; end
      4'b0010: begin wc = 2'd0; hc = 2'd0; end
      4'b0011: begin wc = 2'd2; hc = 2'd2; end
      4'b0100: begin wc = 2'd0; hc = 2'd0; end
      4'b0101: begin wc = 2'd3; hc = 2'd3; end
      4'b0110: begin wc = 2'd1; hc = 2'd1; end
      4'b0111: begin wc = 2'd2; hc = 2'd2; end
      4'b1000: begin wc = 2'd1; hc = 2'd1; end
      4'b1001: begin wc = 2'd3; hc = 2'd3; end
      4'b1010: begin wc = 2'd2; hc = 2'd2; end
      4'b1011: begin wc = 2'd3; hc = 2'd3; end
      4'b1100: begin wc = 2'd1; hc = 2'd2; end
      4'b1101: begin wc = 2'd2; hc = 2'd3; end
      4'b1110: begin wc = 2'd1; hc = 2'd2; end
      default: begin wc = 2'd2; hc = 2'd2; end
    endcase
  end

  wire [7:0] row = vcnt[7:0] - oam_q[15:8];
  wire [7:0] height = 8'd8 << hc;
  wire [9:0] width = 10'd8 << wc;
  wire in_rows = (row < (half_line ? {1'b0, height[7:1]} : height));
  // the field of the frame: it changes after dot 0 of line 0, where the first sprite is chosen
  wire field_now = ((vcnt == 9'd0) && (hdot == 9'd0)) ? !field : field;
  wire [9:0] right_end = {1'b0, x9} + width;
  wire in_columns = (x9 <= 9'd256) || (right_end > 10'd512);
  wire found = s1 && in_rows && in_columns;

  reg [5:0] count;              // sprites in the list, 0 to 32
  wire keep = found && (count != 6'd32);
  wire b_stage = s1 || want_b;
  wire b_go = b_stage && !oam_write;
  wire kept_now = s1 ? keep : kept;

  // what the list keeps of a sprite, taken in the second clk
  reg [8:0] x_q;
  reg [7:0] row_q;
  reg [1:0] wc_q;

  // the visible 8-pixel columns: the first one and their number
  wire [8:0] left_part = 9'd0 - x_q;                     // for X above 256: pixels left of the screen
  wire off_left = (x_q > 9'd256);
  wire [3:0] columns = 4'd1 << wc_q;
  wire [8:0] room = 9'd263 - x_q;                        // for X up to 255
  wire [5:0] fit = room[8:3];
  wire [2:0] first_column = off_left ? left_part[5:3] : 3'd0;
  wire [3:0] number = off_left ? (columns - {1'b0, left_part[5:3]}) :
                      ((x_q == 9'd256) || (fit >= {2'd0, columns})) ? columns : fit[3:0];

  // the row inside the sprite after the vertical mirror: a high sprite mirrors as two squares
  wire [5:0] mirror_mask = (wc_q == 2'd0) ? 6'd7 : (wc_q == 2'd1) ? 6'd15 : (wc_q == 2'd2) ? 6'd31 : 6'd63;
  wire [5:0] whole_row = half_line ? {row_q[4:0], field_now} : row_q[5:0];
  wire [5:0] fine_row = oam_q[15] ? (whole_row ^ mirror_mask) : whole_row;

  reg [39:0] list [0:31];       // x 9, row 6, tile 9, attributes 7, width 2, first column 3, number 4
  wire [39:0] entry = {x_q, fine_row, oam_q[8:0], oam_q[15:9], wc_q, first_column, number};

  reg [8:0] slivers;            // visible columns of the chosen sprites
  wire [8:0] slivers_new = slivers + {5'd0, number};
  reg time_pending;

  // ---- fetch ----
  localparam IDLE = 2'd0, READ = 2'd1, TAKE = 2'd2, RUN = 2'd3;
  reg [1:0] state;
  reg [1:0] phase;
  reg [4:0] pos;                // the sprite of the list
  reg more;                     // 1: the list has sprites before the one at pos
  reg cur_more;                 // 1: the list has sprites before the current one
  reg [5:0] budget;             // tile lines left of the 34
  reg [39:0] list_q;
  reg [39:0] cur;
  reg [3:0] left_columns;       // columns of the current sprite that are not fetched
  reg [2:0] column;

  wire fetch_start = dot_en && (hdot == 9'd278) && eval_line && !black && (count != 6'd0);
  assign busy = (state != IDLE);

  wire [8:0] c_x = cur[39:31];
  wire [5:0] c_row = cur[30:25];
  wire [8:0] c_tile = cur[24:16];
  wire c_hflip = cur[14];
  wire [1:0] c_pri = cur[13:12];
  wire [2:0] c_pal = cur[11:9];
  wire [1:0] c_wc = cur[8:7];

  wire [2:0] last_column = (c_wc == 2'd0) ? 3'd0 : (c_wc == 2'd1) ? 3'd1 : (c_wc == 2'd2) ? 3'd3 : 3'd7;
  wire [2:0] tile_column = c_hflip ? (last_column - column) : column;
  wire [3:0] tile_low = c_tile[3:0] + {1'b0, tile_column};          // no carry into the row
  wire [3:0] tile_high = c_tile[7:4] + {1'b0, c_row[5:3]};
  wire [2:0] name = {1'b0, obsel[4:3]} + 3'd1;
  wire [14:0] gap = c_tile[8] ? {name, 12'd0} : 15'd0;
  wire [14:0] addr0 = {obsel[1:0], 13'd0} + {3'd0, tile_high, tile_low, 4'd0} + gap + {12'd0, c_row[2:0]};
  assign vaddr = (phase == 2'd0) ? addr0 : (addr0 + 15'd8);

  // the screen position of the column; X above 256 is negative
  wire [10:0] left_edge = (c_x > 9'd256) ? {2'b11, c_x} : {2'b00, c_x};
  wire [10:0] x0 = left_edge + {5'd0, column, 3'd0};

  reg [15:0] word0;
  wire hold = vram_write && !phase[1];       // phases 0 and 1 give an address
  wire stop_sprite = (left_columns == 4'd1);
  wire stop_all = (budget == 6'd1) || (stop_sprite && !cur_more);

  // ---- the writer: the 8 pixels of one tile line, 2 pixels in each clk ----
  reg wr_on;
  reg [1:0] wr_step;
  reg [15:0] wr_word0, wr_word1;
  reg [10:0] wr_x;
  reg wr_hflip, wr_hidden;
  reg [4:0] wr_attr;            // priority, palette

  wire [2:0] pa = {wr_step, 1'b0};
  wire [2:0] pb = {wr_step, 1'b1};
  wire [2:0] bit_a = wr_hflip ? pa : (3'd7 - pa);
  wire [2:0] bit_b = wr_hflip ? pb : (3'd7 - pb);
  wire [15:0] a0 = wr_word0 >> bit_a;
  wire [15:0] a1 = wr_word1 >> bit_a;
  wire [15:0] b0 = wr_word0 >> bit_b;
  wire [15:0] b1 = wr_word1 >> bit_b;
  wire [3:0] colour_a = {a1[8], a1[0], a0[8], a0[0]};
  wire [3:0] colour_b = {b1[8], b1[0], b0[8], b0[0]};
  wire [10:0] xa = wr_x + {8'd0, pa};
  wire [10:0] xb = wr_x + {8'd0, pb};
  wire draw_a = wr_on && !wr_hidden && (xa[10:8] == 3'd0) && (colour_a != 4'd0);
  wire draw_b = wr_on && !wr_hidden && (xb[10:8] == 3'd0) && (colour_b != 4'd0);

  // one half of the buffer holds the even pixels, the other the odd ones
  wire swap = xa[0];
  wire draw_even = swap ? draw_b : draw_a;
  wire draw_odd = swap ? draw_a : draw_b;
  wire [6:0] at_even = swap ? xb[7:1] : xa[7:1];
  wire [6:0] at_odd = swap ? xa[7:1] : xb[7:1];
  wire [8:0] data_even = {wr_attr, swap ? colour_b : colour_a};
  wire [8:0] data_odd = {wr_attr, swap ? colour_a : colour_b};

  // ---- the line buffer ----
  wire shown = (vcnt <= vlast) && (hdot >= 9'd22) && (hdot <= 9'd277);
  wire [8:0] x_now = hdot - 9'd22;
  wire [8:0] x_next = hdot - 9'd21;
  reg clear;                    // in the second clk of a visible dot
  wire clear_even = clear && !x_now[0];
  wire clear_odd = clear && x_now[0];
  reg [8:0] line_even [0:127];
  reg [8:0] line_odd [0:127];
  reg [8:0] q_even, q_odd;
  wire we_even = draw_even || clear_even;
  wire we_odd = draw_odd || clear_odd;
  wire [6:0] wa_even = clear_even ? x_now[7:1] : at_even;
  wire [6:0] wa_odd = clear_odd ? x_now[7:1] : at_odd;

  always @(posedge clk) begin
    if (we_even) line_even[wa_even] <= clear_even ? 9'd0 : data_even;
    else q_even <= line_even[x_next[7:1]];
    if (we_odd) line_odd[wa_odd] <= clear_odd ? 9'd0 : data_odd;
    else q_odd <= line_odd[x_next[7:1]];
  end

  assign pixel = shown ? (x_now[0] ? q_odd : q_even) : 9'd0;

  // ---- the list memory ----
  wire [4:0] list_at = count[4:0] - 5'd1;      // the count already includes this sprite
  always @(posedge clk) begin
    if (s2) list[list_at] <= entry;
    else list_q <= list[pos];
  end

  always @(posedge clk) begin
    clear <= dot_en && shown;
    s1 <= a_go;
    want_a <= a_stage && !a_go;
    s2 <= b_go && kept_now;
    want_b <= b_stage && !b_go;
    wr_on <= wr_on && (wr_step != 2'd3);
    wr_step <= wr_step + 2'd1;
    if (rst) begin
      evaluating <= 1'b0; count <= 6'd0; slivers <= 9'd0; time_pending <= 1'b0;
      range_over <= 1'b0; time_over <= 1'b0; state <= IDLE; phase <= 2'd0; wr_on <= 1'b0;
      s1 <= 1'b0; s2 <= 1'b0; want_a <= 1'b0; want_b <= 1'b0;
    end else begin
      // ---- the start of a line ----
      if (line_start) begin
        evaluating <= eval_line && !black;
        count <= 6'd0;
        slivers <= 9'd0;
        first_q <= first_sprite;
        sizes <= obsel[7:5];
        half_line <= interlace;
        if (time_pending) time_over <= 1'b1;
        time_pending <= 1'b0;
        if ((vcnt == 9'd0) && !black) begin       // the end of the vertical blank
          range_over <= 1'b0;
          time_over <= 1'b0;
        end
      end
      // ---- choice ----
      if (s0) idx_q <= idx;
      if (s1) begin
        kept <= keep;
        x_q <= x9;
        row_q <= row;
        wc_q <= wc;
        if (found && (count == 6'd32)) range_over <= 1'b1;
        if (keep) count <= count + 6'd1;
      end
      if (s2) begin
        slivers <= slivers_new;
        if (slivers_new > 9'd34) time_pending <= 1'b1;
      end
      // ---- fetch ----
      case (state)
        IDLE: if (fetch_start) begin
          state <= READ;
          pos <= count[4:0] - 5'd1;
          more <= (count != 6'd1);
          budget <= 6'd34;
        end
        READ: state <= TAKE;                       // the list answers
        TAKE: begin
          cur <= list_q;
          column <= list_q[6:4];
          left_columns <= list_q[3:0];
          cur_more <= more;
          if (more) begin pos <= pos - 5'd1; more <= (pos != 5'd1); end
          phase <= 2'd0;
          state <= RUN;
        end
        default: if (!hold) begin                  // RUN: 4 clk for each tile line
          phase <= phase + 2'd1;
          if (phase == 2'd1) word0 <= vdata;
          if (phase == 2'd2) begin                 // give the tile line to the writer
            wr_on <= 1'b1;
            wr_step <= 2'd0;
            wr_word0 <= word0;
            wr_word1 <= vdata;
            wr_x <= x0;
            wr_hflip <= c_hflip;
            wr_hidden <= (c_x == 9'd256);
            wr_attr <= {c_pri, c_pal};
          end
          if (phase == 2'd3) begin
            budget <= budget - 6'd1;
            column <= column + 3'd1;
            left_columns <= left_columns - 4'd1;
            if (stop_all) state <= IDLE;
            else if (stop_sprite) begin            // the next sprite of the list is ready
              cur <= list_q;
              column <= list_q[6:4];
              left_columns <= list_q[3:0];
              cur_more <= more;
              if (more) begin pos <= pos - 5'd1; more <= (pos != 5'd1); end
            end
          end
        end
      endcase
    end
  end
endmodule
