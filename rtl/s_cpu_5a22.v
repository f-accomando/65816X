// s_cpu_5a22.v - equivalente del Ricoh 5A22: core + registri $42xx + DMA ($43xx)
// Moltiplicazione e divisione: un bit per ciclo di CPU, 8 e 16 cicli come l'originale; il
// risultato letto prima e' quello parziale. Timer H/V: s5a22_timer.v. HDMA: s5a22_hdma.v, che
// ha la precedenza sul DMA generale. Semplificazioni: registri joypad assenti.
// A processor cycle takes the master clocks of the SNES, or 3 clks in accelerated mode (s5a22_bus.v).
// The read data of the processor stays in a register from the first clk of phase 1, and its write
// reaches the bus from a register in that clk. The data of a read of the cartridge comes later,
// through the memory port (cart_map.v): the 5A22 takes it in the clk of mem_valid.
// The DMA starts after the processor cycle that follows the write of $420B. Its times, in master
// clocks (docs/design/snes-timing.md): up to the next multiple of 8 since reset, 8 for the whole
// transfer, 8 for each channel, 8 for each byte, and then up to a whole number of the processor
// cycle that waits, counted from the stop. In accelerated mode the processor goes on after the
// last byte.
// The memory refresh: in SNES mode, the processor stops for 40 master clocks in each line, at the
// first cycle boundary from master clock 538 of the line (first frame), then from the multiple of 8
// since reset nearest 536. A DMA waits too.
module s_cpu_5a22 (
  input clk,
  input rst,
  input mce,                    // master clock enable
  input ext_en,
  input fast,                  // accelerated mode: shorter processor cycles
  input [7:0] speed,           // $5F02: extra clks per cycle in accelerated mode
  output [23:0] bus_addr,
  output bus_rd,
  output bus_wr,
  output [7:0] bus_wdata,
  input [7:0] bus_rdata,
  input mem_pending,            // a read of the memory port is under way
  input mem_valid,              // its byte is on bus_rdata in this clk
  output ref_window,            // the processor stands still for the memory refresh
  input vblank,
  // position of the picture, for the timer
  input hblank,
  input tick,                  // first clk of a new master clock
  input [10:0] hclk,           // master clock in the line
  input [8:0] vcnt,
  input skip_153,
  output hv_gate,              // bit 7 of $4201, the latch pin of the PPU
  output reg [7:0] regs_rdata,
  output regs_hit,
  output [15:0] dbg_pc,
  output [15:0] dbg_a,
  output [15:0] dbg_x,
  output [15:0] dbg_y,
  output dbg_illegal
);
  wire [23:0] c_addr;
  wire timeup;
  wire c_rd, c_wr;
  wire [7:0] c_wdata;
  // the states of the DMA
  localparam D_IDLE = 3'd0, D_WRITE = 3'd1, D_LAST = 3'd2, D_ALIGN = 3'd3, D_HEAD = 3'd4,
             D_CHANNEL = 3'd5, D_BYTE = 3'd6, D_END = 3'd7;
  reg [2:0] dstate;
  wire dma_active = (dstate == D_BYTE);     // the bus belongs to the DMA
  wire dma_stop = (dstate == D_ALIGN) || (dstate == D_HEAD) || (dstate == D_CHANNEL) || dma_active ||
                  (dstate == D_END);
  wire hd_req, hd_own;            // HDMA: it stops the processor; the bus belongs to it
  reg refresh;                    // the memory refresh stops the processor
  wire halt = dma_stop | hd_req | refresh;

  // the core stops at the next CPU cycle while halt = 1, also inside an instruction
  wire c_vda, c_vpa, c_sync, c_cyc_end;
  wire bus_wait, cpu_busy;
  wire [2:0] mphase;
  wire [3:0] next_length;
  reg memsel;                     // $420D bit 0
  s5a22_bus u_bus (
    .clk(clk), .rst(rst), .mce(mce), .halt(halt), .addr(c_addr), .vda(c_vda), .vpa(c_vpa),
    .memsel(memsel), .fast(fast), .speed(speed), .hold(mem_pending), .bus_wait(bus_wait),
    .busy(cpu_busy), .mphase(mphase), .next_length(next_length)
  );
  // the read data arrives in the clk after the strobe, or with mem_valid for the memory port; a
  // device can change it later
  wire mem_ready = !mem_pending || mem_valid;     // the byte of the last read is here
  reg rd_q;
  reg [7:0] din_q;
  always @(posedge clk) begin
    rd_q <= c_rd;
    if (mem_valid || (rd_q && !mem_pending)) din_q <= bus_rdata;
  end
  c816_core u_core (
    .clk(clk), .rst(rst), .halt(halt), .bus_wait(bus_wait), .ext_en(ext_en), .nmi(nmi_flag && nmitimen[7]), .irq(timeup),
    .din(din_q), .addr(c_addr), .rd(c_rd), .wr(c_wr), .wdata(c_wdata),
    .vda(c_vda), .vpa(c_vpa), .sync(c_sync), .cyc_end(c_cyc_end), .dbg_illegal(dbg_illegal),
    .dbg_pc(dbg_pc), .dbg_a(dbg_a), .dbg_x(dbg_x), .dbg_y(dbg_y)
  );

  // ---- registri DMA per canale ----
  reg [7:0] d_ctrl [0:7];
  reg [7:0] d_b    [0:7];
  reg [7:0] d_al   [0:7];
  reg [7:0] d_ah   [0:7];
  reg [7:0] d_ab   [0:7];
  reg [7:0] d_cl   [0:7];
  reg [7:0] d_ch   [0:7];
  reg [7:0] d_ib   [0:7];        // $43x7: bank of the HDMA data in the indirect modes
  reg [7:0] d_tl   [0:7];        // $43x8-$43x9: place in the HDMA table
  reg [7:0] d_th   [0:7];
  reg [7:0] d_ln   [0:7];        // $43xA: line counter
  reg [7:0] d_un   [0:7];        // $43xB and $43xF: a byte without a function
  reg [7:0] mdmaen, hdmaen, nmitimen, wrio;
  reg [2:0] dch;
  reg [1:0] dph;                  // a DMA byte: 0 read, 1 take (it waits for the data), 2 write
  reg [2:0] sc;                   // master clocks of the DMA slot of 8 before this clk
  reg [3:0] pm;                   // master clocks since the stop, modulo the cycle that waits
  reg [7:0] dbuf;                 // the byte between its read and its write
  reg [1:0] dpat;

  wire [2:0] hd_ch;
  wire [2:0] ech = hd_own ? hd_ch : dch;      // the channel of the unit that works
  wire [7:0] cur_ctrl = d_ctrl[ech];
  wire [7:0] cur_b = d_b[ech];
  wire [23:0] a_addr = {d_ab[ech], d_ah[ech], d_al[ech]};
  wire [15:0] cnt_cur = {d_ch[ech], d_cl[ech]};
  wire [15:0] a_next = cur_ctrl[4] ? (a_addr[15:0] - 16'd1) : (a_addr[15:0] + 16'd1);
  wire [15:0] cnt_next = cnt_cur - 16'd1;

  reg [7:0] boff;
  always @* begin
    case (cur_ctrl[2:0])
      3'd1: boff = {7'd0, dpat[0]};
      3'd3, 3'd7: boff = {7'd0, dpat[1]};
      3'd4: boff = {6'd0, dpat};
      3'd5: boff = {7'd0, dpat[0]};
      default: boff = 8'd0;
    endcase
  end
  wire [23:0] b_addr = 24'h002100 + {16'h0000, cur_b + boff};

  // ---- memory refresh ----
  reg [5:0] rcount;               // master clocks of the stop before this clk
  reg first_frame;                // the frame that starts with the reset
  reg [8:0] line_q;
  wire ref_point = tick && (first_frame ? (hclk == 11'd538) :
                            (mphase == 3'd0 && hclk >= 11'd532 && hclk <= 11'd539));
  wire ref_hold = refresh && !cpu_busy;                // the processor stands still for it
  assign ref_window = ref_hold;

  wire slot_end = mce && !hd_own && !ref_hold && sc == 3'd7;   // the last master clock of a slot
  wire byte_end = dma_active && dph == 2'd2 && slot_end;    // the write of a byte
  wire [3:0] pm_next = (pm + 4'd1 == next_length) ? 4'd0 : pm + 4'd1;
  // the channels that are still to do, and the lowest one
  wire [7:0] others = mdmaen & ~(8'h01 << dch);
  wire [2:0] first = mdmaen[0] ? 3'd0 : mdmaen[1] ? 3'd1 : mdmaen[2] ? 3'd2 : mdmaen[3] ? 3'd3 :
                     mdmaen[4] ? 3'd4 : mdmaen[5] ? 3'd5 : mdmaen[6] ? 3'd6 : 3'd7;

  wire a_is_wram = (a_addr[23:17] == 7'b0111111) || (!a_addr[22] && (a_addr[15:13] == 3'b000));
  wire b_is_wram = (b_addr == 24'h002180);
  wire wram_conflict = a_is_wram && b_is_wram;

  reg [23:0] d_addr;
  reg d_rd, d_wr;
  reg [7:0] d_wdata;
  always @* begin
    d_addr = 24'h000000; d_rd = 1'b0; d_wr = 1'b0; d_wdata = 8'h00;
    if (dma_active) begin
      if (dph != 2'd2) begin
        d_addr = cur_ctrl[7] ? b_addr : a_addr; d_rd = (dph == 2'd0);
      end else begin
        d_addr = cur_ctrl[7] ? a_addr : b_addr; d_wr = byte_end && !wram_conflict; d_wdata = dbuf;
      end
    end
  end

  // ---- HDMA ----
  wire hd_grant, hd_rd, hd_wr, das_we, a2a_we, ntrl_we;
  wire [7:0] hd_used, hd_wdata, ntrl_new;
  wire [15:0] das_new, a2a_new;
  wire [23:0] hd_addr;
  s5a22_hdma u_hdma (
    .clk(clk), .rst(rst), .mce(mce), .tick(tick), .hclk(hclk), .vcnt(vcnt), .vblank(vblank), .enable(hdmaen),
    // the second term cannot act today: the HDMA takes the bus an odd number of master clocks after
    // reset, and a DMA starts a byte after an even number. It stays for other positions
    .dma_split(cpu_busy || (dma_active && !byte_end)), .ready(mem_ready),
    .r_ctrl(cur_ctrl), .r_b(cur_b), .r_a1t(a_addr[15:0]), .r_a1b(a_addr[23:16]), .r_das(cnt_cur),
    .r_dasb(d_ib[ech]), .r_a2a({d_th[ech], d_tl[ech]}), .r_ntrl(d_ln[ech]), .rdata(bus_rdata),
    .req(hd_req), .own(hd_own), .ch(hd_ch), .grant(hd_grant), .used(hd_used),
    .addr(hd_addr), .rd(hd_rd), .wr(hd_wr), .wdata(hd_wdata), .das_we(das_we), .das_new(das_new),
    .a2a_we(a2a_we), .a2a_new(a2a_new), .ntrl_we(ntrl_we), .ntrl_new(ntrl_new)
  );

  // The written byte of the core comes through its arithmetic. A register cuts that path to the
  // devices (timing): the write acts in the second clk of the cycle. The address holds in the whole
  // cycle, and no transfer takes the bus inside a cycle.
  reg wr_q;
  reg [7:0] wdata_q;
  assign bus_addr  = hd_own ? hd_addr  : dma_active ? d_addr  : c_addr;
  assign bus_rd    = hd_own ? hd_rd    : dma_active ? d_rd    : c_rd;
  assign bus_wr    = hd_own ? hd_wr    : dma_active ? d_wr    : wr_q;
  assign bus_wdata = hd_own ? hd_wdata : dma_active ? d_wdata : wdata_q;
  always @(posedge clk) begin
    wr_q <= c_wr && !rst;
    wdata_q <= c_wdata;
  end

  // ---- registri $42xx ----
  reg [7:0] wrmpya, wrdiv_l, wrdiv_h;
  reg [15:0] rddiv, rdmpy;
  reg [23:0] alu_shift;
  reg [3:0] mpy_left;
  reg [4:0] div_left;
  reg alu_wait;                  // il calcolo comincia dal ciclo dopo la scrittura
  wire [23:0] div_next = {1'b0, alu_shift[23:1]};
  wire div_fits = ({8'h00, rdmpy} >= div_next);
  reg nmi_flag, vblank_q;

  assign regs_hit = (bus_addr[22] == 1'b0) && ((bus_addr[15:5] == 11'h210) || (bus_addr[15:7] == 9'h086));

  reg [7:0] rb;
  always @* begin
    rb = 8'h00;
    if (bus_addr[15:5] == 11'h210) begin
      case (bus_addr[4:0])
        5'h10: rb = {nmi_flag, 3'b000, 4'h2};
        5'h11: rb = {timeup, 7'h00};
        5'h12: rb = {vblank, hblank, 6'h00};       // bit 0, the joypad read, is always 0
        5'h14: rb = rddiv[7:0];
        5'h15: rb = rddiv[15:8];
        5'h16: rb = rdmpy[7:0];
        5'h17: rb = rdmpy[15:8];
        default: rb = 8'h00;
      endcase
    end else begin
      case (bus_addr[3:0])
        4'h0: rb = d_ctrl[bus_addr[6:4]];
        4'h1: rb = d_b[bus_addr[6:4]];
        4'h2: rb = d_al[bus_addr[6:4]];
        4'h3: rb = d_ah[bus_addr[6:4]];
        4'h4: rb = d_ab[bus_addr[6:4]];
        4'h5: rb = d_cl[bus_addr[6:4]];
        4'h6: rb = d_ch[bus_addr[6:4]];
        4'h7: rb = d_ib[bus_addr[6:4]];
        4'h8: rb = d_tl[bus_addr[6:4]];
        4'h9: rb = d_th[bus_addr[6:4]];
        4'hA: rb = d_ln[bus_addr[6:4]];
        4'hB, 4'hF: rb = d_un[bus_addr[6:4]];
        default: rb = 8'h00;
      endcase
    end
  end

  assign hv_gate = wrio[7];

  // a transfer cannot reach the registers $42xx and $43xx: only the processor acts on them
  wire cpu_rd = bus_rd && !dma_active && !hd_own && bus_addr[22] == 1'b0;
  wire cpu_wr = bus_wr && !dma_active && !hd_own && bus_addr[22] == 1'b0;

  // ---- writes of the channel registers: one writer in each clk, one port for each memory ----
  wire reg_wr = cpu_wr && (bus_addr[15:7] == 9'h086);
  wire [3:0] reg_n = bus_addr[3:0];
  wire dma_step = byte_end;                          // the general transfer writes a byte
  wire [2:0] reg_ch = hd_own ? hd_ch : dma_active ? dch : bus_addr[6:4];
  wire move_a = dma_step && !cur_ctrl[3];
  always @(posedge clk) begin
    if (reg_wr && reg_n == 4'h0) d_ctrl[reg_ch] <= bus_wdata;
    if (reg_wr && reg_n == 4'h1) d_b[reg_ch] <= bus_wdata;
    if (move_a || (reg_wr && reg_n == 4'h2)) d_al[reg_ch] <= move_a ? a_next[7:0] : bus_wdata;
    if (move_a || (reg_wr && reg_n == 4'h3)) d_ah[reg_ch] <= move_a ? a_next[15:8] : bus_wdata;
    if (reg_wr && reg_n == 4'h4) d_ab[reg_ch] <= bus_wdata;
    if (das_we || dma_step || (reg_wr && reg_n == 4'h5))
      d_cl[reg_ch] <= das_we ? das_new[7:0] : dma_step ? cnt_next[7:0] : bus_wdata;
    if (das_we || dma_step || (reg_wr && reg_n == 4'h6))
      d_ch[reg_ch] <= das_we ? das_new[15:8] : dma_step ? cnt_next[15:8] : bus_wdata;
    if (reg_wr && reg_n == 4'h7) d_ib[reg_ch] <= bus_wdata;
    if (a2a_we || (reg_wr && reg_n == 4'h8)) d_tl[reg_ch] <= a2a_we ? a2a_new[7:0] : bus_wdata;
    if (a2a_we || (reg_wr && reg_n == 4'h9)) d_th[reg_ch] <= a2a_we ? a2a_new[15:8] : bus_wdata;
    if (ntrl_we || (reg_wr && reg_n == 4'hA)) d_ln[reg_ch] <= ntrl_we ? ntrl_new : bus_wdata;
    if (reg_wr && (reg_n == 4'hB || reg_n == 4'hF)) d_un[reg_ch] <= bus_wdata;
  end

  // ---- H and V timer: $4207-$420A, $4211 ----
  reg [8:0] htime, vtime;
  s5a22_timer u_timer (
    .clk(clk), .rst(rst), .tick(tick), .hclk(hclk), .vcnt(vcnt), .mode(nmitimen[5:4]),
    .load(cpu_wr && bus_addr[15:0] == 16'h4200), .load_mode(bus_wdata[5:4]),
    .htime(htime), .vtime(vtime),
    .ack(cpu_rd && bus_addr[15:0] == 16'h4211), .skip_153(skip_153), .timeup(timeup)
  );

  always @(posedge clk) begin
    regs_rdata <= rb;
    if (rst) begin
      dstate <= D_IDLE; mdmaen <= 8'd0; hdmaen <= 8'd0; nmitimen <= 8'd0;
      dch <= 3'd0; dph <= 2'd0; dpat <= 2'd0; memsel <= 1'b0; sc <= 3'd0; pm <= 4'd0;
      refresh <= 1'b0; rcount <= 6'd0; first_frame <= 1'b1; line_q <= 9'd0;
      wrmpya <= 8'd0; wrdiv_l <= 8'd0; wrdiv_h <= 8'd0; rddiv <= 16'd0; rdmpy <= 16'd0;
      alu_shift <= 24'd0; mpy_left <= 4'd0; div_left <= 5'd0; alu_wait <= 1'b0;
      nmi_flag <= 1'b0; vblank_q <= 1'b0; htime <= 9'h1FF; vtime <= 9'h1FF; wrio <= 8'hFF;
    end else begin
      vblank_q <= vblank;
      if (cpu_rd && bus_addr[15:0] == 16'h4210) nmi_flag <= 1'b0;
      if (!vblank && vblank_q) nmi_flag <= 1'b0;    // the flag ends with the vertical blank
      if (vblank && !vblank_q) nmi_flag <= 1'b1;    // last: a read in this clk loses no NMI

      // motore DMA
      if (dma_active && !hd_own && dph == 2'd1) dbuf <= bus_rdata;
      // a refresh of 40 master clocks leaves the count of the slot as it was
      if (mce && !hd_own) sc <= sc + 3'd1;
      if (tick) begin
        line_q <= vcnt;
        if (vcnt == 9'd0 && line_q != 9'd0) first_frame <= 1'b0;
      end
      if (ref_point && !fast) begin
        refresh <= 1'b1;
        rcount <= 6'd0;
      end else if (ref_hold && mce) begin
        if (rcount == 6'd39) refresh <= 1'b0;
        rcount <= rcount + 6'd1;
      end
      if (mce && dma_stop) pm <= pm_next;
      case (dstate)
        D_WRITE: if (c_cyc_end) dstate <= D_LAST;       // the write of $420B ends
        D_LAST: if (c_cyc_end) begin dstate <= D_ALIGN; pm <= 4'd0; end
        D_ALIGN: if (mce && !hd_own && !ref_hold && mphase == 3'd7) begin dstate <= D_HEAD; sc <= 3'd0; end
        D_HEAD: if (slot_end) dstate <= D_CHANNEL;
        D_CHANNEL: if (slot_end) begin
          if (mdmaen == 8'd0) dstate <= D_END;
          else begin dstate <= D_BYTE; dch <= first; dph <= 2'd0; dpat <= 2'd0; end
        end
        D_BYTE: if (!hd_own) begin
          if (dph == 2'd0) dph <= 2'd1;
          else if (dph == 2'd1) begin
            if (mem_ready) dph <= 2'd2;
          end else if (slot_end) begin
            dph <= 2'd0; dpat <= dpat + 2'd1;
            if (cnt_cur == 16'd1) begin
              mdmaen <= others;
              dstate <= (others != 8'h00) ? D_CHANNEL : fast ? D_IDLE : D_END;
            end
          end
        end
        D_END: if (!hd_req && (fast || (mce && pm_next == 4'd0))) dstate <= D_IDLE;
        default: ;
      endcase
      // HDMA takes the bus: the general transfers on its channels end
      if (hd_grant) begin
        mdmaen <= mdmaen & ~hd_used & ~((dma_step && cnt_cur == 16'd1) ? (8'h01 << dch) : 8'h00);
        if (dma_active && hd_used[dch] && !(dma_step && cnt_cur == 16'd1)) begin
          dstate <= ((mdmaen & ~hd_used) != 8'h00) ? D_CHANNEL : D_END;
          dph <= 2'd0;
        end
      end

      // un passo di moltiplicazione o divisione alla fine di ogni ciclo di CPU
      if (c_cyc_end) begin
        if (alu_wait) alu_wait <= 1'b0;
        else if (mpy_left != 4'd0) begin
          if (rddiv[0]) rdmpy <= rdmpy + alu_shift[15:0];
          rddiv <= {1'b0, rddiv[15:1]};
          alu_shift <= {alu_shift[22:0], 1'b0};
          mpy_left <= mpy_left - 4'd1;
        end else if (div_left != 5'd0) begin
          if (div_fits) rdmpy <= rdmpy - div_next[15:0];
          rddiv <= {rddiv[14:0], div_fits};
          alu_shift <= div_next;
          div_left <= div_left - 5'd1;
        end
      end

      // scritture ai registri
      if (cpu_wr) begin
        if (bus_addr[15:5] == 11'h210) begin
          case (bus_addr[4:0])
            5'h00: nmitimen <= bus_wdata;
            5'h01: wrio <= bus_wdata;
            5'h02: wrmpya <= bus_wdata;
            5'h03: begin
              rdmpy <= 16'd0; rddiv <= {bus_wdata, wrmpya}; alu_shift <= {16'd0, bus_wdata};
              mpy_left <= 4'd8; div_left <= 5'd0; alu_wait <= 1'b1;
            end
            5'h04: wrdiv_l <= bus_wdata;
            5'h05: wrdiv_h <= bus_wdata;
            5'h07: htime[7:0] <= bus_wdata;
            5'h08: htime[8] <= bus_wdata[0];
            5'h09: vtime[7:0] <= bus_wdata;
            5'h0A: vtime[8] <= bus_wdata[0];
            5'h06: begin
              rdmpy <= {wrdiv_h, wrdiv_l}; alu_shift <= {bus_wdata, 16'd0};
              div_left <= 5'd16; mpy_left <= 4'd0; alu_wait <= 1'b1;
            end
            5'h0B: begin
              mdmaen <= bus_wdata;
              if (bus_wdata == 8'h00) dstate <= D_IDLE;
              else if (dstate == D_IDLE) dstate <= D_WRITE;
            end
            5'h0C: hdmaen <= bus_wdata;
            5'h0D: memsel <= bus_wdata[0];
            default: ;
          endcase
        end
      end
    end
  end
endmodule
