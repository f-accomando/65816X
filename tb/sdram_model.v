// sdram_model.v - simulation only: a single data rate SDRAM of 16 bits, written by the project from
// the rules of docs/design/memory.md (step S2 of phase F4). It checks each command and its timing,
// the start sequence, and the refresh of each row, and it keeps the data.
// Each broken rule adds 1 to "errors" and sets "code" (the E_ values below).
// Limits: 4 banks of 8192 rows; burst length 1 only; cke stays high. The times are parameters in
// nanoseconds. Data of a read is valid from TAC after the clock edge CL - 1 clocks after the READ,
// until TOH after the next edge.
`timescale 1ns/1ps
module sdram_model #(
  parameter COL_BITS = 9,            // 9: 32 MB; 10: 64 MB
  parameter PAGES = 2048,            // rows with data that the model can hold at the same time
  parameter T_START = 100000.0,      // only NOP for this time after the start
  parameter TRCD = 20.0,             // ACTIVE to READ or WRITE
  parameter TRP = 20.0,              // PRECHARGE to ACTIVE or REFRESH
  parameter TRAS = 45.0,             // ACTIVE to PRECHARGE
  parameter TRC = 70.0,              // ACTIVE to ACTIVE of one bank
  parameter TRFC = 70.0,             // REFRESH to the next command
  parameter TWR_CLOCKS = 2,          // clocks from a write to its auto precharge
  parameter TAC = 7.0,
  parameter TOH = 2.5,
  parameter TREF = 64000000.0        // each row needs a refresh in this time
) (
  input clk,
  input cke,
  input cs_n,
  input ras_n,
  input cas_n,
  input we_n,
  input [1:0] ba,
  input [12:0] a,
  input [1:0] dqm,
  inout [15:0] dq
);
  localparam E_NONE = 0, E_START = 1, E_NOT_READY = 2, E_OPEN = 3, E_CLOSED = 4, E_TRCD = 5, E_TRP = 6,
             E_TRAS = 7, E_TRC = 8, E_TRFC = 9, E_BUSY_BANK = 10, E_MODE = 11, E_DATA = 12,
             E_REFRESH = 13, E_CKE = 14, E_TMRD = 15, E_PAGES = 16, E_UNKNOWN = 17;
  localparam WORDS = 1 << COL_BITS;
  localparam NEVER = -1000000000.0;

  integer errors = 0, code = E_NONE, refreshes = 0, reads = 0, writes = 0;
  real power;                        // time of the start
  integer start_step;                // 0 wait, 1 after PRECHARGE ALL, 2 + n after n refreshes
  reg ready;
  integer cas;
  integer refresh_row;
  integer since_mode;                // edges since LOAD MODE REGISTER
  real edge_at, period;              // the last clock edge and its distance to the one before
  real last_refresh [0:8191];        // time of the last refresh of each row
  reg open [0:3];
  integer open_row [0:3];
  real active_at [0:3];              // time of the last ACTIVE
  real idle_at [0:3];                // time from which the bank is precharged
  real refresh_end;

  // the data: a page of one row for each pair of bank and row that was written
  integer page_of [0:32767];
  integer pages_used;
  reg [15:0] store [0:PAGES * WORDS - 1];

  // reads on their way: [k] leaves k edges from now
  reg pipe_valid [0:3];
  reg [15:0] pipe_data [0:3];
  reg [1:0] mask_1;                  // dqm of the last edge
  reg [15:0] out_data;
  reg [1:0] out_on;
  assign dq[7:0] = out_on[0] ? out_data[7:0] : 8'bz;
  assign dq[15:8] = out_on[1] ? out_data[15:8] : 8'bz;

  integer i;

  // a new start: also the benches call it
  task power_on;
    begin
      errors = 0; code = E_NONE; refreshes = 0; reads = 0; writes = 0;
      power = $realtime;
      start_step = 0; ready = 1'b0; cas = 0; refresh_row = 0; since_mode = 100; refresh_end = NEVER;
      pages_used = 0;
      for (i = 0; i < 32768; i = i + 1) page_of[i] = -1;
      for (i = 0; i < 8192; i = i + 1) last_refresh[i] = $realtime;
      for (i = 0; i < 4; i = i + 1) begin
        open[i] = 1'b0; open_row[i] = 0; active_at[i] = NEVER; idle_at[i] = NEVER;
        pipe_valid[i] = 1'b0; pipe_data[i] = 16'd0;
      end
      mask_1 = 2'b00; out_data = 16'd0; out_on = 2'b00; edge_at = $realtime; period = 0.0;
    end
  endtask
  initial power_on;

  task fail;
    input integer what;
    begin
      errors = errors + 1;
      code = what;
      if (errors < 10 && !$test$plusargs("quiet"))
        $display("SDRAM rule %0d broken at %0t", what, $time);
    end
  endtask

  // the time since "from" is shorter than "need"
  function short_of;
    input real from;
    input real need;
    begin
      short_of = ($realtime - from) < (need - 0.001);
    end
  endfunction

  integer bank, column, page, key;
  reg [15:0] word;
  wire [3:0] command = {cs_n, ras_n, cas_n, we_n};

  task precharge;
    input integer b;
    input real begins;               // the time at which the precharge begins: TRP counts from it
    begin
      if (open[b]) begin
        open[b] = 1'b0;
        idle_at[b] = begins;
      end
    end
  endtask

  // an auto precharge begins "clocks" edges after its command, and not before TRAS
  function real later;
    input integer clocks;
    input real since;                // the ACTIVE of the bank
    begin
      later = $realtime + clocks * period;
      if (later < since + TRAS) later = since + TRAS;
    end
  endfunction

  task take_command;
    begin
      bank = ba;
      column = a[COL_BITS - 1:0];
      if (^command === 1'bx) fail(E_UNKNOWN);
      else if (!command[3] && command[2:0] != 3'b111) begin
        // a command other than NOP
        if (short_of(power, T_START)) fail(E_START);
        else if (short_of(refresh_end, TRFC)) fail(E_TRFC);
        else if (since_mode < 2) fail(E_TMRD);
        case (command[2:0])
          3'b011: begin              // ACTIVE
            if (!ready) fail(E_NOT_READY);
            if (open[bank]) fail(E_OPEN);
            if (short_of(idle_at[bank], TRP)) fail(E_TRP);
            if (short_of(active_at[bank], TRC)) fail(E_TRC);
            if ($realtime - last_refresh[a] > TREF) begin
              fail(E_REFRESH);
              last_refresh[a] = $realtime;
            end
            open[bank] = 1'b1;
            open_row[bank] = a;
            active_at[bank] = $realtime;
          end
          3'b101, 3'b100: begin      // READ, WRITE
            if (!ready) fail(E_NOT_READY);
            if (!open[bank]) fail(E_CLOSED);
            else begin
              if (short_of(active_at[bank], TRCD)) fail(E_TRCD);
              key = bank * 8192 + open_row[bank];
              page = page_of[key];
              if (command[0]) begin  // READ
                reads = reads + 1;
                word = (page < 0) ? 16'hxxxx : store[page * WORDS + column];
                pipe_valid[cas - 1] = 1'b1;
                pipe_data[cas - 1] = word;
                if (a[10]) precharge(bank, later(1, active_at[bank]));
              end else begin         // WRITE
                writes = writes + 1;
                if (page < 0) begin
                  if (pages_used == PAGES) fail(E_PAGES);
                  else begin
                    page = pages_used;
                    pages_used = pages_used + 1;
                    page_of[key] = page;
                    for (i = 0; i < WORDS; i = i + 1) store[page * WORDS + i] = 16'hxxxx;
                  end
                end
                if ((!dqm[0] && ^dq[7:0] === 1'bx) || (!dqm[1] && ^dq[15:8] === 1'bx)) fail(E_DATA);
                if (page >= 0) begin
                  if (!dqm[0]) store[page * WORDS + column][7:0] = dq[7:0];
                  if (!dqm[1]) store[page * WORDS + column][15:8] = dq[15:8];
                end
                if (a[10]) precharge(bank, later(TWR_CLOCKS, active_at[bank]));
              end
            end
          end
          3'b010: begin              // PRECHARGE, of all banks with a[10]
            for (i = 0; i < 4; i = i + 1)
              if (a[10] || bank == i) begin
                if (open[i] && short_of(active_at[i], TRAS)) fail(E_TRAS);
                precharge(i, $realtime);
              end
            if (start_step == 0 && a[10]) start_step = 1;
          end
          3'b001: begin              // AUTO REFRESH
            for (i = 0; i < 4; i = i + 1) begin
              if (open[i]) fail(E_BUSY_BANK);
              if (short_of(idle_at[i], TRP)) fail(E_TRP);
            end
            if (start_step == 0) fail(E_NOT_READY);
            else if (!ready) start_step = start_step + 1;
            last_refresh[refresh_row] = $realtime;
            refresh_row = (refresh_row + 1) % 8192;
            refreshes = refreshes + 1;
            refresh_end = $realtime;
          end
          3'b000: begin              // LOAD MODE REGISTER
            for (i = 0; i < 4; i = i + 1) if (open[i]) fail(E_BUSY_BANK);
            if (start_step < 3) fail(E_NOT_READY);       // PRECHARGE ALL and 2 refreshes first
            // burst length 1, CAS latency 2 or 3, no other mode
            if (a[2:0] != 3'b000 || (a[6:4] != 3'b010 && a[6:4] != 3'b011) || a[8:7] != 2'b00 || ba != 2'b00)
              fail(E_MODE);
            cas = (a[6:4] == 3'b011) ? 3 : 2;
            ready = 1'b1;
            since_mode = 0;
          end
          default: fail(E_UNKNOWN);  // BURST TERMINATE: not used with a burst of 1
        endcase
      end
    end
  endtask

  always @(posedge clk) begin
    period = $realtime - edge_at;
    edge_at = $realtime;
    if (cke !== 1'b1) fail(E_CKE);
    take_command;
    if (since_mode < 100) since_mode = since_mode + 1;
    // the data output: invalid TOH after this edge, valid TAC after it if a word leaves now
    if (pipe_valid[0]) begin
      if (out_on != 2'b00) out_data <= #(TOH) 16'hxxxx;
      out_on <= #(TAC) ~mask_1;
      out_data <= #(TAC) pipe_data[0];
    end else if (out_on != 2'b00) begin
      out_data <= #(TOH) 16'hxxxx;
      out_on <= #(TOH) 2'b00;
    end
    for (i = 0; i < 3; i = i + 1) begin
      pipe_valid[i] = pipe_valid[i + 1];
      pipe_data[i] = pipe_data[i + 1];
    end
    pipe_valid[3] = 1'b0;
    mask_1 = dqm;
  end

  // a word in the chip without a command, for the benches that load a program: the place of the word
  // as rtl/sdram_ctrl.v maps it
  task poke;
    input [24:0] place;
    input [15:0] value;
    integer k, p;
    begin
      k = ((place >> COL_BITS) & 3) * 8192 + ((place >> (COL_BITS + 2)) & 8191);
      if (page_of[k] < 0) begin
        if (pages_used == PAGES) fail(E_PAGES);
        else begin
          page_of[k] = pages_used;
          pages_used = pages_used + 1;
          for (p = 0; p < WORDS; p = p + 1) store[page_of[k] * WORDS + p] = 16'hxxxx;
        end
      end
      if (page_of[k] >= 0) store[page_of[k] * WORDS + (place & (WORDS - 1))] = value;
    end
  endtask

  // the rows that no refresh reached in time: a bench calls it at its end
  task check_refresh;
    begin
      for (i = 0; i < 8192; i = i + 1)
        if ($realtime - last_refresh[i] > TREF) fail(E_REFRESH);
    end
  endtask
endmodule
