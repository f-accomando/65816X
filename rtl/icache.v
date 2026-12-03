// icache.v - 2 KB (1024 x 16-bit words) direct-mapped instruction/ROM cache (phase F10).
// Plain Verilog-2001 (vsim.py compatible).
module icache (
  input clk,
  input rst,
  input inv,                  // invalidate all lines
  input [21:0] word_addr,     // 22-bit ROM word address (up to 8 MB)
  input rd,
  output hit,
  output [15:0] rdata,
  input fill_we,
  input [21:0] fill_addr,
  input [15:0] fill_wdata
);
  reg [15:0] data_mem [0:1023];
  reg [12:0] tag_mem  [0:1023]; // {valid, word_addr[21:10]}

  wire [9:0] idx = fill_we ? fill_addr[9:0] : word_addr[9:0];
  reg [15:0] data_q;
  reg [12:0] tag_q;
  reg [21:0] addr_q;
  reg rd_q;

  assign rdata = data_q;

  // Clear valid bits sequentially after reset/inv (1024 clocks) or via 1-bit valid array
  reg [1023:0] valid_bits;
  wire v_bit = valid_bits[word_addr[9:0]];
  reg v_q;

  assign hit = rd_q && v_q && (tag_q[11:0] == addr_q[21:10]);

  always @(posedge clk) begin
    if (fill_we) begin
      data_mem[fill_addr[9:0]] <= fill_wdata;
      tag_mem[fill_addr[9:0]]  <= {1'b1, fill_addr[21:10]};
    end
    data_q <= data_mem[idx];
    tag_q  <= tag_mem[idx];
    if (rst || inv) begin
      valid_bits <= 1024'd0;
      rd_q <= 1'b0;
      v_q <= 1'b0;
      addr_q <= 22'd0;
    end else begin
      if (fill_we) valid_bits[fill_addr[9:0]] <= 1'b1;
      rd_q <= rd;
      v_q <= v_bit;
      addr_q <= word_addr;
    end
  end
endmodule
