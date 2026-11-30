// mp_arb.v - the arbiter of the memory port mp_* (phase F4, step S4, docs/design/memory.md,
// section 2.6): client 0 the 5A22 (through cart_map.v), client 1 the host port, client 2 the memory
// test. Priority 0, 1, 2. The selection is a register, which stands at client 0 while no other
// client asks: the request of the processor goes through in its own clk. While the system runs in
// SNES mode (only_cpu = 1), no other client gets the port, so that no access delays the processor.
// The words of an access go to the client that the controller took: its rvalid, and its wnext with
// its data.
module mp_arb (
  input clk,
  input rst,
  input only_cpu,
  // client 0: reads of one word
  input c0_req,
  input [24:0] c0_addr,
  output c0_rdy,
  output c0_rvalid,
  // client 1
  input c1_req,
  input c1_we,
  input [24:0] c1_addr,
  input [3:0] c1_len,
  input [1:0] c1_be,
  input [15:0] c1_wdata,
  output c1_rdy,
  output c1_wnext,
  output c1_rvalid,
  // client 2
  input c2_req,
  input c2_we,
  input [24:0] c2_addr,
  input [3:0] c2_len,
  input [1:0] c2_be,
  input [15:0] c2_wdata,
  output c2_rdy,
  output c2_wnext,
  output c2_rvalid,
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
  reg [1:0] sel;                // the client whose request the controller sees
  reg [1:0] owner;              // the client of the access under way

  wire first = (sel == 2'd1);
  wire second = (sel == 2'd2);
  assign mp_req = first ? c1_req : second ? c2_req : c0_req;
  assign mp_we = first ? c1_we : second ? c2_we : 1'b0;
  assign mp_addr = first ? c1_addr : second ? c2_addr : c0_addr;
  assign mp_len = first ? c1_len : second ? c2_len : 4'd0;
  assign mp_be = first ? c1_be : second ? c2_be : 2'b11;
  // the first word comes with the request; the next ones belong to the access under way
  wire [1:0] data_from = mp_wnext ? owner : sel;
  assign mp_wdata = (data_from == 2'd2) ? c2_wdata : c1_wdata;

  assign c0_rdy = (sel == 2'd0) && mp_rdy;
  assign c1_rdy = first && mp_rdy;
  assign c2_rdy = second && mp_rdy;
  assign c0_rvalid = mp_rvalid && (owner == 2'd0);
  assign c1_rvalid = mp_rvalid && (owner == 2'd1);
  assign c2_rvalid = mp_rvalid && (owner == 2'd2);
  assign c1_wnext = mp_wnext && (owner == 2'd1);
  assign c2_wnext = mp_wnext && (owner == 2'd2);

  always @(posedge clk) begin
    if (rst) begin
      sel <= 2'd0; owner <= 2'd0;
    end else begin
      sel <= (only_cpu || c0_req) ? 2'd0 : c1_req ? 2'd1 : c2_req ? 2'd2 : 2'd0;
      if (mp_req && mp_rdy) owner <= sel;
    end
  end
endmodule
