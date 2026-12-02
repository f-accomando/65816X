// sdsp.v - SNES S-DSP 8-voice 32 kHz audio processor (phase F6).
// Plain Verilog-2001 (no generate, function, instance parameters, signed, for, /, or %).
// Includes: BRR ADPCM decode, 4-tap interpolation, ADSR/GAIN envelope, 15-bit noise,
// and 8-tap FIR echo buffer in shared ARAM.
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
  input aram_gnt,               // 1 in the clk ARAM takes the request
  output reg aram_req,
  output reg aram_we,
  output reg [15:0] aram_addr,
  output reg [7:0] aram_wdata,
  input [7:0] aram_rdata,
  // 16-bit two's-complement stereo output at 32 kHz
  output reg [15:0] audio_l,
  output reg [15:0] audio_r,
  output reg audio_valid
);
  // 128-byte DSP register file
  reg [7:0] regs [0:127];

  // Global register shortcuts
  wire [7:0] mvol_l = regs[7'h0C];
  wire [7:0] mvol_r = regs[7'h1C];
  wire [7:0] evol_l = regs[7'h2C];
  wire [7:0] evol_r = regs[7'h3C];
  wire [7:0] efb    = regs[7'h0D];
  wire [7:0] non    = regs[7'h3D];
  wire [7:0] eon    = regs[7'h4D];
  wire [7:0] dir    = regs[7'h5D];
  wire [7:0] esa    = regs[7'h6D];
  wire [7:0] edl_r  = regs[7'h7D];
  wire [3:0] edl    = edl_r[3:0];
  wire [7:0] flg    = regs[7'h6C];

  // Per-voice state (8 voices)
  reg [15:0] v_brr_addr [0:7];
  reg [4:0]  v_brr_nib  [0:7];
  reg [7:0]  v_brr_hdr  [0:7];
  reg [15:0] v_s1 [0:7];
  reg [15:0] v_s2 [0:7];
  reg [15:0] v_s3 [0:7];
  reg [15:0] v_s4 [0:7];
  reg [15:0] v_pitch_cnt [0:7];
  reg [10:0] v_env [0:7];
  reg [1:0]  v_env_st [0:7];
  reg [7:0]  v_envx [0:7];
  reg [7:0]  v_outx [0:7];
  reg [7:0]  v_active;
  reg [7:0]  endx;

  // 15-bit noise LFSR
  reg [14:0] noise_lfsr;
  reg [11:0] noise_cnt;
  wire [15:0] noise_samp = {noise_lfsr[14], noise_lfsr, 1'b0};

  // Echo buffer state (8-tap FIR history)
  reg [12:0] echo_pos;
  reg [15:0] eh_l [0:7];
  reg [15:0] eh_r [0:7];
  reg [2:0]  fir_idx;
  reg [23:0] efir_l, efir_r;
  reg [15:0] el_in, er_in;
  reg [15:0] ew_l, ew_r;

  // Register read (ENVX and OUTX return live voice state)
  wire [2:0] r_v = reg_addr[6:4];
  wire [3:0] r_f = reg_addr[3:0];
  assign reg_rdata = (r_f == 4'h8) ? v_envx[r_v] :
                     (r_f == 4'h9) ? v_outx[r_v] :
                     (reg_addr == 7'h7C) ? endx : regs[reg_addr];

  // Voice & Echo sequencer states
  localparam
    S_IDLE      = 5'd0,
    S_VSTART    = 5'd1,
    S_DIR_L     = 5'd2,
    S_DIR_H     = 5'd3,
    S_DIR_DONE  = 5'd4,
    S_HDR_RD    = 5'd5,
    S_HDR_WAIT  = 5'd6,
    S_BRR_RD    = 5'd7,
    S_BRR_DEC   = 5'd8,
    S_ENV       = 5'd9,
    S_MIX       = 5'd10,
    S_NEXT_V    = 5'd11,
    S_ECHO_RD0  = 5'd12,
    S_ECHO_RD0W = 5'd13,
    S_ECHO_RD1  = 5'd14,
    S_ECHO_RD1W = 5'd15,
    S_ECHO_RD2  = 5'd16,
    S_ECHO_RD2W = 5'd17,
    S_ECHO_RD3  = 5'd18,
    S_ECHO_RD3W = 5'd19,
    S_ECHO_FIR  = 5'd20,
    S_ECHO_WR0  = 5'd21,
    S_ECHO_WR1  = 5'd22,
    S_ECHO_WR2  = 5'd23,
    S_ECHO_WR3  = 5'd24,
    S_OUT       = 5'd25,
    S_ECHO_SUM  = 5'd26,
    S_ENV2      = 5'd27;

  reg [4:0] st;
  reg [2:0] v;
  reg [7:0] kon_latch, koff_latch;
  reg [15:0] ptr_tmp;
  reg [4:0] nib_need;
  reg [19:0] acc_l, acc_r, eacc_l, eacc_r;
  reg [15:0] interp_samp, env_samp;

  // Current voice register fields
  wire [6:0] vbase = {v, 4'h0};
  wire [7:0]  v_voll    = regs[vbase | 7'h00];
  wire [7:0]  v_volr    = regs[vbase | 7'h01];
  wire [7:0]  v_pitch_l = regs[vbase | 7'h02];
  wire [7:0]  v_pitch_h = regs[vbase | 7'h03];
  wire [13:0] v_pitch   = {v_pitch_h[5:0], v_pitch_l};
  wire [7:0]  v_srcn    = regs[vbase | 7'h04];
  wire [7:0]  v_adsr1   = regs[vbase | 7'h05];
  wire [7:0]  v_adsr2   = regs[vbase | 7'h06];
  wire [7:0]  v_gain    = regs[vbase | 7'h07];
  wire [7:0]  v_hdr     = v_brr_hdr[v];
  wire [4:0]  v_nib     = v_brr_nib[v];
  wire [15:0] v_pcnt    = v_pitch_cnt[v];
  wire [10:0] v_env_cur = v_env[v];

  // BRR ADPCM decode
  wire [3:0] brr_shift = v_hdr[7:4];
  wire [1:0] brr_filt  = v_hdr[3:2];
  wire [3:0] raw_nib   = v_nib[0] ? aram_rdata[3:0] : aram_rdata[7:4];
  wire [15:0] nib_ext  = {{12{raw_nib[3]}}, raw_nib};
  wire [15:0] nib_shl  = nib_ext << brr_shift;
  wire [15:0] shifted  = (brr_shift > 4'd12) ? (raw_nib[3] ? 16'hF800 : 16'h0000)
                                             : {nib_shl[15], nib_shl[15:1]};
  wire [15:0] vs1 = v_s1[v];
  wire [15:0] vs2 = v_s2[v];
  wire [15:0] vs3 = v_s3[v];
  wire [15:0] vs4 = v_s4[v];
  wire [17:0] s1_ext = {{2{vs1[15]}}, vs1};
  wire [17:0] s2_ext = {{2{vs2[15]}}, vs2};
  wire [17:0] s1_asr4 = {{4{s1_ext[17]}}, s1_ext[17:4]};
  wire [17:0] s2_asr4 = {{4{s2_ext[17]}}, s2_ext[17:4]};
  wire [17:0] s1_m3   = (s1_ext << 1) + s1_ext;
  wire [17:0] s1_m13  = (s1_ext << 3) + (s1_ext << 2) + s1_ext;
  wire [17:0] s2_m3   = (s2_ext << 1) + s2_ext;
  reg [17:0] filt_sum;
  always @* begin
    case (brr_filt)
      2'd0: filt_sum = {{2{shifted[15]}}, shifted};
      2'd1: filt_sum = {{2{shifted[15]}}, shifted} + s1_ext - s1_asr4;
      2'd2: filt_sum = {{2{shifted[15]}}, shifted} + (s1_ext << 1) - {{5{s1_m3[17]}}, s1_m3[17:5]}
                       - s2_ext + s2_asr4;
      default: filt_sum = {{2{shifted[15]}}, shifted} + (s1_ext << 1) - {{6{s1_m13[17]}}, s1_m13[17:6]}
                          - s2_ext + {{4{s2_m3[17]}}, s2_m3[17:4]};
    endcase
  end
  wire ovf_pos = !filt_sum[17] && (filt_sum[16:15] != 2'b00);
  wire ovf_neg =  filt_sum[17] && (filt_sum[16:15] != 2'b11);
  wire [15:0] brr_clamped = ovf_pos ? 16'h7FFF : ovf_neg ? 16'h8000 : filt_sum[15:0];

  // 4-tap Gaussian-style interpolation between s4, s3, s2, s1 using frac = v_pcnt[11:4]
  // Smooth 4-tap kernel: linear core between s2 and s1 blended with s3/s4 tail.
  wire [7:0] frac = v_pcnt[11:4];
  wire [7:0] invf = 8'd255 - frac;
  wire [23:0] interp_p0 = {{8{vs2[15]}}, vs2} * {16'd0, invf};
  wire [23:0] interp_p1 = {{8{vs1[15]}}, vs1} * {16'd0, frac};
  wire [23:0] interp_lin = interp_p0 + interp_p1;
  wire [15:0] lin_s = interp_lin[23:8];
  wire [17:0] g_sum = {{2{lin_s[15]}}, lin_s} + {{3{lin_s[15]}}, lin_s[15:1]}
                    + {{4{vs3[15]}}, vs3[15:2]} + {{4{vs4[15]}}, vs4[15:2]};
  wire [15:0] raw_samp = non[v] ? noise_samp : g_sum[16:1];

  // Voice sample * unsigned 11-bit envelope -> 16-bit two's-complement (pipelined via interp_samp -> env_samp)
  wire [26:0] env_prod = {{11{interp_samp[15]}}, interp_samp} * {16'd0, v_env_cur};
  wire [15:0] v_samp   = env_prod[26:11];
  wire [23:0] prod_l   = {{8{env_samp[15]}}, env_samp} * {{16{v_voll[7]}}, v_voll};
  wire [23:0] prod_r   = {{8{env_samp[15]}}, env_samp} * {{16{v_volr[7]}}, v_volr};

  // Echo FIR tap multiply
  wire [7:0]  fir_c  = regs[{fir_idx, 4'hF}];
  wire [15:0] fir_hl = eh_l[fir_idx];
  wire [15:0] fir_hr = eh_r[fir_idx];
  wire [23:0] fir_pl = {{8{fir_hl[15]}}, fir_hl} * {{16{fir_c[7]}}, fir_c};
  wire [23:0] fir_pr = {{8{fir_hr[15]}}, fir_hr} * {{16{fir_c[7]}}, fir_c};
  wire [15:0] echo_out_l = efir_l[22:7];
  wire [15:0] echo_out_r = efir_r[22:7];
  wire [23:0] fb_pl = {{8{echo_out_l[15]}}, echo_out_l} * {{16{efb[7]}}, efb};
  wire [23:0] fb_pr = {{8{echo_out_r[15]}}, echo_out_r} * {{16{efb[7]}}, efb};
  wire [19:0] ew_sum_l = eacc_l + {{4{fb_pl[23]}}, fb_pl[23:8]};
  wire [19:0] ew_sum_r = eacc_r + {{4{fb_pr[23]}}, fb_pr[23:8]};
  wire ew_l_pos = !ew_sum_l[19] && (ew_sum_l[18:15] != 4'b0000);
  wire ew_l_neg =  ew_sum_l[19] && (ew_sum_l[18:15] != 4'b1111);
  wire ew_r_pos = !ew_sum_r[19] && (ew_sum_r[18:15] != 4'b0000);
  wire ew_r_neg =  ew_sum_r[19] && (ew_sum_r[18:15] != 4'b1111);

  // Echo buffer address in ARAM
  wire [15:0] echo_base = {esa, 8'h00} + {1'b0, echo_pos, 2'b00};

  // Master volume + Echo output mix + clamp
  wire [27:0] mprod_l = {{8{acc_l[19]}}, acc_l} * {{20{mvol_l[7]}}, mvol_l};
  wire [27:0] mprod_r = {{8{acc_r[19]}}, acc_r} * {{20{mvol_r[7]}}, mvol_r};
  wire [23:0] eprod_l = {{8{echo_out_l[15]}}, echo_out_l} * {{16{evol_l[7]}}, evol_l};
  wire [23:0] eprod_r = {{8{echo_out_r[15]}}, echo_out_r} * {{16{evol_r[7]}}, evol_r};
  wire [20:0] out_l_s = mprod_l[27:7] + {{4{eprod_l[23]}}, eprod_l[23:7]};
  wire [20:0] out_r_s = mprod_r[27:7] + {{4{eprod_r[23]}}, eprod_r[23:7]};
  wire out_l_pos = !out_l_s[20] && (out_l_s[19:15] != 5'b00000);
  wire out_l_neg =  out_l_s[20] && (out_l_s[19:15] != 5'b11111);
  wire out_r_pos = !out_r_s[20] && (out_r_s[19:15] != 5'b00000);
  wire out_r_neg =  out_r_s[20] && (out_r_s[19:15] != 5'b11111);

  always @(posedge clk) begin
    audio_valid <= 1'b0;
    aram_req <= 1'b0;
    aram_we  <= 1'b0;

    if (rst) begin
      st <= S_IDLE;
      v <= 3'd0;
      kon_latch <= 8'd0;
      koff_latch <= 8'd0;
      v_active <= 8'd0;
      endx <= 8'd0;
      audio_l <= 16'd0;
      audio_r <= 16'd0;
      acc_l <= 20'd0;
      acc_r <= 20'd0;
      eacc_l <= 20'd0;
      eacc_r <= 20'd0;
      aram_addr <= 16'd0;
      aram_wdata <= 8'd0;
      ptr_tmp <= 16'd0;
      nib_need <= 5'd0;
      noise_lfsr <= 15'h4000;
      noise_cnt <= 12'd0;
      echo_pos <= 13'd0;
      fir_idx <= 3'd0;
      efir_l <= 24'd0;
      efir_r <= 24'd0;
      el_in <= 16'd0;
      er_in <= 16'd0;
      ew_l <= 16'd0;
      ew_r <= 16'd0;
      interp_samp <= 16'd0;
      env_samp <= 16'd0;
      v_env[0] <= 11'd0; v_env[1] <= 11'd0; v_env[2] <= 11'd0; v_env[3] <= 11'd0;
      v_env[4] <= 11'd0; v_env[5] <= 11'd0; v_env[6] <= 11'd0; v_env[7] <= 11'd0;
      v_env_st[0] <= 2'd3; v_env_st[1] <= 2'd3; v_env_st[2] <= 2'd3; v_env_st[3] <= 2'd3;
      v_env_st[4] <= 2'd3; v_env_st[5] <= 2'd3; v_env_st[6] <= 2'd3; v_env_st[7] <= 2'd3;
      eh_l[0] <= 16'd0; eh_l[1] <= 16'd0; eh_l[2] <= 16'd0; eh_l[3] <= 16'd0;
      eh_l[4] <= 16'd0; eh_l[5] <= 16'd0; eh_l[6] <= 16'd0; eh_l[7] <= 16'd0;
      eh_r[0] <= 16'd0; eh_r[1] <= 16'd0; eh_r[2] <= 16'd0; eh_r[3] <= 16'd0;
      eh_r[4] <= 16'd0; eh_r[5] <= 16'd0; eh_r[6] <= 16'd0; eh_r[7] <= 16'd0;
      regs[7'h2C] <= 8'd0; regs[7'h3C] <= 8'd0; regs[7'h0D] <= 8'd0;
      regs[7'h3D] <= 8'd0; regs[7'h4D] <= 8'd0; regs[7'h6D] <= 8'd0; regs[7'h7D] <= 8'd0;
      regs[7'h0F] <= 8'd0; regs[7'h1F] <= 8'd0; regs[7'h2F] <= 8'd0; regs[7'h3F] <= 8'd0;
      regs[7'h4F] <= 8'd0; regs[7'h5F] <= 8'd0; regs[7'h6F] <= 8'd0; regs[7'h7F] <= 8'd0;
      regs[7'h6C] <= 8'hE0;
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
            acc_l <= 20'd0;
            acc_r <= 20'd0;
            eacc_l <= 20'd0;
            eacc_r <= 20'd0;
            v <= 3'd0;
            // Noise generator update
            if (flg[4:0] != 5'd0) begin
              if (noise_cnt[4:0] >= (5'd31 - flg[4:0])) begin
                noise_cnt <= 12'd0;
                noise_lfsr <= {noise_lfsr[1] ^ noise_lfsr[0], noise_lfsr[14:1]};
              end else begin
                noise_cnt <= noise_cnt + 12'd1;
              end
            end
            st <= S_VSTART;
          end
        end

        S_VSTART: begin
          if (flg[7]) begin
            v_env[v] <= 11'd0;
            v_env_st[v] <= 2'd3;
            st <= S_NEXT_V;
          end else if (kon_latch[v]) begin
            kon_latch[v] <= 1'b0;
            v_active <= v_active | (8'h01 << v);
            endx[v] <= 1'b0;
            v_env[v] <= 11'd0;
            v_env_st[v] <= 2'd0;
            v_s1[v] <= 16'd0;
            v_s2[v] <= 16'd0;
            v_s3[v] <= 16'd0;
            v_s4[v] <= 16'd0;
            v_brr_nib[v] <= 5'd0;
            v_pitch_cnt[v] <= 16'd0;
            st <= S_DIR_L;
          end else if (!v_active[v]) begin
            st <= S_NEXT_V;
          end else begin
            if (koff_latch[v]) begin
              koff_latch[v] <= 1'b0;
              v_env_st[v] <= 2'd3;
            end
            v_pitch_cnt[v] <= {4'd0, v_pcnt[11:0]} + {2'd0, v_pitch};
            st <= S_HDR_RD;
          end
        end

        S_DIR_L: begin
          aram_req  <= 1'b1;
          aram_addr <= {dir, 8'h00} + {6'd0, v_srcn, 2'b00};
          if (aram_gnt) begin
            aram_req <= 1'b0;
            st <= S_DIR_H;
          end
        end
        S_DIR_H: begin
          ptr_tmp[7:0] <= aram_rdata;
          st <= S_DIR_DONE;
        end
        S_DIR_DONE: begin
          aram_req  <= 1'b1;
          aram_addr <= {dir, 8'h00} + {6'd0, v_srcn, 2'b01};
          if (aram_gnt) begin
            aram_req <= 1'b0;
            nib_need <= 5'd1;
            st <= S_HDR_RD;
          end
        end

        S_HDR_RD: begin
          if (nib_need == 5'd1) begin
            v_brr_addr[v] <= {aram_rdata, ptr_tmp[7:0]};
            nib_need <= 5'd0;
          end
          aram_req  <= 1'b1;
          aram_addr <= (nib_need == 5'd1) ? {aram_rdata, ptr_tmp[7:0]} : v_brr_addr[v];
          if (aram_gnt) begin
            aram_req <= 1'b0;
            st <= S_HDR_WAIT;
          end
        end
        S_HDR_WAIT: begin
          v_brr_hdr[v] <= aram_rdata;
          st <= S_BRR_RD;
        end
        S_BRR_RD: begin
          if (v_pcnt[15:12] != 4'd0) begin
            aram_req  <= 1'b1;
            aram_addr <= v_brr_addr[v] + 16'd1 + {13'd0, v_nib[3:1]};
            if (aram_gnt) begin
              aram_req <= 1'b0;
              st <= S_BRR_DEC;
            end
          end else begin
            st <= S_ENV;
          end
        end
        S_BRR_DEC: begin
          v_s4[v] <= v_s3[v];
          v_s3[v] <= v_s2[v];
          v_s2[v] <= v_s1[v];
          v_s1[v] <= brr_clamped;
          v_pitch_cnt[v] <= {v_pcnt[15:12] - 4'd1, v_pcnt[11:0]};
          if (v_nib == 5'd15) begin
            v_brr_nib[v] <= 5'd0;
            if (v_hdr[0]) begin
              endx[v] <= 1'b1;
              if (!v_hdr[1]) begin
                v_env_st[v] <= 2'd3;
                v_env[v] <= 11'd0;
              end else begin
                v_brr_addr[v] <= v_brr_addr[v] + 16'd9;
              end
            end else begin
              v_brr_addr[v] <= v_brr_addr[v] + 16'd9;
            end
          end else begin
            v_brr_nib[v] <= v_nib + 5'd1;
          end
          if (v_pcnt[15:12] > 4'd1) st <= S_HDR_RD;
          else st <= S_ENV;
        end

        S_ENV: begin
          if (v_env_st[v] == 2'd3) begin
            v_env[v] <= (v_env_cur > 11'd8) ? (v_env_cur - 11'd8) : 11'd0;
          end else if (!v_adsr1[7]) begin
            if (!v_gain[7]) v_env[v] <= {v_gain[6:0], 4'd0};
            else if (v_gain[6]) v_env[v] <= (v_env_cur < 11'd2015) ? (v_env_cur + 11'd32) : 11'd2047;
            else v_env[v] <= (v_env_cur > 11'd32) ? (v_env_cur - 11'd32) : 11'd0;
          end else begin
            case (v_env_st[v])
              2'd0: begin
                if (v_env_cur >= 11'd2015) begin
                  v_env[v] <= 11'd2047;
                  v_env_st[v] <= 2'd1;
                end else begin
                  v_env[v] <= v_env_cur + ({7'd0, v_adsr1[3:0]} << 3) + 11'd8;
                end
              end
              2'd1: begin
                if (v_env_cur[10:8] <= v_adsr2[7:5]) v_env_st[v] <= 2'd2;
                else v_env[v] <= v_env_cur - ({8'd0, v_adsr1[6:4]} + 11'd1);
              end
              2'd2: begin
                if (v_env_cur > {6'd0, v_adsr2[4:0]})
                  v_env[v] <= v_env_cur - ({6'd0, v_adsr2[4:0]} >> 2);
              end
              default: ;
            endcase
          end
          v_envx[v] <= {1'b0, v_env_cur[10:4]};
          interp_samp <= raw_samp;
          st <= S_ENV2;
        end

        S_ENV2: begin
          env_samp <= v_samp;
          v_outx[v] <= v_samp[15:8];
          st <= S_MIX;
        end

        S_MIX: begin
          acc_l <= acc_l + {{3{prod_l[23]}}, prod_l[23:7]};
          acc_r <= acc_r + {{3{prod_r[23]}}, prod_r[23:7]};
          if (eon[v]) begin
            eacc_l <= eacc_l + {{3{prod_l[23]}}, prod_l[23:7]};
            eacc_r <= eacc_r + {{3{prod_r[23]}}, prod_r[23:7]};
          end
          st <= S_NEXT_V;
        end

        S_NEXT_V: begin
          if (v == 3'd7) begin
            if ((evol_l == 8'd0) && (evol_r == 8'd0) && flg[5]) begin
              efir_l <= 24'd0;
              efir_r <= 24'd0;
              st <= S_OUT;
            end else begin
              st <= S_ECHO_RD0;
            end
          end else begin
            v <= v + 3'd1;
            st <= S_VSTART;
          end
        end

        // Echo buffer read (4 bytes: L_lo, L_hi, R_lo, R_hi)
        S_ECHO_RD0: begin
          aram_req <= 1'b1; aram_addr <= echo_base;
          if (aram_gnt) begin aram_req <= 1'b0; st <= S_ECHO_RD0W; end
        end
        S_ECHO_RD0W: begin el_in[7:0] <= aram_rdata; st <= S_ECHO_RD1; end
        S_ECHO_RD1: begin
          aram_req <= 1'b1; aram_addr <= echo_base + 16'd1;
          if (aram_gnt) begin aram_req <= 1'b0; st <= S_ECHO_RD1W; end
        end
        S_ECHO_RD1W: begin el_in[15:8] <= aram_rdata; st <= S_ECHO_RD2; end
        S_ECHO_RD2: begin
          aram_req <= 1'b1; aram_addr <= echo_base + 16'd2;
          if (aram_gnt) begin aram_req <= 1'b0; st <= S_ECHO_RD2W; end
        end
        S_ECHO_RD2W: begin er_in[7:0] <= aram_rdata; st <= S_ECHO_RD3; end
        S_ECHO_RD3: begin
          aram_req <= 1'b1; aram_addr <= echo_base + 16'd3;
          if (aram_gnt) begin aram_req <= 1'b0; st <= S_ECHO_RD3W; end
        end
        S_ECHO_RD3W: begin
          er_in[15:8] <= aram_rdata;
          eh_l[7] <= eh_l[6]; eh_l[6] <= eh_l[5]; eh_l[5] <= eh_l[4]; eh_l[4] <= eh_l[3];
          eh_l[3] <= eh_l[2]; eh_l[2] <= eh_l[1]; eh_l[1] <= eh_l[0]; eh_l[0] <= el_in;
          eh_r[7] <= eh_r[6]; eh_r[6] <= eh_r[5]; eh_r[5] <= eh_r[4]; eh_r[4] <= eh_r[3];
          eh_r[3] <= eh_r[2]; eh_r[2] <= eh_r[1]; eh_r[1] <= eh_r[0]; eh_r[0] <= {aram_rdata, er_in[7:0]};
          fir_idx <= 3'd0;
          efir_l <= 24'd0;
          efir_r <= 24'd0;
          st <= S_ECHO_FIR;
        end

        S_ECHO_FIR: begin
          efir_l <= efir_l + fir_pl;
          efir_r <= efir_r + fir_pr;
          if (fir_idx == 3'd7) st <= S_ECHO_SUM;
          else fir_idx <= fir_idx + 3'd1;
        end
        S_ECHO_SUM: begin
          ew_l <= ew_l_pos ? 16'h7FFF : ew_l_neg ? 16'h8000 : ew_sum_l[15:0];
          ew_r <= ew_r_pos ? 16'h7FFF : ew_r_neg ? 16'h8000 : ew_sum_r[15:0];
          if (flg[5]) st <= S_OUT;
          else st <= S_ECHO_WR0;
        end

        S_ECHO_WR0: begin
          aram_req <= 1'b1; aram_we <= 1'b1; aram_addr <= echo_base; aram_wdata <= ew_l[7:0];
          if (aram_gnt) begin aram_req <= 1'b0; aram_we <= 1'b0; st <= S_ECHO_WR1; end
        end
        S_ECHO_WR1: begin
          aram_req <= 1'b1; aram_we <= 1'b1; aram_addr <= echo_base + 16'd1; aram_wdata <= ew_l[15:8];
          if (aram_gnt) begin aram_req <= 1'b0; aram_we <= 1'b0; st <= S_ECHO_WR2; end
        end
        S_ECHO_WR2: begin
          aram_req <= 1'b1; aram_we <= 1'b1; aram_addr <= echo_base + 16'd2; aram_wdata <= ew_r[7:0];
          if (aram_gnt) begin aram_req <= 1'b0; aram_we <= 1'b0; st <= S_ECHO_WR3; end
        end
        S_ECHO_WR3: begin
          aram_req <= 1'b1; aram_we <= 1'b1; aram_addr <= echo_base + 16'd3; aram_wdata <= ew_r[15:8];
          if (aram_gnt) begin
            aram_req <= 1'b0; aram_we <= 1'b0;
            if (edl == 4'd0 || (echo_pos + 13'd1) >= {edl, 9'd0}) echo_pos <= 13'd0;
            else echo_pos <= echo_pos + 13'd1;
            st <= S_OUT;
          end
        end

        S_OUT: begin
          if (flg[6]) begin
            audio_l <= 16'd0;
            audio_r <= 16'd0;
          end else begin
            audio_l <= out_l_pos ? 16'h7FFF : out_l_neg ? 16'h8000 : out_l_s[15:0];
            audio_r <= out_r_pos ? 16'h7FFF : out_r_neg ? 16'h8000 : out_r_s[15:0];
          end
          audio_valid <= 1'b1;
          st <= S_IDLE;
        end

        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
