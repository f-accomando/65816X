// speed_monitor.vh - for a bench of the full system with the instance "dut" and the clock "clk".
// +speed=<file> writes a line for each processor cycle, for sim/snes_speed.py. A cycle starts in
// phase 0 with halt at 0. MEMSEL and the speed come from the writes of the processor to $420D and
// $5F01, as they are at the start of the cycle. The bench stops if a transfer uses the bus inside a
// cycle. Each line tells also if the cycle reads.
  integer speed_log = 0, speed_count = 0, speed_clocks = 0;
  reg speed_memsel = 1'b0, speed_fast = 1'b0, speed_enh = 1'b0;
  reg cycle_memsel = 1'b0, cycle_fast = 1'b0, cycle_enh = 1'b0;
  reg speed_read = 1'b0;
  reg [1023:0] speed_name;
  initial if ($value$plusargs("speed=%s", speed_name)) speed_log = $fopen(speed_name, "w");
  wire speed_transfer = dut.u_cpu.dma_active || dut.u_cpu.hd_own;
  // each memory refresh stands the processor still for 40 master clocks
  integer refresh_clocks = 0;
  always @(posedge clk) begin
    if (dut.u_cpu.rst !== 1'b0) refresh_clocks = 0;
    else if (dut.u_cpu.refresh) begin
      if (!dut.u_cpu.u_core.u_seq.ph && dut.mce) refresh_clocks = refresh_clocks + 1;
    end else if (refresh_clocks != 0) begin
      if (refresh_clocks != 40) begin
        $display("FAIL: a memory refresh of %0d master clocks", refresh_clocks);
        $fatal(1);
      end
      refresh_clocks = 0;
    end
  end
  always @(posedge clk) begin
    if (dut.u_cpu.rst !== 1'b0) begin
      speed_count = 0;
      speed_clocks = 0;
      speed_read = 1'b0;
      speed_memsel = 1'b0;
      speed_fast = 1'b0;
      speed_enh = 1'b0;
    end else begin
      if (speed_clocks == 0) begin
        cycle_memsel = speed_memsel;
        cycle_fast = speed_fast;
        cycle_enh = speed_enh;
      end
      if (dut.u_cpu.u_core.u_seq.ph && speed_transfer) begin
        $display("FAIL: a transfer while a processor cycle runs");
        $fatal(1);
      end
      if (dut.bus_wr && !speed_transfer && dut.bus_addr[22] == 1'b0 && dut.bus_addr[15:0] == 16'h420D)
        speed_memsel = dut.bus_wdata[0];
      if (dut.bus_wr && !speed_transfer && dut.bus_addr[22] == 1'b0 && dut.bus_addr[15:0] == 16'h5F01) begin
        speed_fast = (dut.bus_wdata == 8'd1) || (dut.bus_wdata == 8'd2);
        speed_enh = (dut.bus_wdata == 8'd2);
      end
      if (dut.u_cpu.u_core.u_seq.ph || !dut.u_cpu.halt) begin
        if (dut.mce) speed_count = speed_count + 1;
        speed_clocks = speed_clocks + 1;
        if (dut.u_cpu.c_rd) speed_read = 1'b1;
        if (dut.u_cpu.c_cyc_end) begin
          if (speed_log != 0)
            $fdisplay(speed_log, "%h %0d %0d %0d %0d %0d %0d %0d %0d %0d", dut.u_cpu.c_addr, dut.u_cpu.c_vda,
                      dut.u_cpu.c_vpa, cycle_memsel, cycle_fast, speed_count, speed_clocks, dut.mce,
                      speed_read, cycle_enh);
          speed_read = 1'b0;
          speed_count = 0;
          speed_clocks = 0;
        end
      end
    end
  end
