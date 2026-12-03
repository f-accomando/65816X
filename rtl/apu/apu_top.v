// apu_top.v - SPC700 + 64 KB ARAM + IPL ROM + 3 timers + 4 S-CPU ports ($2140-$2143) (phase F6).
// Plain Verilog-2001 (no generate, function, or instance parameters).
module apu_top (
  input clk,
  input rst,
  input spc_en,                 // ~1.024 MHz clock enable for SPC700
  input ext_en,                 // extended mode ($5F01 == 2) for 16-voice 44.1 kHz
  // S-CPU bus interface ($2140-$2143, and $5FA0-$5FA3 in mode 2)
  input [23:0] addr,
  input rd,
  input wr,
  input [7:0] wdata,
  output reg [7:0] rdata,
  output hit,
  output reg [7:0] ext_rdata,
  output ext_hit,
  // Debug & audio outputs
  output [15:0] dbg_spc_pc,
  output [7:0] dbg_spc_a,
  output [15:0] audio_l,
  output [15:0] audio_r,
  output audio_valid
);
  assign hit = (addr[22] == 1'b0) && (addr[15:6] == 10'h085); // $2140-$217F (mirrors $2140-$2143)

  // 4 bidirectional ports: cpu_to_spc ($2140-$2143 W -> $F4-$F7 R), spc_to_cpu ($F4-$F7 W -> $2140-$2143 R)
  reg [7:0] cpu_to_spc [0:3];
  reg [7:0] spc_to_cpu [0:3];

  // S-CPU read ($2140-$2143)
  always @(posedge clk) begin
    if (rst) rdata <= 8'd0;
    else rdata <= spc_to_cpu[addr[1:0]];
  end

  // SPC700 bus
  wire [15:0] spc_addr;
  wire spc_rd, spc_wr;
  wire [7:0] spc_wdata;
  wire [7:0] spc_x, spc_y, spc_sp, spc_psw;

  // 64 KB ARAM (single address, registered read -> DP16KD)
  // Shared between SPC700 (clk 0..1 of each spc_en) and S-DSP (free clks when !spc_en && !spc_en_q).
  reg [7:0] aram [0:65535];
  reg [7:0] aram_q, spc_aram_q;
  reg spc_en_q, spc_en_q2;
  always @(posedge clk) begin
    if (rst) begin
      spc_en_q <= 1'b0;
      spc_en_q2 <= 1'b0;
    end else begin
      spc_en_q <= spc_en;
      spc_en_q2 <= spc_en_q;
    end
  end

  wire is_io = (spc_addr[15:4] == 12'h00F);
  wire is_ipl = (spc_addr[15:6] == 10'h3FF);
  wire dsp_aram_req, dsp_aram_we;
  wire [15:0] dsp_aram_addr;
  wire [7:0] dsp_aram_wdata;
  wire dsp2_aram_req, dsp2_aram_we;
  wire [15:0] dsp2_aram_addr;
  wire [7:0] dsp2_aram_wdata;
  reg [7:0] audio16_ctrl;       // [0] 16-voice on, [1] 44.1 kHz rate
  reg [6:0] dsp2_addr;
  wire [7:0] dsp2_rdata;
  wire audio16_en = ext_en && audio16_ctrl[0];
  wire dsp_grant  = dsp_aram_req && !spc_en && !spc_en_q;
  wire dsp2_grant = audio16_en && dsp2_aram_req && !dsp_aram_req && !spc_en && !spc_en_q;
  wire [15:0] aram_addr  = dsp_grant ? dsp_aram_addr  : dsp2_grant ? dsp2_aram_addr  : spc_addr;
  wire        aram_we    = !rst && (dsp_grant ? dsp_aram_we : dsp2_grant ? dsp2_aram_we : (spc_wr && !is_io));
  wire [7:0]  aram_wdata = dsp_grant ? dsp_aram_wdata : dsp2_grant ? dsp2_aram_wdata : spc_wdata;

  always @(posedge clk) begin
    if (aram_we) aram[aram_addr] <= aram_wdata;
    aram_q <= aram[aram_addr];
    if (spc_en_q2) spc_aram_q <= aram_q;
  end

  // 64-byte IPL ROM
  wire [7:0] ipl_d;
  spc700_ipl u_ipl (.addr(spc_addr[5:0]), .data(ipl_d));

  // Internal I/O registers ($00F0-$00FF)
  reg [7:0] test_reg, ctrl_reg, dsp_addr;
  wire [7:0] dsp_rdata;
  reg [7:0] t_div [0:2];
  reg [7:0] t_cnt [0:2];
  reg [3:0] t_out [0:2];
  reg [6:0] prescale;

  wire ipl_en = ctrl_reg[7];
  wire sample_tick = spc_en && (prescale[4:0] == 5'h1F); // 32 kHz (every 32 SPC cycles)

  // 44.1 kHz sample rate generator (25 MHz / 567 = 44,091.7 Hz)
  reg [9:0] rate44_cnt;
  wire tick_44k = (rate44_cnt == 10'd566);
  always @(posedge clk) begin
    if (rst) rate44_cnt <= 10'd0;
    else rate44_cnt <= tick_44k ? 10'd0 : (rate44_cnt + 10'd1);
  end

  wire dsp_tick = (ext_en && audio16_ctrl[1]) ? tick_44k : sample_tick;
  wire [15:0] dsp1_l, dsp1_r, dsp2_l, dsp2_r;
  wire dsp1_valid, dsp2_valid;

  sdsp u_dsp (
    .clk(clk), .rst(rst), .sample_tick(dsp_tick),
    .reg_addr(dsp_addr[6:0]), .reg_we(spc_wr && is_io && (spc_addr[3:0] == 4'h3)),
    .reg_wdata(spc_wdata), .reg_rdata(dsp_rdata),
    .aram_gnt(dsp_grant), .aram_req(dsp_aram_req), .aram_we(dsp_aram_we),
    .aram_addr(dsp_aram_addr), .aram_wdata(dsp_aram_wdata), .aram_rdata(aram_q),
    .audio_l(dsp1_l), .audio_r(dsp1_r), .audio_valid(dsp1_valid)
  );

  // Extended voices 8..15 ($5FA0-$5FA3 in mode 2)
  assign ext_hit = ext_en && !addr[22] && (addr[15:2] == 14'h17E8); // $5FA0-$5FA3
  wire dsp2_we = ext_hit && wr && (addr[1:0] == 2'd2);
  sdsp u_dsp2 (
    .clk(clk), .rst(rst || !audio16_en), .sample_tick(dsp_tick),
    .reg_addr(dsp2_addr), .reg_we(dsp2_we),
    .reg_wdata(wdata), .reg_rdata(dsp2_rdata),
    .aram_gnt(dsp2_grant), .aram_req(dsp2_aram_req), .aram_we(dsp2_aram_we),
    .aram_addr(dsp2_aram_addr), .aram_wdata(dsp2_aram_wdata), .aram_rdata(aram_q),
    .audio_l(dsp2_l), .audio_r(dsp2_r), .audio_valid(dsp2_valid)
  );

  always @(posedge clk) begin
    if (rst || !ext_en) begin
      audio16_ctrl <= 8'd0;
      dsp2_addr <= 7'd0;
      ext_rdata <= 8'd0;
    end else begin
      ext_rdata <= (addr[1:0] == 2'd0) ? audio16_ctrl :
                   (addr[1:0] == 2'd1) ? {1'b0, dsp2_addr} : dsp2_rdata;
      if (ext_hit && wr) begin
        if (addr[1:0] == 2'd0) audio16_ctrl <= wdata;
        if (addr[1:0] == 2'd1) dsp2_addr <= wdata[6:0];
      end
    end
  end

  // Saturating 16-bit mix of voices 0..7 and 8..15
  wire [16:0] sum_l = {dsp1_l[15], dsp1_l} + {dsp2_l[15], dsp2_l};
  wire [16:0] sum_r = {dsp1_r[15], dsp1_r} + {dsp2_r[15], dsp2_r};
  wire [15:0] sat_l = (sum_l[16] != sum_l[15]) ? (sum_l[16] ? 16'h8000 : 16'h7FFF) : sum_l[15:0];
  wire [15:0] sat_r = (sum_r[16] != sum_r[15]) ? (sum_r[16] ? 16'h8000 : 16'h7FFF) : sum_r[15:0];
  assign audio_l = audio16_en ? sat_l : dsp1_l;
  assign audio_r = audio16_en ? sat_r : dsp1_r;
  assign audio_valid = dsp1_valid;

  // Registered I/O and IPL read
  reg is_io_q, use_ipl_q;
  reg [7:0] io_q, ipl_q;
  reg [7:0] io_comb;
  always @* begin
    case (spc_addr[3:0])
      4'h2: io_comb = dsp_addr;
      4'h3: io_comb = dsp_rdata;
      4'h4: io_comb = cpu_to_spc[0];
      4'h5: io_comb = cpu_to_spc[1];
      4'h6: io_comb = cpu_to_spc[2];
      4'h7: io_comb = cpu_to_spc[3];
      4'hD: io_comb = {4'd0, t_out[0]};
      4'hE: io_comb = {4'd0, t_out[1]};
      4'hF: io_comb = {4'd0, t_out[2]};
      default: io_comb = 8'h00;
    endcase
  end

  always @(posedge clk) begin
    is_io_q   <= is_io;
    use_ipl_q <= ipl_en && is_ipl;
    io_q      <= io_comb;
    ipl_q     <= ipl_d;
  end

  wire [7:0] spc_rdata = is_io_q ? io_q : use_ipl_q ? ipl_q : spc_aram_q;

  spc700 u_spc (
    .clk(clk), .rst(rst), .en(spc_en),
    .addr(spc_addr), .rd(spc_rd), .wr(spc_wr), .wdata(spc_wdata), .rdata(spc_rdata),
    .dbg_pc(dbg_spc_pc), .dbg_a(dbg_spc_a),
    .dbg_x(spc_x), .dbg_y(spc_y), .dbg_sp(spc_sp), .dbg_psw(spc_psw)
  );

  // Timers & I/O writes
  wire tick_64k = spc_en && (prescale[3:0] == 4'hF);
  wire tick_8k  = spc_en && (prescale == 7'h7F);

  always @(posedge clk) begin
    if (rst) begin
      cpu_to_spc[0] <= 8'd0; cpu_to_spc[1] <= 8'd0; cpu_to_spc[2] <= 8'd0; cpu_to_spc[3] <= 8'd0;
      spc_to_cpu[0] <= 8'd0; spc_to_cpu[1] <= 8'd0; spc_to_cpu[2] <= 8'd0; spc_to_cpu[3] <= 8'd0;
      test_reg <= 8'h0A;
      ctrl_reg <= 8'h80; // IPL ROM enabled after reset
      dsp_addr <= 8'd0;
      t_div[0] <= 8'd0; t_div[1] <= 8'd0; t_div[2] <= 8'd0;
      t_cnt[0] <= 8'd0; t_cnt[1] <= 8'd0; t_cnt[2] <= 8'd0;
      t_out[0] <= 4'd0; t_out[1] <= 4'd0; t_out[2] <= 4'd0;
      prescale <= 7'd0;
    end else begin
      if (spc_en) prescale <= prescale + 7'd1;

      // S-CPU writes to $2140-$2143
      if (hit && wr) begin
        cpu_to_spc[addr[1:0]] <= wdata;
      end

      // SPC700 I/O reads (clear timer output on $FD-$FF)
      if (spc_rd && is_io) begin
        if (spc_addr[3:0] == 4'hD) t_out[0] <= 4'd0;
        if (spc_addr[3:0] == 4'hE) t_out[1] <= 4'd0;
        if (spc_addr[3:0] == 4'hF) t_out[2] <= 4'd0;
      end

      // SPC700 I/O writes ($F0-$FF)
      if (spc_wr && is_io) begin
        case (spc_addr[3:0])
          4'h0: test_reg <= spc_wdata;
          4'h1: begin
            ctrl_reg <= spc_wdata;
            if (spc_wdata[4]) begin cpu_to_spc[0] <= 8'd0; cpu_to_spc[1] <= 8'd0; end
            if (spc_wdata[5]) begin cpu_to_spc[2] <= 8'd0; cpu_to_spc[3] <= 8'd0; end
            if (spc_wdata[0] && !ctrl_reg[0]) begin t_cnt[0] <= 8'd0; t_out[0] <= 4'd0; end
            if (spc_wdata[1] && !ctrl_reg[1]) begin t_cnt[1] <= 8'd0; t_out[1] <= 4'd0; end
            if (spc_wdata[2] && !ctrl_reg[2]) begin t_cnt[2] <= 8'd0; t_out[2] <= 4'd0; end
          end
          4'h2: dsp_addr <= spc_wdata;
          4'h3: ; // handled by u_dsp
          4'h4: spc_to_cpu[0] <= spc_wdata;
          4'h5: spc_to_cpu[1] <= spc_wdata;
          4'h6: spc_to_cpu[2] <= spc_wdata;
          4'h7: spc_to_cpu[3] <= spc_wdata;
          4'hA: t_div[0] <= spc_wdata;
          4'hB: t_div[1] <= spc_wdata;
          4'hC: t_div[2] <= spc_wdata;
          default: ;
        endcase
      end

      // Timer counting
      if (tick_8k) begin
        if (ctrl_reg[0]) begin
          if ((t_cnt[0] + 8'd1) == t_div[0]) begin
            t_cnt[0] <= 8'd0;
            t_out[0] <= t_out[0] + 4'd1;
          end else begin
            t_cnt[0] <= t_cnt[0] + 8'd1;
          end
        end
        if (ctrl_reg[1]) begin
          if ((t_cnt[1] + 8'd1) == t_div[1]) begin
            t_cnt[1] <= 8'd0;
            t_out[1] <= t_out[1] + 4'd1;
          end else begin
            t_cnt[1] <= t_cnt[1] + 8'd1;
          end
        end
      end
      if (tick_64k && ctrl_reg[2]) begin
        if ((t_cnt[2] + 8'd1) == t_div[2]) begin
          t_cnt[2] <= 8'd0;
          t_out[2] <= t_out[2] + 4'd1;
        end else begin
          t_cnt[2] <= t_cnt[2] + 8'd1;
        end
      end
    end
  end
endmodule
