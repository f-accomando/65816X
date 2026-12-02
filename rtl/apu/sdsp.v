// sdsp.v - SNES S-DSP 8-voice 32 kHz audio processor (phase F6).
// Plain Verilog-2001 (no generate, function, instance parameters, / or %).
// Time-multiplexes one BRR/ADSR/mixer pipeline across voices 0..7 on each 32 kHz sample_tick.
module sdsp (
  input clk,
  input rst,
  input sample_tick,            // 32 kHz pulse (every 32 SPC700 cycles)
  // Register access from SPC700 ($F2/$F3)
  input [6:0] reg_addr,
  input reg_we,
  input [7:0] reg_wdata,
  output [7:0] reg_rdata,
  // Shared ARAM read/write port (used between SPC700 cycles)
  input aram_busy,              // 1 while SPC700 is using ARAM
  output reg aram_req,
  output reg aram_we,
  output reg [15:0] aram_addr,
  output reg [7:0] aram_wdata,
  input [7:0] aram_rdata,
  // 16-bit signed stereo output at 32 kHz
  output reg signed [15:0] audio_l,
  output reg signed [15:0] audio_r,
  output reg audio_valid
);
  // 128-byte DSP register file
  reg [7:0] regs [0:127];

  // Global register shortcuts
  wire [7:0] mvol_l = regs[7'h0C];
  wire [7:0] mvol_r = regs[7'h1C];
  wire [7:0] kon    = regs[7'h4C];
  wire [7:0] koff   = regs[7'h5C];
  wire [7:0] flg    = regs[7'h6C];
  wire [7:0] dir    = regs[7'h5D];

  // Per-voice state (8 voices)
  reg [15:0] v_brr_addr [0:7];
  reg [4:0]  v_brr_nib  [0:7];  // 0..15 nibble index inside current 9-byte block
  reg [7:0]  v_brr_hdr  [0:7];
  reg signed [15:0] v_s1 [0:7];
  reg signed [15:0] v_s2 [0:7];
  reg [15:0] v_pitch_cnt [0:7]; // [15:12] = step, [11:0] = frac
  reg [10:0] v_env [0:7];       // 0..2047
  reg [1:0]  v_env_st [0:7];    // 0:Attack, 1:Decay, 2:Sustain, 3:Release
  reg [7:0]  v_envx [0:7];
  reg [7:0]  v_outx [0:7];
  reg [7:0]  endx;
  reg [15:0] sample_cnt;        // global sample counter for envelope rates

  // Register read (ENVX and OUTX return live voice state)
  wire [2:0] r_v = reg_addr[6:4];
  wire [3:0] r_f = reg_addr[3:0];
  assign reg_rdata = (r_f == 4'h8) ? v_envx[r_v] :
                     (r_f == 4'h9) ? v_outx[r_v] :
                     (reg_addr == 7'h7C) ? endx : regs[reg_addr];

  // Voice sequencer states
  localparam [3:0]
    S_IDLE     = 4'd0,
    S_VSTART   = 4'd1,
    S_DIR_L    = 4'd2,
    S_DIR_H    = 4'd3,
    S_DIR_DONE = 4'd4,
    S_HDR_RD   = 4'd5,
    S_HDR_WAIT = 4'd6,
    S_BRR_RD   = 4'd7,
    S_BRR_WAIT = 4'd8,
    S_BRR_DEC  = 4'd9,
    S_ENV      = 4'd10,
    S_MIX      = 4'd11,
    S_NEXT_V   = 4'd12,
    S_OUT      = 4'd13;

  reg [3:0] st;
  reg [2:0] v;
  reg [7:0] kon_latch, koff_latch;
  reg [15:0] ptr_tmp;
  reg [7:0] brr_byte;
  reg [4:0] nib_need;
  reg signed [19:0] acc_l, acc_r;

  // Current voice register fields
  wire [6:0] vbase = {v, 4'h0};
  wire signed [7:0] v_voll  = regs[vbase | 7'h00];
  wire signed [7:0] v_volr  = regs[vbase | 7'h01];
  wire [13:0] v_pitch = {regs[vbase | 7'h03][5:0], regs[vbase | 7'h02]};
  wire [7:0]  v_srcn  = regs[vbase | 7'h04];
  wire [7:0]  v_adsr1 = regs[vbase | 7'h05];
  wire [7:0]  v_adsr2 = regs[vbase | 7'h06];
  wire [7:0]  v_gain  = regs[vbase | 7'h07];

  // BRR ADPCM decode combinational logic
  wire [3:0] brr_shift = v_brr_hdr[v][7:4];
  wire [1:0] brr_filt  = v_brr_hdr[v][3:2];
  wire [3:0] raw_nib   = v_brr_nib[v][0] ? aram_rdata[3:0] : aram_rdata[7:4];
  wire signed [15:0] nib_ext = {{12{raw_nib[3]}}, raw_nib};
  wire signed [15:0] shifted = (brr_shift > 4'd12) ? (raw_nib[3] ? -16'sd2048 : 16'sd0)
                                                   : ((nib_ext <<< brr_shift) >>> 1);
  wire signed [17:0] s1_ext = {{2{v_s1[v][15]}}, v_s1[v]};
  wire signed [17:0] s2_ext = {{2{v_s2[v][15]}}, v_s2[v]};
  reg signed [17:0] filt_sum;
  always @* begin
    case (brr_filt)
      2'd0: filt_sum = {{2{shifted[15]}}, shifted};
      2'd1: filt_sum = {{2{shifted[15]}}, shifted} + s1_ext - (s1_ext >>> 4);
      2'd2: filt_sum = {{2{shifted[15]}}, shifted} + (s1_ext <<< 1) - ((s1_ext * 18'sd3) >>> 5)
                       - s2_ext + (s2_ext >>> 4);
      default: filt_sum = {{2{shifted[15]}}, shifted} + (s1_ext <<< 1) - ((s1_ext * 18'sd13) >>> 6)
                          - s2_ext + ((s2_ext * 18'sd3) >>> 4);
    endcase
  end
  wire signed [15:0] brr_clamped = (filt_sum > 18'sd32767)  ? 16'sd32767 :
                                   (filt_sum < -18'sd32768) ? -16'sd32768 : filt_sum[15:0];

  // Voice sample * envelope -> 16-bit signed
  wire signed [26:0] env_prod = v_s1[v] * $signed({1'b0, v_env[v]});
  wire signed [15:0] v_samp = env_prod[26:11];
  wire signed [23:0] prod_l = v_samp * v_voll;
  wire signed [23:0] prod_r = v_samp * v_volr;

  // Master volume + clamp
  wire signed [7:0] mv_l_s = mvol_l;
  wire signed [7:0] mv_r_s = mvol_r;
  wire signed [27:0] out_l_full = (acc_l * mv_l_s) >>> 7;
  wire signed [27:0] out_r_full = (acc_r * mv_r_s) >>> 7;

  integer i;
  always @(posedge clk) begin
    audio_valid <= 1'b0;
    aram_req <= 1'b0;
    aram_we  <= 1'b0;

    if (rst) begin
      st <= S_IDLE;
      v <= 3'd0;
      kon_latch <= 8'd0;
      koff_latch <= 8'd0;
      endx <= 8'd0;
      sample_cnt <= 16'd0;
      audio_l <= 16'sd0;
      audio_r <= 16'sd0;
      acc_l <= 20'sd0;
      acc_r <= 20'sd0;
      aram_addr <= 16'd0;
      aram_wdata <= 8'd0;
      for (i = 0; i < 8; i = i + 1) begin
        v_brr_addr[i] <= 16'd0;
        v_brr_nib[i] <= 5'd0;
        v_brr_hdr[i] <= 8'd0;
        v_s1[i] <= 16'sd0;
        v_s2[i] <= 16'sd0;
        v_pitch_cnt[i] <= 16'd0;
        v_env[i] <= 11'd0;
        v_env_st[i] <= 2'd3;
        v_envx[i] <= 8'd0;
        v_outx[i] <= 8'd0;
      end
      for (i = 0; i < 128; i = i + 1) regs[i] <= 8'd0;
      regs[7'h6C] <= 8'hE0; // FLG: soft reset + mute + echo disable
    end else begin
      if (reg_we) begin
        regs[reg_addr] <= reg_wdata;
        if (reg_addr == 7'h4C) kon_latch  <= kon_latch  | reg_wdata;
        if (reg_addr == 7'h5C) koff_latch <= koff_latch | reg_wdata;
        if (reg_addr == 7'h7C) endx <= 8'd0;
      end

      case (st)
        S_IDLE: begin
          if (sample_tick) begin
            sample_cnt <= sample_cnt + 16'd1;
            acc_l <= 20'sd0;
            acc_r <= 20'sd0;
            v <= 3'd0;
            st <= S_VSTART;
          end
        end

        S_VSTART: begin
          if (flg[7]) begin // Soft reset
            v_env[v] <= 11'd0;
            v_env_st[v] <= 2'd3;
            st <= S_NEXT_V;
          end else if (kon_latch[v]) begin
            kon_latch[v] <= 1'b0;
            endx[v] <= 1'b0;
            v_env[v] <= 11'd0;
            v_env_st[v] <= 2'd0; // Attack
            v_s1[v] <= 16'sd0;
            v_s2[v] <= 16'sd0;
            v_brr_nib[v] <= 5'd0;
            v_pitch_cnt[v] <= 16'd0;
            st <= S_DIR_L;
          end else begin
            if (koff_latch[v]) begin
              koff_latch[v] <= 1'b0;
              v_env_st[v] <= 2'd3; // Release
            end
            v_pitch_cnt[v] <= {4'd0, v_pitch_cnt[v][11:0]} + {2'd0, v_pitch};
            st <= S_HDR_RD;
          end
        end

        S_DIR_L: if (!aram_busy) begin
          aram_req  <= 1'b1;
          aram_addr <= {dir, 8'h00} + {6'd0, v_srcn, 2'b00};
          st <= S_DIR_H;
        end
        S_DIR_H: begin
          // wait 1 clk for aram_rdata while issuing high byte read next free clk
          st <= S_DIR_DONE;
        end
        S_DIR_DONE: if (!aram_busy) begin
          ptr_tmp[7:0] <= aram_rdata;
          aram_req  <= 1'b1;
          aram_addr <= {dir, 8'h00} + {6'd0, v_srcn, 2'b01};
          st <= S_HDR_RD;
          // Reuse S_HDR_WAIT? Let's latch high byte cleanly
          nib_need <= 5'd1; // flag: coming from DIR
        end

        S_HDR_RD: begin
          if (nib_need == 5'd1) begin
            v_brr_addr[v] <= {aram_rdata, ptr_tmp[7:0]};
            nib_need <= 5'd0;
          end
          if (!aram_busy) begin
            aram_req  <= 1'b1;
            aram_addr <= (nib_need == 5'd1) ? {aram_rdata, ptr_tmp[7:0]} : v_brr_addr[v];
            st <= S_HDR_WAIT;
          end
        end
        S_HDR_WAIT: begin
          st <= S_BRR_RD;
        end
        S_BRR_RD: begin
          v_brr_hdr[v] <= aram_rdata;
          // If pitch_cnt[15:12] > 0 or first sample, decode next nibble(s)
          if (v_pitch_cnt[v][15:12] != 4'd0) begin
            if (!aram_busy) begin
              aram_req  <= 1'b1;
              aram_addr <= v_brr_addr[v] + 16'd1 + {13'd0, v_brr_nib[v][3:1]};
              st <= S_BRR_WAIT;
            end
          end else begin
            st <= S_ENV;
          end
        end
        S_BRR_WAIT: begin
          st <= S_BRR_DEC;
        end
        S_BRR_DEC: begin
          brr_byte <= aram_rdata;
          // Decode 1 nibble per step until pitch_cnt[15:12] == 0
          v_s2[v] <= v_s1[v];
          v_s1[v] <= brr_clamped;
          v_pitch_cnt[v][15:12] <= v_pitch_cnt[v][15:12] - 4'd1;
          if (v_brr_nib[v] == 5'd15) begin
            v_brr_nib[v] <= 5'd0;
            if (v_brr_hdr[v][0]) begin // end bit
              endx[v] <= 1'b1;
              if (!v_brr_hdr[v][1]) begin // no loop -> release & mute
                v_env_st[v] <= 2'd3;
                v_env[v] <= 11'd0;
              end else begin
                v_brr_addr[v] <= v_brr_addr[v] + 16'd9; // loop ptr handled on next KON or dir
              end
            end else begin
              v_brr_addr[v] <= v_brr_addr[v] + 16'd9;
            end
          end else begin
            v_brr_nib[v] <= v_brr_nib[v] + 5'd1;
          end
          if (v_pitch_cnt[v][15:12] > 4'd1) begin
            st <= S_HDR_RD;
          end else begin
            st <= S_ENV;
          end
        end

        S_ENV: begin
          if (v_env_st[v] == 2'd3) begin // Release
            v_env[v] <= (v_env[v] > 11'd8) ? (v_env[v] - 11'd8) : 11'd0;
          end else if (!v_adsr1[7]) begin // Direct GAIN
            if (!v_gain[7]) v_env[v] <= {v_gain[6:0], 4'd0};
            else if (v_gain[6]) v_env[v] <= (v_env[v] < 11'd2015) ? (v_env[v] + 11'd32) : 11'd2047;
            else v_env[v] <= (v_env[v] > 11'd32) ? (v_env[v] - 11'd32) : 11'd0;
          end else begin
            case (v_env_st[v])
              2'd0: begin // Attack
                if (v_env[v] >= 11'd2015) begin
                  v_env[v] <= 11'd2047;
                  v_env_st[v] <= 2'd1;
                end else begin
                  v_env[v] <= v_env[v] + ({7'd0, v_adsr1[3:0]} << 3) + 11'd8;
                end
              end
              2'd1: begin // Decay
                if (v_env[v][10:8] <= v_adsr2[7:5]) begin
                  v_env_st[v] <= 2'd2;
                end else begin
                  v_env[v] <= v_env[v] - ({8'd0, v_adsr1[6:4]} + 11'd1);
                end
              end
              2'd2: begin // Sustain
                if (v_env[v] > {6'd0, v_adsr2[4:0]})
                  v_env[v] <= v_env[v] - ({6'd0, v_adsr2[4:0]} >> 2);
              end
              default: ;
            endcase
          end
          v_envx[v] <= {1'b0, v_env[v][10:4]};
          v_outx[v] <= v_samp[15:8];
          st <= S_MIX;
        end

        S_MIX: begin
          acc_l <= acc_l + (prod_l >>> 7);
          acc_r <= acc_r + (prod_r >>> 7);
          st <= S_NEXT_V;
        end

        S_NEXT_V: begin
          if (v == 3'd7) st <= S_OUT;
          else begin
            v <= v + 3'd1;
            st <= S_VSTART;
          end
        end

        S_OUT: begin
          if (flg[6]) begin // Mute
            audio_l <= 16'sd0;
            audio_r <= 16'sd0;
          end else begin
            audio_l <= (out_l_full > 28'sd32767)  ? 16'sd32767 :
                       (out_l_full < -28'sd32768) ? -16'sd32768 : out_l_full[15:0];
            audio_r <= (out_r_full > 28'sd32767)  ? 16'sd32767 :
                       (out_r_full < -28'sd32768) ? -16'sd32768 : out_r_full[15:0];
          end
          audio_valid <= 1'b1;
          st <= S_IDLE;
        end

        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
