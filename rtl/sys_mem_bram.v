// sys_mem_bram.v - the memory of the system behind the port mp_*: block memory (mp_bram.v). It
// has the ports of sys_mem_sdram.v, of the same module name: a build takes one of the two files.
// rtl/files.f takes this one; the pins of the SDRAM rest.
module sys_mem (
  input clk,
  input rst,                    // the reset of the system
  input mem_rst,                // the reset of the SDRAM: no effect here
  input running_snes,
  input window,
  // the processor (cart_map.v)
  input c_req,
  input [24:0] c_addr,
  output c_rdy,
  output c_rvalid,
  output [15:0] c_rdata,
  output ready,                 // 1 = the memory takes requests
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
  // PPU+ scan-out (client 3) and ADMA/WB (client 4) - inactive on BRAM build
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
  wire [2:0] mem_latency = 3'd4;       // a bench can change both
  wire mem_stall = 1'b0;
  mp_bram u_bram (.clk(clk), .rst(rst), .mp_req(c_req), .mp_addr(c_addr), .mp_rdy(c_rdy),
                  .mp_rvalid(c_rvalid), .mp_rdata(c_rdata), .latency(mem_latency), .stall(mem_stall));
  assign ready = 1'b1;
  assign t_rdy = 1'b0;         // block memory needs no test
  assign t_wnext = 1'b0;
  assign t_rvalid = 1'b0;
  assign uart_out = 1'b1;      // no host port: the system runs, with a ROM of 64 KB
  assign host_run = 1'b1;
  assign rom_mask = 23'h00FFFF;
  assign mapper = 2'd0;
  assign boot = 1'b0;          // no boot ROM: the memory holds the ROM from its start
  assign w_rdy = 1'b1;
  assign sd_cke = 1'b0;
  assign sd_csn = 1'b1;
  assign sd_rasn = 1'b1;
  assign sd_casn = 1'b1;
  assign sd_wen = 1'b1;
  assign sd_ba = 2'b00;
  assign sd_a = 13'd0;
  assign sd_dqm = 2'b11;
  assign sd_dq_o = 16'd0;
  assign sd_dq_oe = 1'b0;
  assign scan_rdy = 1'b0; assign scan_rvalid = 1'b0;
  assign p_rdy = 1'b0; assign p_wnext = 1'b0; assign p_rvalid = 1'b0;
endmodule
