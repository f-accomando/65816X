// mp_arb.v - 5-client arbiter of the memory port mp_* (phase F4 + F9 PPU+).
// Clients: 3 = PPU+ scan-out (highest priority when !only_cpu), 0 = CPU/ROM,
// 1 = host/boot, 2 = memory test (BIST), 4 = PPU+ ADMA/write-back.
// When only_cpu = 1 (SNES mode), only client 0 gets the port.
module mp_arb (
  input clk,
  input rst,
  input only_cpu,
  // client 0: CPU/ROM reads of one word
  input c0_req,
  input [24:0] c0_addr,
  output c0_rdy,
  output c0_rvalid,
  // client 1: host port / boot unit
  input c1_req,
  input c1_we,
  input [24:0] c1_addr,
  input [3:0] c1_len,
  input [1:0] c1_be,
  input [15:0] c1_wdata,
  output c1_rdy,
  output c1_wnext,
  output c1_rvalid,
  // client 2: SDRAM BIST
  input c2_req,
  input c2_we,
  input [24:0] c2_addr,
  input [3:0] c2_len,
  input [1:0] c2_be,
  input [15:0] c2_wdata,
  output c2_rdy,
  output c2_wnext,
  output c2_rvalid,
  // client 3: PPU+ scan-out (read-only, deadline 1 line)
  input c3_req,
  input [24:0] c3_addr,
  input [3:0] c3_len,
  output c3_rdy,
  output c3_rvalid,
  // client 4: PPU+ ADMA + band write-back
  input c4_req,
  input c4_we,
  input [24:0] c4_addr,
  input [3:0] c4_len,
  input [1:0] c4_be,
  input [15:0] c4_wdata,
  output c4_rdy,
  output c4_wnext,
  output c4_rvalid,
  // the controller; its read data goes to all clients
  output mp_req,
  output mp_we,
  output [24:0] mp_addr,
  output [3:0] mp_len,
  output [1:0] mp_be,
  output [15:0] mp_wdata,
  input mp_rdy,
  input mp_wnext,
  input mp_rvalid
);
  reg [2:0] sel;
  reg [2:0] owner;

  assign mp_req   = (sel == 3'd3) ? c3_req : (sel == 3'd1) ? c1_req :
                    (sel == 3'd2) ? c2_req : (sel == 3'd4) ? c4_req : c0_req;
  assign mp_we    = (sel == 3'd1) ? c1_we : (sel == 3'd2) ? c2_we :
                    (sel == 3'd4) ? c4_we : 1'b0;
  assign mp_addr  = (sel == 3'd3) ? c3_addr : (sel == 3'd1) ? c1_addr :
                    (sel == 3'd2) ? c2_addr : (sel == 3'd4) ? c4_addr : c0_addr;
  assign mp_len   = (sel == 3'd3) ? c3_len : (sel == 3'd1) ? c1_len :
                    (sel == 3'd2) ? c2_len : (sel == 3'd4) ? c4_len : 4'd0;
  assign mp_be    = (sel == 3'd1) ? c1_be : (sel == 3'd2) ? c2_be :
                    (sel == 3'd4) ? c4_be : 2'b11;

  wire [2:0] data_from = mp_wnext ? owner : sel;
  assign mp_wdata = (data_from == 3'd4) ? c4_wdata :
                    (data_from == 3'd2) ? c2_wdata : c1_wdata;

  assign c0_rdy = (sel == 3'd0) && mp_rdy;
  assign c1_rdy = (sel == 3'd1) && mp_rdy;
  assign c2_rdy = (sel == 3'd2) && mp_rdy;
  assign c3_rdy = (sel == 3'd3) && mp_rdy;
  assign c4_rdy = (sel == 3'd4) && mp_rdy;

  assign c0_rvalid = mp_rvalid && (owner == 3'd0);
  assign c1_rvalid = mp_rvalid && (owner == 3'd1);
  assign c2_rvalid = mp_rvalid && (owner == 3'd2);
  assign c3_rvalid = mp_rvalid && (owner == 3'd3);
  assign c4_rvalid = mp_rvalid && (owner == 3'd4);

  assign c1_wnext = mp_wnext && (owner == 3'd1);
  assign c2_wnext = mp_wnext && (owner == 3'd2);
  assign c4_wnext = mp_wnext && (owner == 3'd4);

  always @(posedge clk) begin
    if (rst) begin
      sel <= 3'd0; owner <= 3'd0;
    end else begin
      sel <= only_cpu ? 3'd0 :
             c3_req   ? 3'd3 :
             c0_req   ? 3'd0 :
             c1_req   ? 3'd1 :
             c2_req   ? 3'd2 :
             c4_req   ? 3'd4 : 3'd0;
      if (mp_req && mp_rdy) owner <= sel;
    end
  end
endmodule
