// snes_plus_top.v - sistema completo sul modello a piu' chip dell'SNES originale:
// 5A22 (core + DMA), PPU, APU, WRAM, cartuccia, piu' i registri enhanced.
module snes_plus_top (
  input clk,
  input rst,
  // one pulse for each master clock of the console: 1 in a simulation, mclk_nco.v on a board
  input mce,
  output [15:0] dbg_pc,
  output [15:0] dbg_a,
  output [15:0] dbg_x,
  output [15:0] dbg_y,
  output dbg_vblank,
  output dbg_illegal,
  // the pixel stream of the video part (ppu_math.v), for a video output
  output pix_valid,
  output [8:0] pix_x,
  output [8:0] pix_y,
  output [14:0] pix_even,
  output [14:0] pix_odd,
  output pix_hires,
  output [3:0] bright,
  output vid_frame_start,       // one clk pulse: first clk of line 0
  output vid_field,
  output vid_interlace,
  output vid_overscan,
  // 16-bit stereo audio from S-DSP at 32 kHz
  output [15:0] audio_l,
  output [15:0] audio_r,
  output audio_valid,
  // the memory (sys_mem.v): the SDRAM in a build with sys_mem_sdram.v; else its pins rest
  input mem_rst,                // the reset of the SDRAM
  output mem_ready,             // the memory takes requests: keep rst until then
  output sd_cke,
  output sd_csn,
  output sd_rasn,
  output sd_casn,
  output sd_wen,
  output [1:0] sd_ba,
  output [12:0] sd_a,
  output [1:0] sd_dqm,
  output [15:0] sd_dq_o,
  output sd_dq_oe,
  input [15:0] sd_dq_i,
  // the test of the memory (sdram_bist.v); its read data is mt_rdata
  input mt_col10,
  input mt_req,
  input mt_we,
  input [24:0] mt_addr,
  input [3:0] mt_len,
  input [1:0] mt_be,
  input [15:0] mt_wdata,
  output mt_rdy,
  output mt_wnext,
  output mt_rvalid,
  output [15:0] mt_rdata,
  // the host port of a computer (host_port.v, in a build with the SDRAM)
  input uart_in,
  output uart_out,
  input [2:0] test_status,      // {the SDRAM holds 64 MB, its test passed, its test is over}
  output host_run,              // 1 = the system may run
  // the start from an SD card (boot_unit.v): "autoboot" holds from the end of mem_rst
  input autoboot,
  output card_clk,
  output card_mosi,
  output card_cs_n,
  input card_miso
);
  wire [23:0] bus_addr;
  wire bus_rd, bus_wr;
  wire [7:0] bus_wdata, bus_rdata;
  wire hit_wram, hit_sram, hit_ppu, hit_apu, hit_cpu, hit_ext, hit_ppup, hit_dual, hit_apu_ext;
  wire [7:0] rd_rom, rd_wram, rd_sram, rd_ppu, rd_apu, rd_cpu, rd_ext, rd_ppup, rd_dual, rd_apu_ext;
  wire in3d_en;
  wire [1:0] in3d_prio;
  wire [15:0] in3d_pix;
  wire scan_req, scan_rdy, scan_rvalid;
  wire [24:0] scan_addr;
  wire [3:0] scan_len;
  wire p_req, p_we, p_rdy, p_wnext, p_rvalid;
  wire [24:0] p_addr;
  wire [3:0] p_len;
  wire [1:0] p_be;
  wire [15:0] p_wdata;
  wire [7:0] ext_mode, ext_speed;
  wire ext_enhanced, ext_fast;
  wire vblank, hblank, tick, hv_gate, skip_153;
  wire [10:0] hclk;
  wire [8:0] vcnt;

  // the boot ROM, the SD card, and the write port of the cartridge memory
  wire boot, boot_on, boot_sized, w_req, w_rdy;
  wire [22:0] boot_mask, host_mask;
  wire [1:0] boot_mapper, host_mapper;
  wire [22:0] w_addr;
  wire [7:0] w_data, rd_boot;

  // the cartridge behind the memory port
  wire mem_pending, mem_valid, mp_req, mp_rdy, mp_rvalid;
  wire [24:0] mp_addr;
  wire [15:0] mp_rdata;
  wire ref_window;
  wire [22:0] rom_mask;
  wire [1:0] mapper;

  s_cpu_5a22 u_cpu (
    .clk(clk), .rst(rst), .mce(mce), .ext_en(ext_enhanced), .fast(ext_fast), .speed(ext_speed),
    .bus_addr(bus_addr), .bus_rd(bus_rd), .bus_wr(bus_wr), .bus_wdata(bus_wdata),
    .bus_rdata(bus_rdata), .mem_pending(mem_pending), .mem_valid(mem_valid), .ref_window(ref_window),
    .vblank(vblank),
    .hblank(hblank), .tick(tick), .hclk(hclk), .vcnt(vcnt), .skip_153(skip_153), .hv_gate(hv_gate),
    .regs_rdata(rd_cpu), .regs_hit(hit_cpu),
    .dbg_pc(dbg_pc), .dbg_a(dbg_a), .dbg_x(dbg_x), .dbg_y(dbg_y), .dbg_illegal(dbg_illegal)
  );
  // while the boot ROM is on, the cartridge rests: the memory port is free for the write port
  assign rom_mask = boot_sized ? boot_mask : host_mask;
  assign mapper = boot_sized ? boot_mapper : host_mapper;
  cart_map u_cart (.clk(clk), .rst(rst), .addr(bus_addr), .rd(bus_rd && !boot_on), .fast(ext_fast), .prefetch(ext_enhanced), .mapper(mapper), .rom_mask(rom_mask), .rdata(rd_rom), .valid(mem_valid),
                   .pending(mem_pending), .mp_req(mp_req), .mp_addr(mp_addr), .mp_rdy(mp_rdy),
                   .mp_rvalid(mp_rvalid), .mp_rdata(mp_rdata));
  wire running_snes = !rst && !ext_fast && !boot_on;
  sys_mem u_mem (
    .clk(clk), .rst(rst), .mem_rst(mem_rst), .running_snes(running_snes), .window(ref_window),
    .c_req(mp_req), .c_addr(mp_addr), .c_rdy(mp_rdy), .c_rvalid(mp_rvalid), .c_rdata(mp_rdata),
    .ready(mem_ready), .t_col10(mt_col10), .t_req(mt_req), .t_we(mt_we), .t_addr(mt_addr),
    .t_len(mt_len), .t_be(mt_be), .t_wdata(mt_wdata), .t_rdy(mt_rdy), .t_wnext(mt_wnext),
    .t_rvalid(mt_rvalid), .uart_in(uart_in), .uart_out(uart_out), .test_status(test_status),
    .host_run(host_run), .rom_mask(host_mask), .mapper(host_mapper), .autoboot(autoboot), .boot(boot),
    .w_req(w_req), .w_addr(w_addr), .w_data(w_data), .w_rdy(w_rdy),
    .scan_req(scan_req), .scan_addr(scan_addr), .scan_len(scan_len), .scan_rdy(scan_rdy), .scan_rvalid(scan_rvalid),
    .p_req(p_req), .p_we(p_we), .p_addr(p_addr), .p_len(p_len), .p_be(p_be), .p_wdata(p_wdata),
    .p_rdy(p_rdy), .p_wnext(p_wnext), .p_rvalid(p_rvalid),
    .sd_cke(sd_cke), .sd_csn(sd_csn), .sd_rasn(sd_rasn), .sd_casn(sd_casn),
    .sd_wen(sd_wen), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm), .sd_dq_o(sd_dq_o),
    .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i));
  wram u_wram (.clk(clk), .rst(rst), .addr(bus_addr), .rd(bus_rd), .wr(bus_wr), .wdata(bus_wdata), .rdata(rd_wram), .hit(hit_wram));
  cart_sram u_sram (.clk(clk), .rst(rst), .addr(bus_addr), .wr(bus_wr && !boot_on), .wdata(bus_wdata), .mapper(mapper), .rdata(rd_sram), .hit(hit_sram));
  // NTSC. The video part counts the pulses of mce.
  ppu_top u_ppu (.clk(clk), .rst(rst), .mce(mce), .pal(1'b0), .hv_gate(hv_gate),
    .addr(bus_addr), .rd(bus_rd), .wr(bus_wr), .wdata(bus_wdata), .rdata(rd_ppu), .hit(hit_ppu), .vblank(vblank),
    .pos_clk(hclk), .pos_line(vcnt), .pos_tick(tick), .pos_hblank(hblank), .pos_skip153(skip_153),
    .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_even(pix_even), .pix_odd(pix_odd),
    .pix_hires(pix_hires), .bright(bright),
    .vid_frame_start(vid_frame_start), .vid_field(vid_field), .vid_interlace(vid_interlace),
    .vid_overscan(vid_overscan),
    .in3d_en(in3d_en), .in3d_prio(in3d_prio), .in3d_pix(in3d_pix));
  ppup_top u_ppup (
    .clk(clk), .rst(rst), .ext_en(ext_enhanced),
    .addr(bus_addr), .rd(bus_rd), .wr(bus_wr), .wdata(bus_wdata), .rdata(rd_ppup), .hit(hit_ppup),
    .pos_line(vcnt), .pos_clk(hclk), .pos_tick(tick), .pix_x(pix_x), .vblank(vblank),
    .in3d_en(in3d_en), .in3d_prio(in3d_prio), .in3d_pix(in3d_pix),
    .scan_req(scan_req), .scan_addr(scan_addr), .scan_len(scan_len),
    .scan_rdy(scan_rdy), .scan_rvalid(scan_rvalid), .scan_rdata(mp_rdata),
    .p_req(p_req), .p_we(p_we), .p_addr(p_addr), .p_len(p_len), .p_be(p_be), .p_wdata(p_wdata),
    .p_rdy(p_rdy), .p_wnext(p_wnext), .p_rvalid(p_rvalid), .p_rdata(mp_rdata)
  );
  // APU: SPC700 runs at ~1.023 MHz (mce / 21)
  reg [4:0] apu_div;
  wire spc_en = mce && (apu_div == 5'd20);
  always @(posedge clk) begin
    if (rst) apu_div <= 5'd0;
    else if (mce) apu_div <= (apu_div == 5'd20) ? 5'd0 : (apu_div + 5'd1);
  end
  wire [15:0] apu_dbg_pc;
  wire [7:0] apu_dbg_a;
  apu_top u_apu (
    .clk(clk), .rst(rst), .spc_en(spc_en), .ext_en(ext_enhanced),
    .addr(bus_addr), .rd(bus_rd), .wr(bus_wr), .wdata(bus_wdata), .rdata(rd_apu), .hit(hit_apu),
    .ext_rdata(rd_apu_ext), .ext_hit(hit_apu_ext),
    .dbg_spc_pc(apu_dbg_pc), .dbg_spc_a(apu_dbg_a),
    .audio_l(audio_l), .audio_r(audio_r), .audio_valid(audio_valid)
  );
  wire cpu2_running, cpu2_illegal;
  wire [23:0] cpu2_pc;
  dual_core u_dual (
    .clk(clk), .rst(rst), .ext_en(ext_enhanced),
    .addr(bus_addr), .rd(bus_rd), .wr(bus_wr), .wdata(bus_wdata),
    .rdata(rd_dual), .hit(hit_dual),
    .cpu2_running(cpu2_running), .cpu2_pc(cpu2_pc), .cpu2_illegal(cpu2_illegal)
  );
  ext_regs u_ext (.clk(clk), .rst(rst), .addr(bus_addr), .rd(bus_rd), .wr(bus_wr), .wdata(bus_wdata), .rdata(rd_ext), .hit(hit_ext), .mode(ext_mode), .speed(ext_speed), .enhanced(ext_enhanced), .accelerated(ext_fast));

  boot_unit u_boot (.clk(clk), .rst(rst), .boot(boot), .addr(bus_addr), .wr(bus_wr), .wdata(bus_wdata),
    .rdata(rd_boot), .boot_on(boot_on), .sized(boot_sized), .size_mask(boot_mask), .mapper(boot_mapper), .w_req(w_req),
    .w_addr(w_addr), .w_data(w_data), .w_rdy(w_rdy), .card_clk(card_clk), .card_mosi(card_mosi),
    .card_cs_n(card_cs_n), .card_miso(card_miso));

  reg q_wram, q_sram, q_ppu, q_apu, q_cpu, q_ext, q_ppup, q_dual, q_apu_ext;
  always @(posedge clk) begin
    q_wram <= hit_wram; q_sram <= hit_sram && !boot_on; q_ppu <= hit_ppu;
    q_apu <= hit_apu; q_cpu <= hit_cpu;
    q_ext <= hit_ext && !hit_ppup && !hit_dual && !hit_apu_ext;
    q_ppup <= hit_ppup; q_dual <= hit_dual; q_apu_ext <= hit_apu_ext;
  end

  // The byte of the cartridge comes in the clk of mem_valid, some clocks after the read. The address
  // bus can show another device then: the other devices must not add their bits to it.
  wire [7:0] devices = (rd_wram & {8{q_wram}}) | (rd_sram & {8{q_sram}}) | (rd_ppu & {8{q_ppu}})
                     | (rd_apu & {8{q_apu}}) | (rd_cpu & {8{q_cpu}}) | (rd_ext & {8{q_ext}})
                     | (rd_ppup & {8{q_ppup}}) | (rd_dual & {8{q_dual}})
                     | (rd_apu_ext & {8{q_apu_ext}}) | rd_boot;
  assign bus_rdata = mem_valid ? rd_rom : devices;
  assign dbg_vblank = vblank;
  assign mt_rdata = mp_rdata;
endmodule
