// sys_mem_sdram.v - the memory of the system behind the port mp_*: the SDRAM, through the arbiter
// and the controller (phase F4, step S4). It has the ports of sys_mem_bram.v, of the same module
// name: a build takes one of the two files. The SDRAM starts after mem_rst, and takes about 105 us:
// keep the system in reset until "ready". In SNES mode the controller refreshes only in "window",
// the refresh stop of the processor; else it refreshes by itself. The memory test is client 2; the
// host port (client 1) comes with step S6.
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
  mp_arb u_arb (
    .clk(clk), .rst(mem_rst), .only_cpu(running_snes),
    .c0_req(c_req), .c0_addr(c_addr), .c0_rdy(c_rdy), .c0_rvalid(c_rvalid),
    .c1_req(1'b0), .c1_we(1'b0), .c1_addr(25'd0), .c1_len(4'd0), .c1_be(2'b00), .c1_wdata(16'd0),
    .c1_rdy(), .c1_wnext(), .c1_rvalid(),
    .c2_req(t_req), .c2_we(t_we), .c2_addr(t_addr), .c2_len(t_len), .c2_be(t_be), .c2_wdata(t_wdata),
    .c2_rdy(t_rdy), .c2_wnext(t_wnext), .c2_rvalid(t_rvalid),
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
