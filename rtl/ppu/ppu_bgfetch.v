// ppu_bgfetch.v - the fetch sequencer of the backgrounds, in the PPU1: one for all layers, on the
// render port of the video memory.
// A line is cut in slots of 8 dots, the first one at dot 6. In slot p the sequencer reads, for each
// background of the mode, the map entry and the tile line of tile column p (column 0 holds screen
// pixel 0). Slot p + 2 draws the pixels 8p to 8p + 7, from the columns p and p + 1. ppu_bgpix.v
// keeps them.
// Offset per tile (modes 2, 4, 6): before the layers of a column p > 0, the sequencer reads the map
// of background 3 for column p - 1: row 0 (scroll across) and row 1 (scroll down). Mode 4 reads
// one word, whose bit 15 says which scroll it replaces. Bit 13 makes a word valid for background
// 1, bit 14 for background 2.
// Words of a tile line: one for each pair of bit planes. In the 512 modes (5 and 6) a column has
// two tiles, n and n + 1.
// A layer takes 2 clk and 1 clk for each word (at most 6). A slot has at least 32 clk.
// Mosaic: a layer with its bit of $2106 reads the first line of the block (ppu_mosaic.v). The
// offset table does not change.
// Interlace ($2133 bit 0) in the modes 5 and 6: line v of field f shows row 2v + f.
// The registers are read while the sequencer works.
module ppu_bgfetch (
  input clk,
  input rst,
  input dot_en,
  input [8:0] hdot,
  input [8:0] vcnt,
  input overscan,
  input [7:0] bgmode,
  input [7:0] bg1sc, input [7:0] bg2sc, input [7:0] bg3sc, input [7:0] bg4sc,
  input [7:0] bg12nba, input [7:0] bg34nba,
  input [9:0] bg1hofs, input [9:0] bg2hofs, input [9:0] bg3hofs, input [9:0] bg4hofs,
  input [9:0] bg1vofs, input [9:0] bg2vofs, input [9:0] bg3vofs, input [9:0] bg4vofs,
  input [3:0] mosaic_on,        // $2106 bits 3 to 0
  input [3:0] mosaic_line,      // the number of this line in its block
  input interlace,              // $2133 bit 0
  input field,
  output reg [14:0] vaddr,     // render port of the video memory
  input [15:0] vdata,           // the word at vaddr, one clk later
  output slot_start,            // the first clk of a slot: the layers take over the fetched tile
  output reg [3:0] load,        // one pulse: the tile of a layer is ready on the next outputs
  output reg [4:0] attr,        // horizontal mirror, priority, palette (3 bits)
  output reg [63:0] planes      // pairs 0 to 3; in the 512 modes: pairs 0-1 of tile n, then of n + 1
);
  wire [8:0] vlast = overscan ? 9'd239 : 9'd224;
  wire line_on = (vcnt >= 9'd1) && (vcnt <= vlast);
  wire [8:0] pos = hdot - 9'd6;
  wire in_window = (hdot >= 9'd6) && (hdot < 9'd278);
  assign slot_start = dot_en && in_window && (pos[2:0] == 3'd0);

  // ---- the mode ----
  wire [2:0] mode = bgmode[2:0];
  wire hires = (mode == 3'd5) || (mode == 3'd6);
  wire offsets = (mode == 3'd2) || (mode == 3'd4) || (mode == 3'd6);
  wire [2:0] layers = (mode == 3'd0) ? 3'd4 : (mode == 3'd1) ? 3'd3 : (mode == 3'd7) ? 3'd0 :
                      (mode == 3'd6) ? 3'd1 : 3'd2;

  localparam IDLE = 2'd0, OFFSET = 2'd1, LAYER = 2'd2;
  reg [1:0] state;
  reg [1:0] layer;
  reg [2:0] phase;
  reg [5:0] column;             // tile column of the line, 0 to 33
  reg [15:0] offset_a, offset_b;
  reg [4:0] attr_q;
  reg [9:0] tile_q;
  reg [2:0] row_q;
  reg [63:0] gather;

  // ---- the registers of the current layer ----
  reg [7:0] sc;
  reg [3:0] nba;
  reg [9:0] hofs, vofs;
  reg big, blocks;
  always @* begin
    case (layer)
      2'd0: begin sc = bg1sc; nba = bg12nba[3:0]; hofs = bg1hofs; vofs = bg1vofs; big = bgmode[4]; blocks = mosaic_on[0]; end
      2'd1: begin sc = bg2sc; nba = bg12nba[7:4]; hofs = bg2hofs; vofs = bg2vofs; big = bgmode[5]; blocks = mosaic_on[1]; end
      2'd2: begin sc = bg3sc; nba = bg34nba[3:0]; hofs = bg3hofs; vofs = bg3vofs; big = bgmode[6]; blocks = mosaic_on[2]; end
      default: begin sc = bg4sc; nba = bg34nba[7:4]; hofs = bg4hofs; vofs = bg4vofs; big = bgmode[7]; blocks = mosaic_on[3]; end
    endcase
  end
  wire [8:0] line = vcnt - (blocks ? {5'd0, mosaic_line} : 9'd0);

  // pairs of bit planes: 1, 2, or 4
  wire [2:0] pairs = (mode == 3'd0) ? 3'd1 :
                     (layer == 2'd0) ? (((mode == 3'd3) || (mode == 3'd4)) ? 3'd4 : 3'd2) :
                     (layer == 2'd1) ? (((mode == 3'd4) || (mode == 3'd5)) ? 3'd1 : 3'd2) : 3'd1;
  wire [2:0] words = hires ? {pairs[1:0], 1'b0} : pairs;

  // ---- offset per tile ----
  // valid for the layers 0 and 1 of a column that is not the first one
  wire may_offset = offsets && (column != 6'd0) && !layer[1];
  wire valid_a = layer[0] ? offset_a[14] : offset_a[13];
  wire valid_b = layer[0] ? offset_b[14] : offset_b[13];
  wire across = may_offset && valid_a && !((mode == 3'd4) && offset_a[15]);
  wire down = may_offset && ((mode == 3'd4) ? (valid_a && offset_a[15]) : valid_b);
  wire [6:0] coarse = across ? offset_a[9:3] : hofs[9:3];
  wire [9:0] vscroll = down ? ((mode == 3'd4) ? offset_a[9:0] : offset_b[9:0]) : vofs;

  // ---- map address: for the current layer, or for the offset table in background 3 ----
  wire [9:0] px = {1'b0, column, 3'b000} + {coarse, 3'b000};
  // with interlace, the 512 modes have 448 rows: each field draws one row of two. A mosaic block
  // shows its first row in both fields.
  wire double_down = hires && interlace;
  wire [9:0] down_line = double_down ? {line, field && !blocks} : {1'b0, line};
  wire [9:0] py = down_line + vscroll;
  wire [5:0] left_column = column - 6'd1;
  wire [9:0] ox = {1'b0, left_column, 3'b000} + {bg3hofs[9:3], 3'b000};
  wire [9:0] oy = bg3vofs + ((phase == 3'd0) ? 10'd0 : 10'd8);

  wire table_read = (state == OFFSET);
  wire [9:0] m_x = table_read ? ox : px;
  wire [9:0] m_y = table_read ? oy : py;
  wire [7:0] m_sc = table_read ? bg3sc : sc;
  wire m_tall = table_read ? bgmode[6] : big;
  wire m_wide = m_tall && !hires;                  // in the 512 modes a map entry is 8 pixels of 256
  wire [6:0] tx = m_wide ? {1'b0, m_x[9:4]} : m_x[9:3];
  wire [6:0] ty = m_tall ? {1'b0, m_y[9:4]} : m_y[9:3];
  wire right = m_sc[0] && tx[5];
  wire below = m_sc[1] && ty[5];
  wire [14:0] base = {m_sc[6:2], 10'd0};           // bit 7 of $210x is outside the 32K words
  wire [14:0] screen = (right ? 15'h0400 : 15'h0000) + (below ? (m_sc[0] ? 15'h0800 : 15'h0400) : 15'h0000);
  wire [14:0] map_addr = base + screen + {5'd0, ty[4:0], tx[4:0]};

  // ---- tile address ----
  // word w of the line: pair w, or in the 512 modes pair w of tile n, then of tile n + 1
  wire mirror_x = vdata[14];
  wire mirror_y = vdata[15];
  wire sub_x = big && !hires && (px[3] ^ mirror_x);
  wire sub_y = big && (py[3] ^ mirror_y);
  wire [9:0] tile = vdata[9:0] + {9'd0, sub_x} + {5'd0, sub_y, 4'd0};
  wire [2:0] row = mirror_y ? (3'd7 - py[2:0]) : py[2:0];

  wire [2:0] w_issue = phase - 3'd1;               // the word whose address goes out now
  wire second = hires && (w_issue >= pairs);
  wire [2:0] pair_issue = second ? (w_issue - pairs) : w_issue;
  wire [9:0] t_now = ((phase == 3'd1) ? tile : tile_q) + {9'd0, second};
  wire [2:0] r_now = (phase == 3'd1) ? row : row_q;
  // 8, 16, or 32 words for each tile
  wire [14:0] tile_offset = (pairs == 3'd4) ? {t_now, 5'd0} : (pairs == 3'd2) ? {1'b0, t_now, 4'd0} :
                            {2'b00, t_now, 3'd0};
  wire [14:0] tile_addr = {nba[2:0], 12'd0} + tile_offset + {10'd0, pair_issue[1:0], 3'b000} + {12'd0, r_now};

  always @* begin
    if (table_read || (phase == 3'd0)) vaddr = map_addr;
    else vaddr = tile_addr;
  end

  // the place in the 64 bits of the word that arrives now (the one asked 1 clk before)
  wire [2:0] w_here = phase - 3'd2;
  wire here_second = hires && (w_here >= pairs);
  wire [2:0] here_pair = here_second ? (w_here - pairs) : w_here;
  wire [1:0] place = hires ? {here_second, here_pair[0]} : here_pair[1:0];
  wire [5:0] shift = {place, 4'd0};
  wire [63:0] arrived = {48'd0, vdata} << shift;
  wire [63:0] gathered = gather | arrived;
  wire last_word = (phase == words + 3'd1);

  always @(posedge clk) begin
    load <= 4'd0;
    if (rst) begin
      state <= IDLE; layer <= 2'd0; phase <= 3'd0; column <= 6'd0;
    end else if (slot_start && line_on) begin
      state <= (layers == 3'd0) ? IDLE : ((offsets && (pos[8:3] != 6'd0)) ? OFFSET : LAYER);
      layer <= 2'd0;
      phase <= 3'd0;
      column <= pos[8:3];
    end else if (state == OFFSET) begin
      phase <= phase + 3'd1;
      if (phase == 3'd1) offset_a <= vdata;
      if (phase == 3'd2) begin
        offset_b <= vdata;
        state <= LAYER;
        phase <= 3'd0;
      end
    end else if (state == LAYER) begin
      phase <= phase + 3'd1;
      if (phase == 3'd1) begin
        attr_q <= {vdata[14], vdata[13], vdata[12:10]};
        tile_q <= tile;
        row_q <= row;
        gather <= 64'd0;
      end
      if (phase >= 3'd2) begin
        gather <= gathered;
        if (last_word) begin
          load <= 4'b0001 << layer;
          attr <= attr_q;
          planes <= gathered;
          layer <= layer + 2'd1;
          phase <= 3'd0;
          if ({1'b0, layer} + 3'd1 >= layers) state <= IDLE;
        end
      end
    end
  end
endmodule
