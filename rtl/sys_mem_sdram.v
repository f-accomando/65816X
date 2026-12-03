// sys_mem_sdram.v - the memory of the system behind the port mp_*: the SDRAM, through the arbiter
// and the controller (phase F4, step S4). It has the ports of sys_mem_bram.v, of the same module
// name: a build takes one of the two files. The SDRAM starts after mem_rst, and takes about 105 us:
// keep the system in reset until "ready". In SNES mode the controller refreshes only in "window",
// the refresh stop of the processor; else it refreshes by itself. The host port is client 1, and
// the memory test client 2. The host port runs at 1,000,000 baud. While the boot ROM is in use,
// client 1 is the write port of boot_unit.v; the host port then makes no access.
module sys_mem (
  input clk,
  input rst,                    // the reset of the system: no effect here
  input mem_rst,                // the reset of the SDRAM
  input running_snes,           // the processor runs in SNES mode
  input window,                 // the refresh stop of the processor
  // the processor (cart_map.v)
  input c_req,
  input [24:0] c_addr,
  output c_rdy,
  output c_rvalid,
  output [15:0] c_rdata,
  output ready,
  // the test of the memory (sdram_bist.v), a second client of the SDRAM
  input t_col10,                // the chip has 10 column bits
  input t_req,
  input t_we,
  input [24:0] t_addr,
  input [3:0] t_len,
  input [1:0] t_be,
  input [15:0] t_wdata,
  output t_rdy,
  output t_wnext,
  output t_rvalid,
  // the host port of a computer (host_port.v) and the size of the ROM that it sets
  input uart_in,
  output uart_out,
  input [2:0] test_status,      // {the chip holds 64 MB, the test passed, the test is over}
  output host_run,              // 1 = the system may run
  output [22:0] rom_mask,
  output [1:0] mapper,
  // the start from the SD card (boot_unit.v): its write port into the cartridge memory
  input autoboot,
  output boot,                  // 1 = this start uses the boot ROM
  input w_req,
  input [22:0] w_addr,          // byte address
  input [7:0] w_data,
  output w_rdy,
  // PPU+ scan-out (client 3) and ADMA/WB (client 4)
  input scan_req,
  input [24:0] scan_addr,
  input [3:0] scan_len,
  output scan_rdy,
  output scan_rvalid,
  input p_req,
  input p_we,
  input [24:0] p_addr,
  input [3:0] p_len,
  input [1:0] p_be,
  input [15:0] p_wdata,
  output p_rdy,
  output p_wnext,
  output p_rvalid,
  // the pins of the SDRAM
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
  input [15:0] sd_dq_i
);
  wire mp_req, mp_we, mp_rdy, mp_wnext, mp_rvalid;
  wire [24:0] mp_addr;
  wire [3:0] mp_len;
  wire [1:0] mp_be;
  wire [15:0] mp_wdata;
  wire [7:0] host_divider = 8'd25;      // 25 MHz / 1,000,000 baud; a bench can change it
  wire h_req, h_we, h_rvalid;
  wire [24:0] h_addr;
  wire [1:0] h_be;
  wire [15:0] h_wdata;
  wire c1_rdy;
  wire h_ready = !boot && c1_rdy;
  assign w_rdy = boot && c1_rdy;
  host_port u_host (
    .clk(clk), .rst(mem_rst), .divider(host_divider), .line_in(uart_in), .line_out(uart_out),
    .test(test_status), .autoboot(autoboot), .run(host_run),
    .boot(boot), .rom_mask(rom_mask), .mapper(mapper), .req(h_req), .we(h_we), .addr(h_addr),
    .be(h_be), .wdata(h_wdata), .rdy(h_ready), .rvalid(h_rvalid), .rdata(c_rdata)
  );
  mp_arb u_arb (
    .clk(clk), .rst(mem_rst), .only_cpu(running_snes),
    .c0_req(c_req), .c0_addr(c_addr), .c0_rdy(c_rdy), .c0_rvalid(c_rvalid),
    .c1_req(boot ? w_req : h_req), .c1_we(boot ? 1'b1 : h_we),
    .c1_addr(boot ? {3'b000, w_addr[22:1]} : h_addr), .c1_len(4'd0),
    .c1_be(boot ? (w_addr[0] ? 2'b10 : 2'b01) : h_be), .c1_wdata(boot ? {w_data, w_data} : h_wdata),
    .c1_rdy(c1_rdy), .c1_wnext(), .c1_rvalid(h_rvalid),
    .c2_req(t_req), .c2_we(t_we), .c2_addr(t_addr), .c2_len(t_len), .c2_be(t_be), .c2_wdata(t_wdata),
    .c2_rdy(t_rdy), .c2_wnext(t_wnext), .c2_rvalid(t_rvalid),
    .c3_req(scan_req), .c3_addr(scan_addr), .c3_len(scan_len), .c3_rdy(scan_rdy), .c3_rvalid(scan_rvalid),
    .c4_req(p_req), .c4_we(p_we), .c4_addr(p_addr), .c4_len(p_len), .c4_be(p_be), .c4_wdata(p_wdata),
    .c4_rdy(p_rdy), .c4_wnext(p_wnext), .c4_rvalid(p_rvalid),
    .mp_req(mp_req), .mp_we(mp_we), .mp_addr(mp_addr), .mp_len(mp_len), .mp_be(mp_be),
    .mp_wdata(mp_wdata), .mp_rdy(mp_rdy), .mp_wnext(mp_wnext), .mp_rvalid(mp_rvalid)
  );
  sdram_ctrl u_ctrl (
    .clk(clk), .rst(mem_rst), .col10(t_col10), .windowed(running_snes), .window(window),
    .started(ready),
    .mp_req(mp_req), .mp_rdy(mp_rdy), .mp_we(mp_we), .mp_addr(mp_addr), .mp_len(mp_len), .mp_be(mp_be),
    .mp_wdata(mp_wdata), .mp_wnext(mp_wnext), .mp_rvalid(mp_rvalid), .mp_rdata(c_rdata),
    .sd_cke(sd_cke), .sd_csn(sd_csn), .sd_rasn(sd_rasn), .sd_casn(sd_casn), .sd_wen(sd_wen),
    .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe),
    .sd_dq_i(sd_dq_i)
  );
endmodule
