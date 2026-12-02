// spc700.v - Sony SPC700 8-bit CPU core (phase F6).
// Plain Verilog-2001 (no generate, function, or instance parameters).
// Advances on `en`: presents `addr` on one `en` and reads `rdata` on the next `en`.
module spc700 (
  input clk,
  input rst,
  input en,
  output reg [15:0] addr,
  output reg rd,
  output reg wr,
  output reg [7:0] wdata,
  input [7:0] rdata,
  output [15:0] dbg_pc,
  output [7:0] dbg_a,
  output [7:0] dbg_x,
  output [7:0] dbg_y,
  output [7:0] dbg_sp,
  output [7:0] dbg_psw
);
  // Registers
  reg [15:0] pc;
  reg [7:0] a, x, y, sp, psw; // PSW: N V P B H I Z C
  reg [7:0] ir, op1, op2, tmp, val;
  reg [15:0] ea;
  reg [3:0] div_cnt;
  reg [8:0] div_y;
  reg [7:0] div_a;

  assign dbg_pc  = pc;
  assign dbg_a   = a;
  assign dbg_x   = x;
  assign dbg_y   = y;
  assign dbg_sp  = sp;
  assign dbg_psw = psw;

  // States
  localparam [5:0]
    S_RST0     = 6'd0,
    S_RST1     = 6'd1,
    S_RST2     = 6'd2,
    S_FETCH    = 6'd3,
    S_DEC      = 6'd4,
    S_IMM      = 6'd5,
    S_IMM2     = 6'd6,
    S_DP_ADDR  = 6'd7,
    S_DP_RD    = 6'd8,
    S_DP_EXEC  = 6'd9,
    S_ABS_L    = 6'd10,
    S_ABS_H    = 6'd11,
    S_MEM_RD   = 6'd12,
    S_MEM_EXEC = 6'd13,
    S_IND_L    = 6'd14,
    S_IND_H    = 6'd15,
    S_IND_PTR  = 6'd16,
    S_DP2_SRC  = 6'd17,
    S_DP2_DST  = 6'd18,
    S_DP2_EXEC = 6'd19,
    S_W16_L    = 6'd20,
    S_W16_H    = 6'd21,
    S_W16_WR   = 6'd22,
    S_BIT_L    = 6'd23,
    S_BIT_H    = 6'd24,
    S_BIT_RD   = 6'd25,
    S_BIT_EXEC = 6'd26,
    S_REL_RD   = 6'd27,
    S_CBNE_RD  = 6'd28,
    S_PUSH1    = 6'd29,
    S_PUSH2    = 6'd30,
    S_POP0     = 6'd31,
    S_POP1     = 6'd32,
    S_POP2     = 6'd33,
    S_RET_P    = 6'd34,
    S_RET_L    = 6'd35,
    S_RET_H    = 6'd36,
    S_DIV      = 6'd37,
    S_WAIT     = 6'd38,
    S_STOP     = 6'd39;

  reg [5:0] state, next_st;

  // ALU helper wires for 8-bit operations: a_in op b_in
  reg [7:0] alu_a, alu_b, alu_r;
  reg [2:0] alu_op; // 0:OR, 1:AND, 2:EOR, 3:CMP, 4:ADC, 5:SBC
  reg alu_c_out, alu_v_out, alu_h_out;
  wire [8:0] adc_sum = {1'b0, alu_a} + {1'b0, alu_b} + {8'd0, psw[0]};
  wire [8:0] sbc_diff = {1'b0, alu_a} + {1'b0, ~alu_b} + {8'd0, psw[0]};
  wire [4:0] adc_low = {1'b0, alu_a[3:0]} + {1'b0, alu_b[3:0]} + {4'd0, psw[0]};
  wire [4:0] sbc_low = {1'b0, alu_a[3:0]} + {1'b0, ~alu_b[3:0]} + {4'd0, psw[0]};
  wire [8:0] cmp_diff = {1'b0, alu_a} - {1'b0, alu_b};

  always @* begin
    alu_r = 8'd0;
    alu_c_out = psw[0];
    alu_v_out = psw[6];
    alu_h_out = psw[3];
    case (alu_op)
      3'd0: alu_r = alu_a | alu_b;
      3'd1: alu_r = alu_a & alu_b;
      3'd2: alu_r = alu_a ^ alu_b;
      3'd3: begin
        alu_r = cmp_diff[7:0];
        alu_c_out = !cmp_diff[8];
      end
      3'd4: begin
        alu_r = adc_sum[7:0];
        alu_c_out = adc_sum[8];
        alu_v_out = (~(alu_a[7] ^ alu_b[7])) & (alu_a[7] ^ adc_sum[7]);
        alu_h_out = adc_low[4];
      end
      3'd5: begin
        alu_r = sbc_diff[7:0];
        alu_c_out = sbc_diff[8];
        alu_v_out = (alu_a[7] ^ alu_b[7]) & (alu_a[7] ^ sbc_diff[7]);
        alu_h_out = sbc_low[4];
      end
      default: alu_r = 8'd0;
    endcase
  end

  // DAA / DAS combinational helpers
  reg [7:0] daa_r, das_r;
  reg daa_c, das_c;
  always @* begin
    daa_r = a; daa_c = psw[0];
    if (psw[0] || (a > 8'h99)) begin daa_r = daa_r + 8'h60; daa_c = 1'b1; end
    if (psw[3] || (daa_r[3:0] > 4'h9)) begin daa_r = daa_r + 8'h06; end
    das_r = a; das_c = psw[0];
    if (!psw[0] || (a > 8'h99)) begin das_r = das_r - 8'h60; das_c = 1'b0; end
    if (!psw[3] || (das_r[3:0] > 4'h9)) begin das_r = das_r - 8'h06; end
  end

  // 16-bit YA helpers
  wire [15:0] ya = {y, a};
  wire [15:0] m16 = {val, tmp};
  wire [16:0] addw_sum = {1'b0, ya} + {1'b0, m16};
  wire [16:0] subw_diff = {1'b0, ya} - {1'b0, m16};
  wire [16:0] cmpw_diff = {1'b0, ya} - {1'b0, m16};
  wire [12:0] addw_h = {1'b0, ya[11:0]} + {1'b0, m16[11:0]};
  wire [12:0] subw_h = {1'b0, ya[11:0]} - {1'b0, m16[11:0]};
  wire [15:0] mul_prod = {8'd0, y} * {8'd0, a};

  // Branch condition
  reg take_br;
  always @* begin
    case (ir[7:4])
      4'h1: take_br = !psw[7]; // BPL
      4'h3: take_br =  psw[7]; // BMI
      4'h5: take_br = !psw[6]; // BVC
      4'h7: take_br =  psw[6]; // BVS
      4'h9: take_br = !psw[0]; // BCC
      4'hB: take_br =  psw[0]; // BCS
      4'hD: take_br = !psw[1]; // BNE
      4'hF: take_br =  psw[1]; // BEQ
      4'h2: take_br =  1'b1;   // BRA
      default: take_br = 1'b0;
    endcase
  end

  // Divider step
  wire [8:0] div_sub = {div_y[7:0], div_a[7]} - {1'b0, x};

  // Bit helpers
  wire [2:0] bit_n = ir[7:5];
  wire [7:0] bit_mask = 8'h01 << bit_n;
  wire [2:0] mbit_n = op2[7:5];
  wire [7:0] mbit_mask = 8'h01 << mbit_n;
  wire [15:0] mbit_addr = {3'd0, op2[4:0], op1};

  // TCALL vector address
  wire [15:0] tcall_vec = 16'hFFDE - {11'd0, ir[7:4], 1'b0};

  // Direct page address helper
  wire [15:0] dp_page = {7'd0, psw[5], 8'h00};

  // Default ALU inputs for S_DEC / S_IMM / S_DP_EXEC / S_MEM_EXEC
  // Decode ir[7:5] for standard ALU group (0:OR, 1:AND, 2:EOR, 3:CMP, 4:ADC, 5:SBC)
  wire [2:0] grp_alu = ir[7:5];

  always @(posedge clk) begin
    if (rst) begin
      state   <= S_RST0;
      next_st <= S_FETCH;
      pc      <= 16'hFFC0;
      a       <= 8'd0;
      x       <= 8'd0;
      y       <= 8'd0;
      sp      <= 8'hEF;
      psw     <= 8'h02;
      ir      <= 8'd0;
      op1     <= 8'd0;
      op2     <= 8'd0;
      tmp     <= 8'd0;
      val     <= 8'd0;
      ea      <= 16'd0;
      addr    <= 16'hFFFE;
      rd      <= 1'b0;
      wr      <= 1'b0;
      wdata   <= 8'd0;
      div_cnt <= 4'd0;
      div_y   <= 9'd0;
      div_a   <= 8'd0;
    end else begin
      rd <= 1'b0;
      wr <= 1'b0;
      if (en) begin
        case (state)
          S_RST0: begin
            addr  <= 16'hFFFE;
            rd    <= 1'b1;
            state <= S_RST1;
          end
          S_RST1: begin
            pc[7:0] <= rdata;
            addr    <= 16'hFFFF;
            rd      <= 1'b1;
            state   <= S_RST2;
          end
          S_RST2: begin
            pc[15:8] <= rdata;
            addr     <= {rdata, pc[7:0]};
            rd       <= 1'b1;
            state    <= S_DEC;
          end
          S_FETCH: begin
            addr  <= pc;
            rd    <= 1'b1;
            state <= S_DEC;
          end

          S_DEC: begin
            ir <= rdata;
            pc <= pc + 16'd1;
            case (rdata)
              8'h00: state <= S_FETCH; // NOP
              8'hEF, 8'hFF: state <= S_STOP; // SLEEP, STOP
              8'h20: begin psw[5] <= 1'b0; state <= S_FETCH; end // CLRP
              8'h40: begin psw[5] <= 1'b1; state <= S_FETCH; end // SETP
              8'h60: begin psw[0] <= 1'b0; state <= S_FETCH; end // CLRC
              8'h80: begin psw[0] <= 1'b1; state <= S_FETCH; end // SETC
              8'hED: begin psw[0] <= !psw[0]; state <= S_FETCH; end // NOTC
              8'hE0: begin psw[6] <= 1'b0; psw[3] <= 1'b0; state <= S_FETCH; end // CLRV
              8'hA0: begin psw[2] <= 1'b1; state <= S_FETCH; end // EI
              8'hC0: begin psw[2] <= 1'b0; state <= S_FETCH; end // DI

              // Register transfers & inc/dec/shift
              8'h7D: begin a <= x; psw[7] <= x[7]; psw[1] <= (x == 8'd0); state <= S_FETCH; end // MOV A,X
              8'hDD: begin a <= y; psw[7] <= y[7]; psw[1] <= (y == 8'd0); state <= S_FETCH; end // MOV A,Y
              8'h5D: begin x <= a; psw[7] <= a[7]; psw[1] <= (a == 8'd0); state <= S_FETCH; end // MOV X,A
              8'hFD: begin y <= a; psw[7] <= a[7]; psw[1] <= (a == 8'd0); state <= S_FETCH; end // MOV Y,A
              8'h9D: begin x <= sp; psw[7] <= sp[7]; psw[1] <= (sp == 8'd0); state <= S_FETCH; end // MOV X,SP
              8'hBD: begin sp <= x; state <= S_FETCH; end // MOV SP,X

              8'hBC: begin a <= a + 8'd1; psw[7] <= (a + 8'd1) >> 7; psw[1] <= ((a + 8'd1) == 8'd0); state <= S_FETCH; end // INC A
              8'h3D: begin x <= x + 8'd1; psw[7] <= (x + 8'd1) >> 7; psw[1] <= ((x + 8'd1) == 8'd0); state <= S_FETCH; end // INC X
              8'hFC: begin y <= y + 8'd1; psw[7] <= (y + 8'd1) >> 7; psw[1] <= ((y + 8'd1) == 8'd0); state <= S_FETCH; end // INC Y
              8'h9C: begin a <= a - 8'd1; psw[7] <= (a - 8'd1) >> 7; psw[1] <= ((a - 8'd1) == 8'd0); state <= S_FETCH; end // DEC A
              8'h1D: begin x <= x - 8'd1; psw[7] <= (x - 8'd1) >> 7; psw[1] <= ((x - 8'd1) == 8'd0); state <= S_FETCH; end // DEC X
              8'hDC: begin y <= y - 8'd1; psw[7] <= (y - 8'd1) >> 7; psw[1] <= ((y - 8'd1) == 8'd0); state <= S_FETCH; end // DEC Y

              8'h1C: begin a <= {a[6:0], 1'b0}; psw[0] <= a[7]; psw[7] <= a[6]; psw[1] <= (a[6:0] == 7'd0); state <= S_FETCH; end // ASL A
              8'h5C: begin a <= {1'b0, a[7:1]}; psw[0] <= a[0]; psw[7] <= 1'b0; psw[1] <= (a[7:1] == 7'd0); state <= S_FETCH; end // LSR A
              8'h3C: begin a <= {a[6:0], psw[0]}; psw[0] <= a[7]; psw[7] <= a[6]; psw[1] <= ({a[6:0], psw[0]} == 8'd0); state <= S_FETCH; end // ROL A
              8'h7C: begin a <= {psw[0], a[7:1]}; psw[0] <= a[0]; psw[7] <= psw[0]; psw[1] <= ({psw[0], a[7:1]} == 8'd0); state <= S_FETCH; end // ROR A
              8'h9F: begin a <= {a[3:0], a[7:4]}; psw[7] <= a[3]; psw[1] <= (a == 8'd0); state <= S_FETCH; end // XCN A
              8'hDF: begin a <= daa_r; psw[0] <= daa_c; psw[7] <= daa_r[7]; psw[1] <= (daa_r == 8'd0); state <= S_FETCH; end // DAA
              8'hBE: begin a <= das_r; psw[0] <= das_c; psw[7] <= das_r[7]; psw[1] <= (das_r == 8'd0); state <= S_FETCH; end // DAS

              8'hCF: begin // MUL YA
                y <= mul_prod[15:8];
                a <= mul_prod[7:0];
                psw[7] <= mul_prod[15];
                psw[1] <= (mul_prod[15:8] == 8'd0);
                state <= S_FETCH;
              end
              8'h9E: begin // DIV YA, X
                div_y <= {1'b0, y};
                div_a <= a;
                psw[6] <= (y >= x);
                psw[3] <= (y[3:0] >= x[3:0]);
                div_cnt <= 4'd8;
                state <= S_DIV;
              end

              // PUSH / POP
              8'h2D, 8'h4D, 8'h6D, 8'h0D: begin
                addr  <= {8'h01, sp};
                wr    <= 1'b1;
                wdata <= (rdata == 8'h2D) ? a : (rdata == 8'h4D) ? x : (rdata == 8'h6D) ? y : psw;
                sp    <= sp - 8'd1;
                state <= S_WAIT;
                next_st <= S_FETCH;
              end
              8'hAE, 8'hCE, 8'hEE, 8'h8E: begin
                sp    <= sp + 8'd1;
                addr  <= {8'h01, sp + 8'd1};
                rd    <= 1'b1;
                state <= S_POP0;
              end

              // RET, RETI, BRK
              8'h6F: begin // RET
                sp    <= sp + 8'd1;
                addr  <= {8'h01, sp + 8'd1};
                rd    <= 1'b1;
                state <= S_RET_L;
              end
              8'h7F: begin // RETI
                sp    <= sp + 8'd1;
                addr  <= {8'h01, sp + 8'd1};
                rd    <= 1'b1;
                state <= S_RET_P;
              end
              8'h0F: begin // BRK
                psw[4] <= 1'b1; // B = 1
                psw[2] <= 1'b0; // I = 0
                addr   <= {8'h01, sp};
                wr     <= 1'b1;
                wdata  <= pc[15:8];
                sp     <= sp - 8'd1;
                ea     <= 16'hFFDE;
                state  <= S_PUSH1;
              end

              // TCALL n ($01,$11,...,$F1)
              8'h01, 8'h11, 8'h21, 8'h31, 8'h41, 8'h51, 8'h61, 8'h71,
              8'h81, 8'h91, 8'hA1, 8'hB1, 8'hC1, 8'hD1, 8'hE1, 8'hF1: begin
                addr  <= {8'h01, sp};
                wr    <= 1'b1;
                wdata <= pc[15:8];
                sp    <= sp - 8'd1;
                ea    <= 16'hFFDE - {11'd0, rdata[7:4], 1'b0};
                state <= S_PUSH1;
              end

              // Indirect (X) / (X)+ without operand byte
              8'hE6, 8'h06, 8'h26, 8'h46, 8'h66, 8'h86, 8'hA6, 8'hBF: begin
                ea    <= dp_page | {8'd0, x};
                addr  <= dp_page | {8'd0, x};
                rd    <= 1'b1;
                if (rdata == 8'hBF) x <= x + 8'd1;
                state <= S_MEM_EXEC;
              end
              8'hC6, 8'hAF: begin // MOV (X),A / MOV (X)+,A
                addr  <= dp_page | {8'd0, x};
                wr    <= 1'b1;
                wdata <= a;
                if (rdata == 8'hAF) x <= x + 8'd1;
                state <= S_WAIT;
                next_st <= S_FETCH;
              end
              8'h19, 8'h39, 8'h59, 8'h79, 8'h99, 8'hB9, 8'h79: begin // op (X),(Y)
                addr  <= dp_page | {8'd0, y};
                rd    <= 1'b1;
                state <= S_DP2_SRC;
              end

              // 1-operand byte instructions
              8'hE8, 8'hCD, 8'h8D, 8'h08, 8'h28, 8'h48, 8'h68, 8'h88, 8'hA8, 8'hC8, 8'hAD, // #imm
              8'h10, 8'h30, 8'h50, 8'h70, 8'h90, 8'hB0, 8'hD0, 8'hF0, 8'h2F, // branches
              8'hFE, // DBNZ Y,rel
              8'h4F: begin // PCALL u
                addr  <= pc + 16'd1;
                rd    <= 1'b1;
                state <= S_IMM;
              end

              // 2-byte instructions: dp / dp+X / dp+Y / [dp+X] / [dp]+Y / dp,rel / SET1/CLR1
              8'hE4, 8'hF4, 8'hF8, 8'hF9, 8'hEB, 8'hFB,
              8'hC4, 8'hD4, 8'hD8, 8'hD9, 8'hCB, 8'hDB,
              8'h04, 8'h14, 8'h24, 8'h34, 8'h44, 8'h54, 8'h64, 8'h74, 8'h84, 8'h94, 8'hA4, 8'hB4,
              8'h0B, 8'h1B, 8'h2B, 8'h3B, 8'h4B, 8'h5B, 8'h6B, 8'h7B, 8'h8B, 8'h9B, 8'hAB, 8'hBB,
              8'h3E, 8'h7E,
              8'h02, 8'h12, 8'h22, 8'h32, 8'h42, 8'h52, 8'h62, 8'h72,
              8'h82, 8'h92, 8'hA2, 8'hB2, 8'hC2, 8'hD2, 8'hE2, 8'hF2,
              8'h3A, 8'h1A, 8'hBA, 8'hDA, 8'h7A, 8'h9A, 8'h5A, // 16-bit dp
              8'hE7, 8'hF7, 8'hC7, 8'hD7, 8'h07, 8'h17, 8'h27, 8'h37,
              8'h47, 8'h57, 8'h67, 8'h77, 8'h87, 8'h97, 8'hA7, 8'hB7: begin
                addr  <= pc + 16'd1;
                rd    <= 1'b1;
                state <= S_DP_ADDR;
              end

              // 3-byte dp,imm or dp,dp or dp,rel (BBS/BBC/CBNE/DBNZ)
              8'h8F, 8'hFA, 8'h18, 8'h38, 8'h58, 8'h78, 8'h98, 8'hB8,
              8'h09, 8'h29, 8'h49, 8'h69, 8'h89, 8'hA9,
              8'h03, 8'h13, 8'h23, 8'h33, 8'h43, 8'h53, 8'h63, 8'h73,
              8'h83, 8'h93, 8'hA3, 8'hB3, 8'hC3, 8'hD3, 8'hE3, 8'hF3,
              8'h2E, 8'hDE, 8'h6E: begin
                addr  <= pc + 16'd1;
                rd    <= 1'b1;
                state <= S_IMM2;
              end

              // 3-byte abs / abs+X / abs+Y / mem.bit
              default: begin
                addr  <= pc + 16'd1;
                rd    <= 1'b1;
                if (rdata == 8'h0A || rdata == 8'h2A || rdata == 8'h4A || rdata == 8'h6A ||
                    rdata == 8'h8A || rdata == 8'hAA || rdata == 8'hCA || rdata == 8'hEA)
                  state <= S_BIT_L;
                else
                  state <= S_ABS_L;
              end
            endcase
          end

          S_WAIT: begin
            state <= next_st;
          end

          S_STOP: begin
            state <= S_STOP;
          end

          S_DIV: begin
            if (!div_sub[8]) begin
              div_y <= div_sub;
              div_a <= {div_a[6:0], 1'b1};
            end else begin
              div_y <= {div_y[7:0], div_a[7]};
              div_a <= {div_a[6:0], 1'b0};
            end
            if (div_cnt == 4'd1) begin
              a      <= (!div_sub[8]) ? {div_a[6:0], 1'b1} : {div_a[6:0], 1'b0};
              y      <= (!div_sub[8]) ? div_sub[7:0] : {div_y[6:0], div_a[7]};
              psw[7] <= (!div_sub[8]) ? div_a[6] : div_a[6];
              psw[1] <= (((!div_sub[8]) ? {div_a[6:0], 1'b1} : {div_a[6:0], 1'b0}) == 8'd0);
              state  <= S_FETCH;
            end else begin
              div_cnt <= div_cnt - 4'd1;
            end
          end

          S_POP0: begin
            if (ir == 8'hAE) begin a <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0); end
            else if (ir == 8'hCE) begin x <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0); end
            else if (ir == 8'hEE) begin y <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0); end
            else psw <= rdata;
            state <= S_FETCH;
          end

          S_RET_P: begin
            psw   <= rdata;
            sp    <= sp + 8'd1;
            addr  <= {8'h01, sp + 8'd1};
            rd    <= 1'b1;
            state <= S_RET_L;
          end
          S_RET_L: begin
            pc[7:0] <= rdata;
            sp      <= sp + 8'd1;
            addr    <= {8'h01, sp + 8'd1};
            rd      <= 1'b1;
            state   <= S_RET_H;
          end
          S_RET_H: begin
            pc[15:8] <= rdata;
            state    <= S_FETCH;
          end

          S_PUSH1: begin
            addr  <= {8'h01, sp};
            wr    <= 1'b1;
            wdata <= pc[7:0];
            sp    <= sp - 8'd1;
            if (ir == 8'h0F) state <= S_PUSH2;
            else begin
              state   <= S_WAIT;
              next_st <= (ir == 8'h3F) ? S_FETCH : S_POP1;
              if (ir == 8'h3F) pc <= ea;
            end
          end
          S_PUSH2: begin
            addr    <= {8'h01, sp};
            wr      <= 1'b1;
            wdata   <= psw;
            sp      <= sp - 8'd1;
            state   <= S_WAIT;
            next_st <= S_POP1;
          end
          S_POP1: begin
            addr  <= ea;
            rd    <= 1'b1;
            state <= S_POP2;
          end
          S_POP2: begin
            pc[7:0] <= rdata;
            addr    <= ea + 16'd1;
            rd      <= 1'b1;
            state   <= S_RET_H;
          end

          // 1-operand immediate / branch / PCALL / DBNZ Y
          S_IMM: begin
            pc <= pc + 16'd1;
            if (ir == 8'h4F) begin // PCALL u
              ea    <= {8'hFF, rdata};
              addr  <= {8'h01, sp};
              wr    <= 1'b1;
              wdata <= (pc + 16'd1) >> 8;
              sp    <= sp - 8'd1;
              // push low next using S_PUSH1 after adjusting pc
              pc    <= pc + 16'd1;
              state <= S_PUSH1;
            end else if (ir == 8'hFE) begin // DBNZ Y,rel
              y <= y - 8'd1;
              if (y != 8'd1) pc <= pc + 16'd1 + {{8{rdata[7]}}, rdata};
              state <= S_FETCH;
            end else if (ir[3:0] == 4'h0 || ir == 8'h2F) begin // branches
              if (take_br) pc <= pc + 16'd1 + {{8{rdata[7]}}, rdata};
              state <= S_FETCH;
            end else begin
              case (ir)
                8'hE8: begin a <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0); end
                8'hCD: begin x <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0); end
                8'h8D: begin y <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0); end
                8'hC8: begin
                  psw[0] <= (x >= rdata);
                  psw[7] <= (x - rdata) >> 7;
                  psw[1] <= (x == rdata);
                end
                8'hAD: begin
                  psw[0] <= (y >= rdata);
                  psw[7] <= (y - rdata) >> 7;
                  psw[1] <= (y == rdata);
                end
                default: begin // 08,28,48,68,88,A8: ALU A,#imm
                  alu_a = a; alu_b = rdata; alu_op = grp_alu;
                  if (grp_alu != 3'd3) a <= alu_r;
                  psw[0] <= alu_c_out;
                  psw[7] <= alu_r[7];
                  psw[1] <= (alu_r == 8'd0);
                  if (grp_alu == 3'd4 || grp_alu == 3'd5) begin
                    psw[6] <= alu_v_out;
                    psw[3] <= alu_h_out;
                  end
                end
              endcase
              state <= S_FETCH;
            end
          end

          // Direct page address decode
          S_DP_ADDR: begin
            op1 <= rdata;
            pc  <= pc + 16'd1;
            // Compute effective DP address
            if (ir == 8'hF4 || ir == 8'hD4 || ir == 8'hFB || ir == 8'hDB ||
                ir == 8'h14 || ir == 8'h34 || ir == 8'h54 || ir == 8'h74 ||
                ir == 8'h94 || ir == 8'hB4 || ir == 8'h1B || ir == 8'h3B ||
                ir == 8'h5B || ir == 8'h7B || ir == 8'h9B || ir == 8'hBB ||
                ir == 8'hE7 || ir == 8'hC7 || ir == 8'h07 || ir == 8'h27 ||
                ir == 8'h47 || ir == 8'h67 || ir == 8'h87 || ir == 8'hA7) begin
              ea <= dp_page | {8'd0, rdata + x};
            end else if (ir == 8'hF9 || ir == 8'hD9) begin
              ea <= dp_page | {8'd0, rdata + y};
            end else begin
              ea <= dp_page | {8'd0, rdata};
            end

            // Store without reading?
            if (ir == 8'hC4 || ir == 8'hD4 || ir == 8'hD8 || ir == 8'hD9 || ir == 8'hCB || ir == 8'hDB) begin
              addr  <= (ir == 8'hD4 || ir == 8'hDB) ? (dp_page | {8'd0, rdata + x}) :
                       (ir == 8'hD9) ? (dp_page | {8'd0, rdata + y}) : (dp_page | {8'd0, rdata});
              wr    <= 1'b1;
              wdata <= (ir == 8'hC4 || ir == 8'hD4) ? a : (ir == 8'hD8 || ir == 8'hD9) ? x : y;
              state <= S_WAIT;
              next_st <= S_FETCH;
            end else if (ir == 8'hDA) begin // MOVW dp, YA
              addr  <= dp_page | {8'd0, rdata};
              wr    <= 1'b1;
              wdata <= a;
              op2   <= rdata + 8'd1;
              state <= S_W16_WR;
            end else if (ir == 8'h3A || ir == 8'h1A || ir == 8'hBA || ir == 8'h7A || ir == 8'h9A || ir == 8'h5A) begin
              addr  <= dp_page | {8'd0, rdata};
              rd    <= 1'b1;
              state <= S_W16_L;
            end else if (ir[3:0] == 4'h7) begin // [dp+X] or [dp]+Y
              addr  <= (ir[4]) ? (dp_page | {8'd0, rdata}) : (dp_page | {8'd0, rdata + x});
              rd    <= 1'b1;
              state <= S_IND_L;
            end else begin
              addr  <= (ir == 8'hF4 || ir == 8'hFB || ir == 8'h14 || ir == 8'h34 || ir == 8'h54 ||
                        ir == 8'h74 || ir == 8'h94 || ir == 8'hB4 || ir == 8'h1B || ir == 8'h3B ||
                        ir == 8'h5B || ir == 8'h7B || ir == 8'h9B || ir == 8'hBB) ? (dp_page | {8'd0, rdata + x}) :
                       (ir == 8'hF9) ? (dp_page | {8'd0, rdata + y}) : (dp_page | {8'd0, rdata});
              rd    <= 1'b1;
              state <= S_MEM_EXEC;
            end
          end

          // Indirect pointer fetch
          S_IND_L: begin
            tmp   <= rdata;
            addr  <= dp_page | {8'd0, ea[7:0] + 8'd1};
            rd    <= 1'b1;
            state <= S_IND_H;
          end
          S_IND_H: begin
            if (ir == 8'h1F) begin // JMP [!abs+X]
              pc    <= {rdata, tmp};
              state <= S_FETCH;
            end else begin
              ea <= ir[4] ? ({rdata, tmp} + {8'd0, y}) : {rdata, tmp};
              if (ir == 8'hC7 || ir == 8'hD7) begin
                addr  <= ir[4] ? ({rdata, tmp} + {8'd0, y}) : {rdata, tmp};
                wr    <= 1'b1;
                wdata <= a;
                state <= S_WAIT;
                next_st <= S_FETCH;
              end else begin
                addr  <= ir[4] ? ({rdata, tmp} + {8'd0, y}) : {rdata, tmp};
                rd    <= 1'b1;
                state <= S_MEM_EXEC;
              end
            end
          end

          // 16-bit dp operations
          S_W16_WR: begin
            addr    <= dp_page | {8'd0, op2};
            wr      <= 1'b1;
            wdata   <= y;
            state   <= S_WAIT;
            next_st <= S_FETCH;
          end
          S_W16_L: begin
            tmp   <= rdata;
            addr  <= dp_page | {8'd0, op1 + 8'd1};
            rd    <= 1'b1;
            state <= S_W16_H;
          end
          S_W16_H: begin
            val <= rdata;
            if (ir == 8'hBA) begin // MOVW YA, dp
              a      <= tmp;
              y      <= rdata;
              psw[7] <= rdata[7];
              psw[1] <= ({rdata, tmp} == 16'd0);
              state  <= S_FETCH;
            end else if (ir == 8'h7A) begin // ADDW YA, dp
              a      <= addw_sum[7:0];
              y      <= addw_sum[15:8];
              psw[0] <= addw_sum[16];
              psw[7] <= addw_sum[15];
              psw[1] <= (addw_sum[15:0] == 16'd0);
              psw[6] <= (~(ya[15] ^ m16[15])) & (ya[15] ^ addw_sum[15]);
              psw[3] <= addw_h[12];
              state  <= S_FETCH;
            end else if (ir == 8'h9A) begin // SUBW YA, dp
              a      <= subw_diff[7:0];
              y      <= subw_diff[15:8];
              psw[0] <= !subw_diff[16];
              psw[7] <= subw_diff[15];
              psw[1] <= (subw_diff[15:0] == 16'd0);
              psw[6] <= (ya[15] ^ m16[15]) & (ya[15] ^ subw_diff[15]);
              psw[3] <= !subw_h[12];
              state  <= S_FETCH;
            end else if (ir == 8'h5A) begin // CMPW YA, dp
              psw[0] <= !cmpw_diff[16];
              psw[7] <= cmpw_diff[15];
              psw[1] <= (cmpw_diff[15:0] == 16'd0);
              state  <= S_FETCH;
            end else begin // INCW / DECW dp
              // tmp = low, rdata = high
              addr  <= dp_page | {8'd0, op1};
              wr    <= 1'b1;
              if (ir == 8'h3A) begin
                wdata <= tmp + 8'd1;
                val   <= rdata + ((tmp == 8'hFF) ? 8'd1 : 8'd0);
                psw[7] <= (rdata + ((tmp == 8'hFF) ? 8'd1 : 8'd0)) >> 7;
                psw[1] <= (({rdata, tmp} + 16'd1) == 16'd0);
              end else begin
                wdata <= tmp - 8'd1;
                val   <= rdata - ((tmp == 8'h00) ? 8'd1 : 8'd0);
                psw[7] <= (rdata - ((tmp == 8'h00) ? 8'd1 : 8'd0)) >> 7;
                psw[1] <= (({rdata, tmp} - 16'd1) == 16'd0);
              end
              op2   <= op1 + 8'd1;
              state <= S_DP_EXEC; // reuse to write high byte
            end
          end
          S_DP_EXEC: begin
            addr    <= dp_page | {8'd0, op2};
            wr      <= 1'b1;
            wdata   <= val;
            state   <= S_WAIT;
            next_st <= S_FETCH;
          end

          // 2-operand dp / rel instructions
          S_IMM2: begin
            op1 <= rdata;
            pc  <= pc + 16'd1;
            if (ir == 8'h8F || ir == 8'h18 || ir == 8'h38 || ir == 8'h58 ||
                ir == 8'h78 || ir == 8'h98 || ir == 8'hB8) begin
              // op1 = imm, next byte is dp
              addr  <= pc + 16'd1;
              rd    <= 1'b1;
              state <= S_DP2_DST;
            end else if (ir == 8'hFA || ir == 8'h09 || ir == 8'h29 || ir == 8'h49 ||
                         ir == 8'h69 || ir == 8'h89 || ir == 8'hA9) begin
              // op1 = src dp
              addr  <= dp_page | {8'd0, rdata};
              rd    <= 1'b1;
              state <= S_DP2_SRC;
            end else begin // BBS, BBC, CBNE, DBNZ dp,rel: op1 = dp
              ea    <= (ir == 8'hDE) ? (dp_page | {8'd0, rdata + x}) : (dp_page | {8'd0, rdata});
              addr  <= (ir == 8'hDE) ? (dp_page | {8'd0, rdata + x}) : (dp_page | {8'd0, rdata});
              rd    <= 1'b1;
              state <= S_CBNE_RD;
            end
          end

          S_DP2_SRC: begin
            tmp <= rdata;
            if (ir[3:0] == 4'h9 && ir != 8'hFA) begin // (X),(Y) or dp,dp
              if (ir[4]) begin // op (X),(Y): rdata was (Y), now read (X)
                ea    <= dp_page | {8'd0, x};
                addr  <= dp_page | {8'd0, x};
                rd    <= 1'b1;
                state <= S_DP2_EXEC;
              end else begin
                addr  <= pc;
                rd    <= 1'b1;
                state <= S_DP2_DST;
              end
            end else begin // MOV dp,dp
              addr  <= pc;
              rd    <= 1'b1;
              state <= S_DP2_DST;
            end
          end
          S_DP2_DST: begin
            op2 <= rdata;
            pc  <= pc + 16'd1;
            ea  <= dp_page | {8'd0, rdata};
            if (ir == 8'h8F || ir == 8'hFA) begin
              addr    <= dp_page | {8'd0, rdata};
              wr      <= 1'b1;
              wdata   <= (ir == 8'h8F) ? op1 : tmp;
              state   <= S_WAIT;
              next_st <= S_FETCH;
            end else begin
              addr  <= dp_page | {8'd0, rdata};
              rd    <= 1'b1;
              state <= S_DP2_EXEC;
            end
          end
          S_DP2_EXEC: begin
            // rdata = dst value; op1 (if imm) or tmp (if dp/(Y)) = src value
            alu_a = rdata;
            alu_b = (ir[3:0] == 4'h8 || ir == 8'h8F) ? op1 : tmp;
            alu_op = grp_alu;
            if (grp_alu == 3'd3) begin // CMP
              psw[0] <= alu_c_out;
              psw[7] <= alu_r[7];
              psw[1] <= (alu_r == 8'd0);
              state  <= S_FETCH;
            end else begin
              psw[0] <= alu_c_out;
              psw[7] <= alu_r[7];
              psw[1] <= (alu_r == 8'd0);
              if (grp_alu == 3'd4 || grp_alu == 3'd5) begin
                psw[6] <= alu_v_out;
                psw[3] <= alu_h_out;
              end
              addr    <= ea;
              wr      <= 1'b1;
              wdata   <= alu_r;
              state   <= S_WAIT;
              next_st <= S_FETCH;
            end
          end

          S_CBNE_RD: begin
            tmp   <= rdata;
            addr  <= pc;
            rd    <= 1'b1;
            state <= S_REL_RD;
          end
          S_REL_RD: begin
            pc <= pc + 16'd1;
            if (ir == 8'h6E) begin // DBNZ dp,rel
              addr <= ea;
              wr   <= 1'b1;
              wdata <= tmp - 8'd1;
              if (tmp != 8'd1) pc <= pc + 16'd1 + {{8{rdata[7]}}, rdata};
              state   <= S_WAIT;
              next_st <= S_FETCH;
            end else begin
              if (ir == 8'h2E || ir == 8'hDE) begin // CBNE
                if (a != tmp) pc <= pc + 16'd1 + {{8{rdata[7]}}, rdata};
              end else if (ir[3:0] == 4'h3) begin // BBS / BBC
                if (((tmp & bit_mask) != 8'd0) == !ir[4])
                  pc <= pc + 16'd1 + {{8{rdata[7]}}, rdata};
              end
              state <= S_FETCH;
            end
          end

          // Absolute addressing
          S_ABS_L: begin
            op1   <= rdata;
            pc    <= pc + 16'd1;
            addr  <= pc + 16'd1;
            rd    <= 1'b1;
            state <= S_ABS_H;
          end
          S_ABS_H: begin
            op2 <= rdata;
            pc  <= pc + 16'd1;
            if (ir == 8'h5F) begin // JMP !abs
              pc    <= {rdata, op1};
              state <= S_FETCH;
            end else if (ir == 8'h1F) begin // JMP [!abs+X]
              ea    <= {rdata, op1} + {8'd0, x};
              addr  <= {rdata, op1} + {8'd0, x};
              rd    <= 1'b1;
              state <= S_IND_L;
            end else if (ir == 8'h3F) begin // CALL !abs
              ea    <= {rdata, op1};
              addr  <= {8'h01, sp};
              wr    <= 1'b1;
              wdata <= (pc + 16'd1) >> 8;
              sp    <= sp - 8'd1;
              pc    <= pc + 16'd1;
              state <= S_PUSH1;
            end else begin
              ea <= (ir == 8'hF5 || ir == 8'hD5 || ir == 8'h15 || ir == 8'h35 ||
                     ir == 8'h55 || ir == 8'h75 || ir == 8'h95 || ir == 8'hB5) ? ({rdata, op1} + {8'd0, x}) :
                    (ir == 8'hF6 || ir == 8'hD6 || ir == 8'h16 || ir == 8'h36 ||
                     ir == 8'h56 || ir == 8'h76 || ir == 8'h96 || ir == 8'hB6) ? ({rdata, op1} + {8'd0, y}) :
                    {rdata, op1};
              if (ir == 8'hC5 || ir == 8'hD5 || ir == 8'hD6 || ir == 8'hC9 || ir == 8'hCC) begin
                addr <= (ir == 8'hD5) ? ({rdata, op1} + {8'd0, x}) :
                        (ir == 8'hD6) ? ({rdata, op1} + {8'd0, y}) : {rdata, op1};
                wr    <= 1'b1;
                wdata <= (ir == 8'hC9) ? x : (ir == 8'hCC) ? y : a;
                state <= S_WAIT;
                next_st <= S_FETCH;
              end else begin
                addr <= (ir == 8'hF5 || ir == 8'h15 || ir == 8'h35 || ir == 8'h55 ||
                         ir == 8'h75 || ir == 8'h95 || ir == 8'hB5) ? ({rdata, op1} + {8'd0, x}) :
                        (ir == 8'hF6 || ir == 8'h16 || ir == 8'h36 || ir == 8'h56 ||
                         ir == 8'h76 || ir == 8'h96 || ir == 8'hB6) ? ({rdata, op1} + {8'd0, y}) :
                        {rdata, op1};
                rd    <= 1'b1;
                state <= S_MEM_EXEC;
              end
            end
          end

          // Bit-addressing (mem.bit)
          S_BIT_L: begin
            op1   <= rdata;
            pc    <= pc + 16'd1;
            addr  <= pc + 16'd1;
            rd    <= 1'b1;
            state <= S_BIT_H;
          end
          S_BIT_H: begin
            op2   <= rdata;
            pc    <= pc + 16'd1;
            addr  <= {3'd0, rdata[4:0], op1};
            rd    <= 1'b1;
            state <= S_BIT_EXEC;
          end
          S_BIT_EXEC: begin
            case (ir)
              8'h0A: psw[0] <= psw[0] | ((rdata & mbit_mask) != 8'd0);
              8'h2A: psw[0] <= psw[0] | ((rdata & mbit_mask) == 8'd0);
              8'h4A: psw[0] <= psw[0] & ((rdata & mbit_mask) != 8'd0);
              8'h6A: psw[0] <= psw[0] & ((rdata & mbit_mask) == 8'd0);
              8'h8A: psw[0] <= psw[0] ^ ((rdata & mbit_mask) != 8'd0);
              8'hAA: psw[0] <= ((rdata & mbit_mask) != 8'd0);
              8'hCA: begin
                addr    <= mbit_addr;
                wr      <= 1'b1;
                wdata   <= psw[0] ? (rdata | mbit_mask) : (rdata & ~mbit_mask);
                state   <= S_WAIT;
                next_st <= S_FETCH;
              end
              8'hEA: begin
                addr    <= mbit_addr;
                wr      <= 1'b1;
                wdata   <= rdata ^ mbit_mask;
                state   <= S_WAIT;
                next_st <= S_FETCH;
              end
              default: ;
            endcase
            if (ir != 8'hCA && ir != 8'hEA) state <= S_FETCH;
          end

          // Memory read-execute / RMW
          S_MEM_EXEC: begin
            if (ir == 8'hE4 || ir == 8'hF4 || ir == 8'hE5 || ir == 8'hF5 || ir == 8'hF6 ||
                ir == 8'hE6 || ir == 8'hBF || ir == 8'hE7 || ir == 8'hF7) begin
              a <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0);
              state <= S_FETCH;
            end else if (ir == 8'hF8 || ir == 8'hF9 || ir == 8'hE9) begin
              x <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0);
              state <= S_FETCH;
            end else if (ir == 8'hEB || ir == 8'hFB || ir == 8'hEC) begin
              y <= rdata; psw[7] <= rdata[7]; psw[1] <= (rdata == 8'd0);
              state <= S_FETCH;
            end else if (ir == 8'h3E || ir == 8'h1E) begin // CMP X, mem
              psw[0] <= (x >= rdata);
              psw[7] <= (x - rdata) >> 7;
              psw[1] <= (x == rdata);
              state  <= S_FETCH;
            end else if (ir == 8'h7E || ir == 8'h5E) begin // CMP Y, mem
              psw[0] <= (y >= rdata);
              psw[7] <= (y - rdata) >> 7;
              psw[1] <= (y == rdata);
              state  <= S_FETCH;
            end else if (ir[3:0] == 4'h2) begin // SET1 / CLR1 dp.b
              addr    <= ea;
              wr      <= 1'b1;
              wdata   <= ir[4] ? (rdata & ~bit_mask) : (rdata | bit_mask);
              state   <= S_WAIT;
              next_st <= S_FETCH;
            end else if (ir == 8'h0E || ir == 8'h4E) begin // TSET1 / TCLR1 !abs
              psw[7]  <= (a - rdata) >> 7;
              psw[1]  <= ((a & rdata) == 8'd0);
              addr    <= ea;
              wr      <= 1'b1;
              wdata   <= (ir == 8'h0E) ? (rdata | a) : (rdata & ~a);
              state   <= S_WAIT;
              next_st <= S_FETCH;
            end else if (ir[3:0] == 4'hB || ir[3:0] == 4'hC) begin // RMW: ASL, ROL, LSR, ROR, DEC, INC
              addr <= ea;
              wr   <= 1'b1;
              case (ir[7:5])
                3'd0: begin wdata <= {rdata[6:0], 1'b0}; psw[0] <= rdata[7]; psw[7] <= rdata[6]; psw[1] <= (rdata[6:0] == 7'd0); end
                3'd1: begin wdata <= {rdata[6:0], psw[0]}; psw[0] <= rdata[7]; psw[7] <= rdata[6]; psw[1] <= ({rdata[6:0], psw[0]} == 8'd0); end
                3'd2: begin wdata <= {1'b0, rdata[7:1]}; psw[0] <= rdata[0]; psw[7] <= 1'b0; psw[1] <= (rdata[7:1] == 7'd0); end
                3'd3: begin wdata <= {psw[0], rdata[7:1]}; psw[0] <= rdata[0]; psw[7] <= psw[0]; psw[1] <= ({psw[0], rdata[7:1]} == 8'd0); end
                3'd4: begin wdata <= rdata - 8'd1; psw[7] <= (rdata - 8'd1) >> 7; psw[1] <= ((rdata - 8'd1) == 8'd0); end
                3'd5: begin wdata <= rdata + 8'd1; psw[7] <= (rdata + 8'd1) >> 7; psw[1] <= ((rdata + 8'd1) == 8'd0); end
                default: wdata <= rdata;
              endcase
              state   <= S_WAIT;
              next_st <= S_FETCH;
            end else begin // ALU A, mem
              alu_a = a; alu_b = rdata; alu_op = grp_alu;
              if (grp_alu != 3'd3) a <= alu_r;
              psw[0] <= alu_c_out;
              psw[7] <= alu_r[7];
              psw[1] <= (alu_r == 8'd0);
              if (grp_alu == 3'd4 || grp_alu == 3'd5) begin
                psw[6] <= alu_v_out;
                psw[3] <= alu_h_out;
              end
              state <= S_FETCH;
            end
          end

          default: state <= S_FETCH;
        endcase
      end
    end
  end
endmodule
