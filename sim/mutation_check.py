#!/usr/bin/env python3
"""mutation_check.py - verifica che il collaudo scopra davvero errori: introduce guasti
nell'RTL (in copie in build/mut) e controlla che un collaudo fallisca per ognuno.
Without an option: the test program of the system on tb_snes_plus, with Icarus Verilog.
Esce con errore se anche un solo guasto non viene rilevato o se un modello non si trova.
The faults run in parallel (run_tests.jobs(): SIM_JOBS, or one for each processor). Each fault of
each list has its own folder build/mut/<list>/<number>. The lines come out in the order
of the lists. --ppu runs one test of one fault at a time in each process (see ppu_schedule).
--ppu --shard <k>/<n> runs the part k of n, for the parallel jobs of the CI."""
import os, sys, collections, itertools, shutil, subprocess
from concurrent.futures import FIRST_COMPLETED, ProcessPoolExecutor, ThreadPoolExecutor, wait
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bench_rom, bench_run, boot_run, demo_check, dma_time, gen_boot_rom, hdma_run, ppu_regs_run, ppu_run, run_tests, snes_speed, video_run

# (modulo, testo originale, testo guasto, descrizione)
MUTANTS = [
    ('c816_alu', "c = w16 ? s16[16] : s8[8];", "c = 1'b0;", "carry ADC sempre 0"),
    ('s_cpu_5a22', "if (mem_valid || (rd_q && !mem_pending)) din_q <= bus_rdata;", "din_q <= bus_rdata;",
     "the read data of the processor follows the bus"),
    ('s_cpu_5a22', "dph == 2'd1) dbuf <= bus_rdata;", "dph == 2'd2) dbuf <= bus_rdata;",
     "the DMA takes its byte late"),
    ('s_cpu_5a22', "memsel <= bus_wdata[0];", "memsel <= bus_wdata[1];", "MEMSEL on bit 1"),
    ('s_cpu_5a22', "wr_q <= c_wr && !rst;", "wr_q <= !rst && (c_wr || (wr_q && cpu_busy));",
     "a write of the processor lasts the whole cycle"),
    ('ext_regs', "accelerated <= (wdata == 8'd1) || (wdata == 8'd2);",
     "accelerated <= (speed == 8'd1) || (speed == 8'd2);", "the speed comes from $5F02"),
    ('ext_regs', "accelerated <= (wdata == 8'd1) || (wdata == 8'd2);",
     "accelerated <= (wdata == 8'd1);", "the extended mode runs at the speed of the SNES"),
    ('c816_core', "(r_p[arg[2:0]] == arg[3])", "(r_p[arg[2:0]] != arg[3])", "salti condizionati invertiti"),
    ('c816_ext', "wire [31:0] prod = {16'h0000, mul_a} * {16'h0000, mul_b};", "wire [31:0] prod = {16'h0000, mul_a} + {16'h0000, mul_b};", "WDM MUL somma invece di moltiplicare"),
    ('s_cpu_5a22', "3'd1: boff = {7'd0, dpat[0]};", "3'd1: boff = 8'd0;", "DMA modo 1 senza alternanza dei registri B"),
    ('s_cpu_5a22', "if (rddiv[0]) rdmpy <= rdmpy + alu_shift[15:0];", "if (rddiv[1]) rdmpy <= rdmpy + alu_shift[15:0];", "moltiplicatore 5A22 errato"),
    ('s_cpu_5a22', "rddiv <= {rddiv[14:0], div_fits};", "rddiv <= {rddiv[14:0], 1'b0};", "divisore 5A22 errato"),
    ('c816_ext', "quo <= {quo[14:0], fits};", "quo <= {quo[14:0], 1'b0};", "divisore di WDM DIV errato"),
    ('c816_seq', "|| (hold == 2'd3) || ext_busy;", "|| (hold == 2'd3);", "WDM DIV non attende il divisore"),
    ('c816_ext', "wire [15:0] fix_x = (mul_signed && mul_b[15]) ? mul_a : 16'h0000;", "wire [15:0] fix_x = 16'h0000;", "MULS ignora il segno di X"),
    ('c816_ext', "wire [15:0] rem_s = (div_signed && a[15]) ? (16'h0000 - rem) : rem;", "wire [15:0] rem_s = rem;", "DIVS resto senza segno"),
    ('c816_ext', "a_out = quo_s; y_out = rem_s; f_v = div_over;", "a_out = quo_s; y_out = rem_s;", "DIVS senza V nel traboccamento"),
    ('c816_ext', "if (sub == 8'h09) acc <= {y, a};", "if (sub == 8'h09) acc <= {a, y};", "MACLD scambia le due meta'"),
    ('c816_ext', "if (sub[7:3] == 5'b00100) r[sub[2:0]] <= {y, a};", "if (sub[7:3] == 5'b00100) r[sub[2:0]] <= {a, y};", "WR0-WR7 scambia le due meta'"),
    ('c816_ext', "acc <= (vec_left == 3'd3) ? result : (acc + result);", "acc <= result;", "DOT3 non somma i prodotti"),
    ('c816_ext', "3'd5: r[4] <= acc - result;", "3'd5: r[4] <= acc + result;", "CROSS3 somma invece di sottrarre"),
    ('c816_ext', "{16'd0, prod, 16'd0};",
     "64'd0;", "MUL32 ignora i prodotti incrociati"),
    ('c816_ext', "quo32 <= {quo32[30:0], fits32};", "quo32 <= {quo32[30:0], 1'b0};",
     "DIV32 quoziente errato"),
    ('c816_ext', "if (sub == 8'h0E) r[2] <= r0 + r1;", "if (sub == 8'h0E) r[2] <= r0 - r1;",
     "ADD32 sottrae invece di sommare"),
    ('c816_ext', "if (sub == 8'h0F) r[2] <= r0 - r1;", "if (sub == 8'h0F) r[2] <= r0 + r1;",
     "SUB32 somma invece di sottrarre"),
    ('wram', "2'd0: port_addr <= port_addr + 17'd1;", "2'd0: ;", "porta WRAM: scrittura senza auto-incremento"),
    ('wram', "if (is_data && rd) port_addr <= port_addr + 17'd1;", "", "porta WRAM: lettura senza auto-incremento"),
    ('c816_core', "load_ret ? ({ah, al} + 16'd1)", "load_ret ? ({ah, al})", "RTS senza +1"),
    ('c816_core', "wire ext_on = ext_en && !r_e;", "wire ext_on = ext_en;", "WDM attivo anche in emulazione"),
    ('s_cpu_5a22', ".ext_en(ext_en), .nmi", ".ext_en(1'b1), .nmi", "WDM attivo anche in modalita' SNES"),
    ('c816_seq', "if ((t == 4'd1) && !imp) illegal <= 1'b1;", "if (t == 4'd1) illegal <= 1'b1;", "segnale di opcode non implementato sempre acceso"),
    ('ext_regs', "enhanced <= (wdata == 8'd2);", "enhanced <= (wdata != 8'd0);", "estensioni attive anche in modalita' accelerata"),
    ('cart_sram', "wire we = !rst && wr && hit;", "wire we = 1'b0;", "cartridge SRAM ignores writes"),
    ('cart_sram', "assign hit = is_lorom ? hit_lo : hit_hi;", "assign hit = 1'b0;", "cartridge SRAM never hits"),
    ('s_cpu_5a22', "d_wr = byte_end && !wram_conflict;", "d_wr = byte_end;", "DMA WRAM -> $2180 writes to WRAM"),
]

# Faults in the new core (rtl/cpu/): (module, original text, faulty text, description).
# They run with Icarus Verilog on the CPU test bench and our own vectors: option --cpu.
# The vectors check the registers, the memory, the cycle count, and each bus cycle.
CPU_MUTANTS = [
    ('c816_core', "wire [15:0] mem_w = {dh, dl};", "wire [15:0] mem_w = {dl, dh};",
     "a read-modify-write writes from the wrong latch"),
    ('c816_core', "5'd14: begin p_we = 1'b1; p_val = r_p | dl_by; end",
     "5'd14: begin p_we = 1'b1; p_val = r_p | (dl_by & 8'hF7); end", "SEP does not set the D flag"),
    ('c816_regs', "if (!s_open) s_n[15:8] = 8'h01;", "", "high byte of S not held at 01 in emulation mode"),
    ('c816_alu', "c = w16 ? s16[16] : s8[8];", "c = 1'b0;", "carry of ADC, SBC, CMP always 0"),
    ('c816_core', "load_ret ? ({ah, al} + 16'd1)", "load_ret ? ({ah, al})", "RTS and RTL without +1"),
    ('c816_regs', "x_n[15:8] = 8'h00;", "", "high byte of X kept with an 8-bit index"),
    ('c816_addr', "al[7] ? 8'hFF : 8'h00", "8'h00", "branch offset without sign"),
    ('c816_addr', "eff = {dbr, ah, al} + {8'h00, x};", "eff = {dbr, ah, al} + {16'h0000, x[7:0]};",
     "absolute,X ignores the high byte of X"),
    ('c816_core', ".xcarry(xcarry || !r_p[4])", ".xcarry(1'b1)", "absolute,X dummy cycle never skipped"),
    ('c816_core', "wire load_br = (pcop == 4'd4) || ((pcop == 4'd3) && commit);",
     "wire load_br = (pcop == 4'd4) || (pcop == 4'd3);", "taken branch loads PC one cycle early"),
    ('c816_seq', "((skip == 3'd3) && dlz)", "((skip == 3'd3) && 1'b0)",
     "direct page: extra cycle also when D is aligned"),
    ('c816_addr', "wire wrap = e && (d[7:0] == 8'h00);", "wire wrap = 1'b0;",
     "direct page does not stay in the page in emulation mode"),
    ('c816_addr', "wire [23:0] eff1 = bank0 ? {8'h00, eff_low1} : eff_next;", "wire [23:0] eff1 = eff_next;",
     "second byte of direct page data leaves bank 0"),
    ('c816_addr', "4'd4: eff = {dbr, ah, al} + {8'h00, y};", "4'd4: eff = {dbr, ah, al} + {8'h00, x};",
     "absolute,Y uses X"),
    ('c816_addr', "5'd15: addr = {8'h00, lp2};", "5'd15: addr = {8'h00, dp0_next};",
     "long pointer reads the wrong bank byte"),
    ('c816_addr', "5'd17: addr = {8'h00, sr1};", "5'd17: addr = {8'h00, sr0};",
     "(sr,S),Y reads the wrong pointer byte"),
    ('c816_alu', "4'd13: begin r = w16 ? {ci, a[15:1]} : {8'd0, ci, a[7:1]};",
     "4'd13: begin r = w16 ? {1'b0, a[15:1]} : {9'd0, a[7:1]};", "ROR ignores the carry"),
    ('c816_alu', "test = ((op == 4'd14) || (op == 4'd15)) ? (a & b) : r;", "test = r;",
     "TSB and TRB set Z from the result"),
    ('c816_seq', "((bus == 3'd6) && e);", "((bus == 3'd6) && 1'b0);",
     "emulation mode: no write in the modify cycle"),
    ('c816_regs', "if (!s_open) s_n[15:8] = 8'h01;", "s_n[15:8] = 8'h01;",
     "wide stack instructions wrap in page 1"),
    ('c816_core', "wire load_back = (pcop == 4'd10) && (r_a != 16'd0);", "wire load_back = 1'b0;",
     "block move does not repeat"),
    ('c816_core', "wire f_v = is_wdm ? ext_f_v : is_bit ? bit_v : alu_v;",
     "wire f_v = is_wdm ? ext_f_v : alu_v;", "BIT does not take V from memory"),
    ('c816_addr', "5'd23: addr = {pbr, absx};", "5'd23: addr = {8'h00, absx};",
     "(abs,X) jump table read from bank 0"),
    ('c816_alu', "wire k0 = sub ? q0[4] : (q0[4] | (q0[3] & (q0[2] | q0[1])));", "wire k0 = q0[4];", "decimal ADC without digit adjust"),
    ('c816_alu', "v = (sa == sb) && (sa != vsign);",
     "v = (sa == sb) && (sa != (w16 ? r[15] : r[7]));", "decimal V taken after the last correction"),
    ('c816_core', "take_irq <= irq && !irq_mask && !is_int_seq;", "take_irq <= irq && !is_int_seq;",
     "IRQ ignores the I flag"),
    ('c816_core', "take_irq <= irq && !irq_mask && !is_int_seq;", "take_irq <= irq && !irq_mask;",
     "a second IRQ is taken before the handler runs"),
    ('c816_core', "wire [7:0] pbr_next = (pcop == 4'd11) ? 8'h00 : ba_by;", "wire [7:0] pbr_next = ba_by;",
     "interrupt keeps the program bank"),
    ('c816_core', "4'd14: wbyte = (r_e && hw_int) ? (r_p & 8'hEF) : r_p;", "4'd14: wbyte = r_p;",
     "emulation IRQ pushes the B flag"),
    ('c816_core', "else if (cyc_end && fetch_int && take_nmi) nmi_pend <= 1'b0;", "",
     "NMI stays pending after it is taken"),
    ('c816_core', "wire wake = nmi_pend || irq;", "wire wake = nmi_pend;", "WAI does not end on IRQ"),
    ('c816_seq', "|| (hold == 2'd3)", "|| 1'b0", "STP does not stop"),
    ('s_cpu_5a22', ".nmi(nmi_flag && nmitimen[7])", ".nmi(1'b0)", "the vertical blank does not reach the NMI"),
]
CPU_CASES = 20   # vectors for each opcode and mode


# Faults in the PPU (rtl/ppu/): (module, original text, faulty text, description).
# They run with Icarus Verilog on the benches of the PPU: option --ppu.
PPU_MUTANTS = [
    ('ppu_timing', "wire long_dot = ((hdot == 9'd323) || (hdot == 9'd327)) && !short_line;",
     "wire long_dot = 1'b0;", "no long dots"),
    ('ppu_timing', "!pal && !interlace && field && (vcnt == 9'd240)", "!pal && !interlace && (vcnt == 9'd240)",
     "short line in every frame"),
    ('ppu_timing', "wire extra = interlace && !field;", "wire extra = (interlace || pal) && !field;",
     "PAL with 313 lines without interlace"),
    ('ppu_timing', "overscan ? 9'd240 : 9'd225", "overscan ? 9'd240 : 9'd224", "vertical blank at line 224"),
    ('ppu_timing', "pal && interlace && field && (vcnt == 9'd311)", "1'b0", "no long line in PAL with interlace"),
    ('ppu_timing', "(hdot >= 9'd274)", "(hdot >= 9'd256)", "horizontal blank starts at dot 256"),
    ('ppu_math', "bright <= s_inidisp[3:0];", "bright <= s_inidisp[3:0] + 4'd1;", "brightness off by one"),
    ('ppu_math', "wire blank = s_inidisp[7];", "wire blank = 1'b0;", "forced blank ignored"),
    ('ppu_prio', "default: index = 8'd0;", "default: index = 8'd1;", "backdrop taken from CGRAM word 1"),
    ('ppu_cgram', "cgadd <= wdata;\n      half <= 1'b0;", "cgadd <= wdata;", "$2121 keeps the half word"),
    ('ppu_cgram', "else cgadd <= cgadd + 8'd1;", "else cgadd <= cgadd;", "CGRAM address does not advance"),
    ('ppu_cgram', "wire commit = wr_data && half && !rst;", "wire commit = wr_data && !rst;",
     "CGRAM written without the byte latch"),
    ('ppu_regs', ".load(load_q || (r_vstep && blank))", ".load(r_vstep && blank)", "no VRAM prefetch"),
    ('ppu_regs', ".load(load_q || (r_vstep && blank))", ".load((w_vaddr || r_vstep) && blank)",
     "the prefetch after $2116 takes the old address"),
    ('ppu_regs', "2'd1: vaddr = {vmadd[14:8], vmadd[4:0], vmadd[7:5]};",
     "2'd1: vaddr = {vmadd[14:8], vmadd[5:0], vmadd[7:6]};", "wrong VRAM remap in mode 1"),
    ('ppu_regs', ".we_l(w_vlow && blank)", ".we_l(w_vlow)", "VRAM write accepted in the active display"),
    ('ppu_regs', "            ophct_byte <= 1'b0;\n            opvct_byte <= 1'b0;\n", "",
     "$213F keeps the counter flip-flops"),
    ('ppu_regs', "if (oam_restart) oam_addr", "if (1'b0) oam_addr", "no OAM reload at the vertical blank"),
    ('ppu_regs', "bg1hofs <= {wdata[1:0], bgofs_latch[7:3], bghofs_latch[2:0]};",
     "bg1hofs <= {wdata[1:0], bgofs_latch};", "horizontal scroll without its own latch"),
    ('ppu_regs', "wire [23:0] product = uprod - fix_a - fix_b;", "wire [23:0] product = uprod;",
     "product without the signs"),
    ('ppu_oam', "if (we_high) high[addr[4:0]] <= wdata[7:0];", "if (we_high) high[addr[4:0]] <= wdata[15:8];",
     "wrong byte in the high sprite table"),
    ('ppu_math', "(hdot >= 9'd22) && (hdot <= 9'd277)", "(hdot >= 9'd23) && (hdot <= 9'd278)",
     "picture one dot late"),
    ('ppu_bgpix', "mirror ? sum[2:0] : (3'd7 - sum[2:0])", "(3'd7 - sum[2:0])", "horizontal mirror ignored"),
    ('ppu_bgfetch', "wire [2:0] row = mirror_y ? (3'd7 - py[2:0]) : py[2:0];", "wire [2:0] row = py[2:0];",
     "vertical mirror ignored"),
    ('ppu_bgfetch', "wire right = m_sc[0] && tx[5];", "wire right = 1'b0;", "64-wide map wraps at 32"),
    ('ppu_prio', "if (mode == 3'd1 && bg3_front && hi[2]) begin bg = 3'd3; place = 4'd0; end\n    else if", "if",
     "layer 3 priority bit of mode 1 ignored"),
    ('ppu_bgfetch', "{9'd0, sub_x} + {5'd0, sub_y, 4'd0}", "{9'd0, sub_x} + {8'd0, sub_y, 1'b0}",
     "16 x 16 tile: wrong tile below"),
    ('ppu_prio', "{3'b001, pal2, num2[1:0]}", "{3'b000, pal2, num2[1:0]}", "mode 0: layer 2 without its colour offset"),
    ('ppu_bgpix', "assign opaque_main = (number_main != 8'd0);", "assign opaque_main = 1'b1;", "colour 0 is not transparent"),
    ('ppu_top', ".enable(sub_on)", ".enable(main_on)", "sub screen uses the main screen enables"),
    ('ppu_bgpix', "wire [68:0] column = sum[3] ? then_ : now;", "wire [68:0] column = now;", "fine scroll stays in one tile"),
    ('ppu_bgfetch', "wire across = may_offset && valid_a &&", "wire across = may_offset &&",
     "offset per tile ignores the valid bit"),
    ('ppu_bgfetch', "offsets && (column != 6'd0) && !layer[1];", "offsets && !layer[1];",
     "offset per tile also in the first column"),
    ('ppu_bgfetch', "!((mode == 3'd4) && offset_a[15]);", "1'b1;", "mode 4 ignores bit 15 of the offset"),
    ('ppu_bgfetch', "((phase == 3'd0) ? 10'd0 : 10'd8)", "10'd0", "vertical offset read from the first row"),
    ('ppu_prio', "{num1[7:6], pal1[2], 2'b00, num1[5:3], pal1[1], 1'b0, num1[2:0], pal1[0], 1'b0}",
     "{num1[7:6], pal1[0], 2'b00, num1[5:3], pal1[1], 1'b0, num1[2:0], pal1[2], 1'b0}",
     "direct colour: wrong palette bits"),
    ('ppu_bgpix', "wire [7:0] live_main = hires ? odd_number : plain;", "wire [7:0] live_main = hires ? even_number : plain;",
     "512 modes: main screen takes the even pixel"),
    ('ppu_bgfetch', "{9'd0, second};", "10'd0;", "512 modes: the second tile repeats the first"),
    ('ppu_math', "(s_hires ? left_pixel : right_pixel)", "right_pixel", "512 modes: left pixel from the main screen"),
    ('ppu_bgpix', "{p7[which], p6[which], p5[which], p4[which], p3[which], p2[which], p1[which], p0[which]}",
     "{p3[which], p2[which], p1[which], p0[which], p7[which], p6[which], p5[which], p4[which]}", "8-bit tiles: plane pairs swapped"),
    ('ppu_obj', "wire keep = found && (count != 6'd32);", "wire keep = found && (count != 6'd33);",
     "33 sprites on a line"),
    ('ppu_obj', "budget <= 6'd34;", "budget <= 6'd35;", "35 tile lines on a line"),
    ('ppu_obj', "+ hdot[7:1];", "- hdot[7:1];", "sprite order reversed"),
    ('ppu_regs', "assign first_sprite = oam_prio ? oam_reload[7:1] : 7'd0;", "assign first_sprite = 7'd0;",
     "priority rotation ignored"),
    ('ppu_obj', "(wc_q == 2'd1) ? 6'd15", "(wc_q == 2'd1) ? 6'd31",
     "vertical mirror wrong on sprites 16 pixels wide"),
    ('ppu_obj', "(x9 <= 9'd256) ||", "(x9 < 9'd256) ||", "a sprite at X = -256 does not count"),
    ('ppu_obj', "{1'b0, obsel[4:3]} + 3'd1;", "3'd1;", "gap between the two tile tables ignored"),
    ('ppu_obj', "wire [3:0] tile_high = c_tile[7:4] + {1'b0, c_row[5:3]};",
     "wire [3:0] tile_high = c_tile[7:4] + {1'b0, c_row[5:3]} + {3'd0, tile_low < c_tile[3:0]};",
     "a tile column of a sprite carries into the row"),
    ('ppu_obj', "c_hflip ? (last_column - column) : column", "column",
     "horizontal mirror keeps the order of the tiles"),
    ('ppu_obj', "(slivers_new > 9'd34)", "(slivers_new > 9'd33)", "time flag at 34 tile lines"),
    ('ppu_obj', "if (found && (count == 6'd32)) range_over <= 1'b1;",
     "if (found && (count == 6'd32)) range_over <= 1'b0;", "no range flag"),
    ('ppu_obj', "if ((vcnt == 9'd0) && !black) begin", "if (1'b0) begin", "sprite flags never cleared"),
    ('ppu_obj', "wire clear_even = clear && !x_now[0];", "wire clear_even = 1'b0;",
     "even pixels of the line buffer not cleared"),
    ('ppu_prio', "(sprite[8:7] == 2'd2) ? 4'd4", "(sprite[8:7] == 2'd2) ? 4'd6",
     "sprite priority 2 too far back"),
    ('ppu_prio', "{1'b1, sprite[6:4], sprite[3:0]}", "{1'b0, sprite[6:4], sprite[3:0]}",
     "sprite colours from the first half of the colour memory"),
    ('ppu_obj', "wire a_go = a_stage && !oam_write;", "wire a_go = a_stage;",
     "sprite choice reads during a write"),
    ('ppu_obj', "wire hold = vram_write && !phase[1];", "wire hold = 1'b0;", "tile fetch reads during a write"),
    ('ppu_obj', "eval_line && !black && (count != 6'd0)", "eval_line && (count != 6'd0)",
     "black screen ignored by the tile fetch"),
    ('ppu_winsel', "!(v1 ^ v2)", "(v1 ^ v2)", "window logic XNOR works as XOR"),
    ('ppu_winsel', "wire v1 = in1 ^ sel[0];", "wire v1 = in1;", "inversion of window 1 ignored"),
    ('ppu_winsel', "(sel[1] && sel[3]) ? both :", "(sel[1] || sel[3]) ? both :",
     "window logic used with one window"),
    ('ppu_win', "(x <= wh1)", "(x < wh1)", "window 1 without its right edge"),
    ('ppu_win', "wire in2 = (x >= wh2) && (x <= wh3);",
     "wire in2 = (wh2 <= wh3) ? ((x >= wh2) && (x <= wh3)) : ((x >= wh2) || (x <= wh3));",
     "an empty window 2 holds pixels"),
    ('ppu_top', "(tsw[4:0] & in_win[4:0])", "(tmw[4:0] & in_win[4:0])", "$212F ignored on the sub screen"),
    ('ppu_math', "wire half = s_cgadsub[6] && !clip && !(s_cgwsel[1] && sub_empty);",
     "wire half = s_cgadsub[6] && !clip;", "half with an empty sub screen"),
    ('ppu_math', "wire half = s_cgadsub[6] && !clip && !(s_cgwsel[1] && sub_empty);",
     "wire half = s_cgadsub[6] && !(s_cgwsel[1] && sub_empty);", "half on a clipped pixel"),
    ('ppu_math', "wire clip = (s_cgwsel[7] && s_window) || (s_cgwsel[6] && !s_window);",
     "wire clip = (s_cgwsel[6] && s_window) || (s_cgwsel[7] && !s_window);", "clip codes swapped"),
    ('ppu_math', "wire acts = layer_on && !prevent;", "wire acts = layer_on;", "math never prevented"),
    ('ppu_math', "(s_cgadsub[4] && s_obj_high)", "s_cgadsub[4]", "math on the sprite groups 0 to 3"),
    ('ppu_math', "(s_main == 3'd0) ? s_cgadsub[5]", "(s_main == 3'd0) ? 1'b0", "no math on the backdrop"),
    ('ppu_math', "wire [14:0] under = sub_empty ? s_fixed : sub_colour;", "wire [14:0] under = sub_colour;",
     "an empty sub screen shows colour 0"),
    ('ppu_math', "wire left_acts = prev_acts && !at_edge;", "wire left_acts = 1'b0;",
     "no math on the left pixel of the 512 modes"),
    ('ppu_math', "wire [14:0] left_operand = s_cgwsel[1] ? prev_main : s_fixed;",
     "wire [14:0] left_operand = s_cgwsel[1] ? base : s_fixed;", "the left pixel adds the wrong main pixel"),
    ('ppu_math', "prev_main <= main_colour;", "prev_main <= base;", "the left pixel adds the clipped main pixel"),
    ('ppu_math', "(prev_clip && !at_edge) ? 15'd0 : sub_colour;", "(prev_clip && !at_edge) ? 15'd0 : under;",
     "an empty left pixel shows the fixed colour"),
    ('ppu_blend', "(add_g[5] ? 5'd31 : add_g[4:0])", "add_g[4:0]", "a sum of green wraps"),
    ('ppu_blend', "wire [4:0] low_r = sub_r[5] ? 5'd0 : sub_r[4:0];", "wire [4:0] low_r = sub_r[4:0];",
     "a difference of red wraps"),
    ('ppu_regs', "assign fixed_colour = {col_b, col_g, col_r};", "assign fixed_colour = {col_r, col_g, col_b};",
     "red and blue of the fixed colour swapped"),
    ('ppu_mosaic', "((vcnt <= 9'd1) || (voffset >= size))", "(voffset >= size)",
     "the blocks do not start again in a new frame"),
    ('ppu_mosaic', "if (rst || restart) voffset", "if (rst) voffset", "a change of $2106 starts no new blocks"),
    ('ppu_mosaic', "(hdot == 9'd22) || ", "", "the blocks do not start at the left edge"),
    ('ppu_regs', "(new_size || first_layer)", "1'b1", "the same value of $2106 starts new blocks"),
    ('ppu_regs', "wire new_size = wdata[7:4] != mosaic[7:4];", "wire new_size = wdata != mosaic;",
     "a change of the layer bits starts new blocks"),
    ('ppu_regs', "(new_size || first_layer)", "new_size", "the first layer starts no new blocks of the mosaic"),
    ('ppu_bgfetch', "(blocks ? {5'd0, mosaic_line} : 9'd0)", "9'd0", "the blocks are one line high"),
    ('ppu_bgpix', "wire hold = mosaic && !take;", "wire hold = 1'b0;", "the blocks are one pixel wide"),
    ('ppu_bgpix', "{sum[2:0], !mosaic};", "{sum[2:0], 1'b1};", "a block of a 512 mode shows the right pixel"),
    ('ppu_bgpix', "assign priority_bit = hold ? held[11] : column_attr[3];",
     "assign priority_bit = column_attr[3];", "the priority changes inside a block"),
    ('ppu_bgpix', "assign palette = hold ? held[10:8] : column_attr[2:0];",
     "assign palette = column_attr[2:0];", "the palette changes inside a block"),
    ('ppu_top', ".size(mosaic[7:4])", ".size(mosaic[3:0])", "the size comes from the layer bits"),
    ('ppu_top', ".mosaic(mosaic[1])", ".mosaic(mosaic[0])", "background 2 takes the mosaic bit of background 1"),
    ('ppu_m7', "{diff_x[13], diff_x[13], diff_x[9:0]}", "{2'b00, diff_x[9:0]}", "mode 7: the scroll across has no sign"),
    ('ppu_m7', "{diff_y[13], diff_y[13], diff_y[9:0]}", "diff_y[11:0]", "mode 7: the scroll down is not cut"),
    ('ppu_m7', "{product[27:6], 6'd0}", "product", "mode 7: the low bits of a product stay"),
    ('ppu_m7', "wire [27:0] fix_b = mul_b[11] ?", "wire [27:0] fix_b = 1'b0 ?", "mode 7: a negative operand gives a wrong product"),
    ('ppu_m7', "wire flip_x = m7sel[0];", "wire flip_x = 1'b0;", "mode 7: no mirror left-right"),
    ('ppu_m7', "{8{flip_y}}", "8'd0", "mode 7: no mirror up-down"),
    ('ppu_m7', "wire tile_zero = outside && (m7sel[7:6] == 2'd3);", "wire tile_zero = 1'b0;",
     "mode 7: no tile 0 outside the field"),
    ('ppu_m7', "wire hidden = outside && (m7sel[7:6] == 2'd2);", "wire hidden = 1'b0;",
     "mode 7: the field repeats where it must be empty"),
    ('ppu_m7', "(pos_x[27:18] != 10'd0) || (pos_y[27:18] != 10'd0)", "(pos_x[27:18] != 10'd0)",
     "mode 7: outside is tested across only"),
    ('ppu_top', "wire [7:0] m7_two = (mosaic[1] && !m7_take)", "wire [7:0] m7_two = (mosaic[0] && !m7_take)",
     "mode 7: layer 2 takes the mosaic bit of layer 1 across"),
    ('ppu_top', "{2'b00, m7_two[7], 1'b0}", "4'b0000", "mode 7: the priority bit of layer 2 is ignored"),
    ('ppu_top', "{1'b0, m7_two[6:0]} : m2;", "m7_two : m2;", "mode 7: bit 7 is part of the colour of layer 2"),
    ('ppu_top', "wire extbg = mode7 && setini[6];", "wire extbg = mode7;", "mode 7: layer 2 without $2133 bit 6"),
    ('ppu_prio', "(mode == 3'd4) || (mode == 3'd7);", "(mode == 3'd4);", "mode 7: no direct colour, 4-bit numbers"),
    ('ppu_bgfetch', "{line, field && !blocks}", "{line, 1'b0}", "interlace: both fields show the even rows"),
    ('ppu_bgfetch', "{line, field && !blocks}", "{line, field}", "interlace: a mosaic block shows the row of the field"),
    ('ppu_bgfetch', "wire double_down = hires && interlace;", "wire double_down = interlace;",
     "interlace: the rows double in all modes"),
    ('ppu_obj', "(half_line ? {1'b0, height[7:1]} : height)", "height", "sprite interlace: sprites stay as high"),
    ('ppu_obj', "{row_q[4:0], field_now}", "{row_q[4:0], 1'b0}", "sprite interlace: both fields show the even rows"),
    ('ppu_obj', "? !field : field;", "? field : field;", "sprite interlace: the first sprite takes the old field"),
    ('ppu_top', "wire overscan = setini[2];", "wire overscan = 1'b0;", "$2133 gives no overscan"),
    ('ppu_top', ".hires(hires || pseudo_hires)", ".hires(hires)", "no pseudo high resolution"),
    ('ppu_regs', "if (!rst && gate_q && !hv_gate)", "if (!rst && !gate_q && hv_gate)",
     "the counters latch when the pin goes up"),
    ('ppu_regs', "gate_q <= !rst && hv_gate;", "gate_q <= 1'b0;", "the latch pin latches nothing"),
]
PPU_BENCHES = ['tb_ppu_timing']

# For a fault in a module, the scenes that probably find it, the most probable first. An entry is a
# family (the name of a scene before the first "_") or the name of one scene. The runner starts with
# these scenes (scene_order). It still runs all the other scenes for a fault that they miss. A module
# that is not here has no preference. When you add a module or a family of scenes, add it here.
PPU_BACKGROUNDS = ('m0', 'm1', 'm2', 'm3', 'm4', 'm5', 'm6', 'mx', 'bg', 'bg5', 'mos')
PPU_WINDOWS = ('win', 'cw', 'math')
PPU_SPRITES = ('obj_basic', 'backdrop_bright', 'obj_limit32', 'obj_limit34', 'obj_midwrite',
               'obj', 'backdrop')           # the limits and the writes before the eight sizes
PPU_FIRST_SCENES = {
    'ppu_bgfetch': PPU_BACKGROUNDS,
    'ppu_bgpix': ('mos',) + PPU_BACKGROUNDS,
    'ppu_mosaic': ('mos',),
    'ppu_m7': ('m7',),
    'ppu_prio': ('obj_prio', 'backdrop_bright', 'm7') + PPU_BACKGROUNDS + ('obj', 'backdrop'),
    'ppu_obj': PPU_SPRITES,
    'ppu_oam': PPU_SPRITES,
    'ppu_win': PPU_WINDOWS,
    'ppu_winsel': PPU_WINDOWS,
    'ppu_blend': ('math', 'cw', 'win'),
    'ppu_math': ('math', 'cw', 'backdrop', 'm5', 'm6'),
}

# Words of the text of a fault, and the families that find such a fault: they come before the
# families of its module. A function of a later step often changes an old module, for example
# ppu_top: its scenes then come first.
PPU_SCREEN = ('il', 'objil', 'pseudo', 'ov')
PPU_FIRST_BY_TEXT = (
    ('mode 7', ('m7',)),
    ('block', ('mos',)),
    ('mosaic', ('mos',)),
    ('interlace', PPU_SCREEN),
    ('pseudo', PPU_SCREEN),
    ('$2133', PPU_SCREEN),
)


def first_scenes(module, text):
    """The first families and scenes of a fault: from the words of its text, then from its module."""
    wanted = []
    for word, families in PPU_FIRST_BY_TEXT:
        if word in text:
            wanted += [family for family in families if family not in wanted]
    return tuple(wanted) + tuple(entry for entry in PPU_FIRST_SCENES.get(module, ()) if entry not in wanted)

# faults that the demo ROM on the full system must find (make demo-mutation, needs iverilog)
DEMO_MUTANTS = [
    ('cart_map', "{1'b0, addr[22:16], addr[14:0]}", "{8'd0, addr[14:0]}",
     "the second ROM bank is not reached"),
    ('s_cpu_5a22', "wire [23:0] a_addr = {d_ab[ech], d_ah[ech], d_al[ech]};",
     "wire [23:0] a_addr = {8'h00, d_ah[ech], d_al[ech]};", "the DMA ignores the source bank"),
    ('s_cpu_5a22', "if (mem_ready) dph <= 2'd2;", "dph <= 2'd2;",
     "the DMA takes its byte before the memory answers"),
]


def in_parallel(pool_class, work, items):
    """work(item) for each item, run_tests.jobs() at a time; the results in the order of the items."""
    pool = pool_class(max_workers=run_tests.jobs())
    try:
        yield from pool.map(work, items)
    finally:
        pool.shutdown(cancel_futures=True)      # after an error, do not start the other items


def fault_files(sources, mutant, folder):
    """Write the module with the fault in folder. Return (the new list of sources, folder)."""
    module, old, new, text = mutant
    paths = [p for p in sources if run_tests.module_name(p) == module]
    source = open(paths[0]).read() if paths else ''
    if old not in source:
        raise SystemExit("pattern not found for the fault: " + text)
    os.makedirs(folder, exist_ok=True)
    copy = os.path.join(folder, module + '.v')
    with open(copy, 'w') as f:
        f.write(source.replace(old, new, 1))
    return [copy if p == paths[0] else p for p in sources], folder


def ppu_bench_passes(files, bench, work):
    root = run_tests.ROOT
    os.makedirs(work, exist_ok=True)
    vvp = os.path.join(work, bench + '.vvp')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', bench, '-o', vvp]
                   + files + [os.path.join(root, 'tb', bench + '.v')], check=True)
    # A bench that passes the time limit counts as a failure, so it can hide a fault that no test
    # finds. Keep the limit far above the time of a good run: some minutes alone, and about
    # 20 minutes when other programs also keep all the processors busy.
    try:
        done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp], stdout=subprocess.DEVNULL,
                              timeout=3600, cwd=root)
    except subprocess.TimeoutExpired:
        return False
    return done.returncode == 0


def ppu_registers_pass(files, work):
    return not ppu_regs_run.run(files, quiet=True, work=os.path.join(work, 'regs'))


def in_turn(paths):
    """One scene of each family in turn. A family is the name before the first "_", for example one
    video mode. The families keep the order in which they appear in paths."""
    families = {}
    for path in paths:
        families.setdefault(os.path.basename(path).split('_')[0], []).append(path)
    return [path for turn in itertools.zip_longest(*families.values()) for path in turn if path]


def scene_order(paths, module=None, text=''):
    """The order of the scenes for a fault of `module` with this text. The directed scenes come
    before the random ones. In each of these two groups, the scenes of first_scenes(module, text) come first. Each part
    takes one scene of each family in turn, so a fault that only one mode shows is found early. The
    result holds each scene of paths once: the order changes only the time to find a fault."""
    wanted = first_scenes(module, text)

    def place(path):
        """The index in `wanted` of the scene or of its family; len(wanted) if it is not there."""
        name = os.path.basename(path)[:-len('.scn')]
        for n, entry in enumerate(wanted):
            if entry in (name, name.split('_')[0]):
                return n
        return len(wanted)

    groups = [[], [], [], []]       # directed: wanted, others; then random: wanted, others
    for path in sorted(paths, key=place):                  # stable: the others keep their order
        random = 'random' in os.path.basename(path)
        groups[2 * random + (place(path) == len(wanted))].append(path)
    return [path for group in groups for path in in_turn(group)]


def ppu_tests(files, work, scene_files, module=None, text=''):
    """All the tests of the PPU on these sources, one tuple for each. For sources with a fault in
    `module`, the tests that probably find it come first. Without a module (no fault), the long
    bench comes first."""
    jobs = ppu_run.scene_jobs(files, os.path.join(work, 'ppu'),
                              scenes=scene_order(scene_files, module, text),
                              all_patterns=False)
    scenes = [('scene', job) for job in jobs]
    registers = [('registers', files, work)]
    benches = [('bench', files, bench, work) for bench in PPU_BENCHES]
    if module in (None, 'ppu_timing'):
        return benches + registers + scenes
    if module in ('ppu_regs', 'ppu_cgram', 'ppu_vram', 'ppu_oam'):
        return registers + scenes + benches
    return scenes + registers + benches


def ppu_test(test):
    """Run one test of ppu_tests; True if it passes."""
    if test[0] == 'bench':
        return ppu_bench_passes(*test[1:])
    if test[0] == 'registers':
        return ppu_registers_pass(*test[1:])
    return not ppu_run.one_scene(test[1])[3]       # the list of problems of the scene


def test_name(test):
    if test[0] == 'bench':
        return test[2]
    if test[0] == 'registers':
        return 'register accesses'
    return os.path.basename(test[1][0])[:-len('.scn')]


class Fault:
    """One fault of the PPU: the tests that are left, and the result."""
    def __init__(self, text, work, tests):
        self.text, self.work = text, work
        self.tests = collections.deque(tests)
        self.running = 0
        self.found_by = None                       # the name of a test that fails

    def finished(self):
        return self.found_by is not None or not (self.tests or self.running)

    def drop_dumps(self):
        """Remove the large files of the scenes. Call it only when no test of this fault runs."""
        for name in ('ppu', 'regs'):
            shutil.rmtree(os.path.join(self.work, name), ignore_errors=True)


def ppu_schedule(pool, workers, clean, faults):
    """Run the tests, `workers` at a time. First the tests without a fault (`clean`). Then each free
    process takes the next test of the unfinished fault that has the fewest tests in progress: the
    faults advance side by side, and the last ones get all the processes. A fault is found when one
    of its tests fails. It is missed when all its tests pass. Print one line for each fault, in the
    order of the list, and only after all the tests without a fault pass.
    Return the number of missed faults, or None if a test fails without a fault."""
    clean = collections.deque(clean)
    clean_left = len(clean)
    unprinted = collections.deque(faults)
    running = {}                                   # future: (fault or None, test)
    missed = 0
    while clean_left or unprinted:
        while len(running) < workers:
            if clean:
                fault, test = None, clean.popleft()
            else:
                waiting = [f for f in unprinted if f.tests and not f.finished()]
                if not waiting:
                    break
                fault = min(waiting, key=lambda f: f.running)      # the first one, if equal
                test = fault.tests.popleft()
                fault.running += 1
            running[pool.submit(ppu_test, test)] = (fault, test)
        done = wait(running, return_when=FIRST_COMPLETED).done if running else ()
        for future in done:
            fault, test = running.pop(future)
            passed = future.result()               # an error in a test stops the runner
            if fault is None:
                if not passed:
                    print("ERROR: a test fails without any fault: " + test_name(test))
                    return None
                clean_left -= 1
                continue
            fault.running -= 1
            if not passed and fault.found_by is None:
                fault.found_by = test_name(test)
            if fault.finished() and not fault.running:
                fault.drop_dumps()
        while not clean_left and unprinted and unprinted[0].finished():
            fault = unprinted.popleft()
            if fault.found_by is None:
                missed += 1
                print("MISSED   %s" % fault.text, flush=True)
            else:
                print("FOUND    %s (%s)" % (fault.text, fault.found_by), flush=True)
    return missed


def run_ppu(shard=(1, 1)):
    """shard (k, n): run only the part k of n of the faults and of the tests without a fault, that
    is each n-th one, from the k-th. The n parts together are the full lists."""
    part, parts = shard
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'ppu')
    clean_work = os.path.join(work, 'clean')
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    # all the faults, also those of other parts: a pattern that is not there stops each part
    files = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(PPU_MUTANTS)]
    chosen = list(zip(PPU_MUTANTS, files))[part - 1::parts]
    # made once, here: the processes below only read the files of the generated scenes
    scene_files = ppu_run.scene_files()
    every_clean = ppu_tests(sources, clean_work, scene_files)
    clean = every_clean[part - 1::parts]

    def prepare(item):
        mutant, (faulty, folder) = item
        return Fault(mutant[3], folder, ppu_tests(faulty, folder, scene_files, mutant[0], mutant[3]))

    faults = list(in_parallel(ThreadPoolExecutor, prepare, chosen))    # compiles the scene player
    if parts > 1:
        print("PPU part %d of %d: %d of %d faults, %d of %d tests without a fault"
              % (part, parts, len(faults), len(PPU_MUTANTS), len(clean), len(every_clean)), flush=True)
    # processes: the model of the scenes is Python
    workers = run_tests.jobs()
    pool = ProcessPoolExecutor(max_workers=workers)
    try:
        missed = ppu_schedule(pool, workers, clean, faults)
    finally:
        pool.shutdown(cancel_futures=True)      # waits for the tests in progress
    for fault in faults:
        fault.drop_dumps()
    if missed is None:
        return 1
    print("PPU: %d faults of %d missed" % (missed, len(faults)))
    return 1 if missed else 0


def cpu_bench(sources, work, vectors):
    """Compile the CPU test bench with these sources; return the number of failing vectors."""
    root = run_tests.ROOT
    vvp, result = os.path.join(work, 'tb.vvp'), os.path.join(work, 'results.txt')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', 'tb_cpu', '-I',
                    os.path.join(root, 'tb'), '-o', vvp] + sources + [os.path.join(root, 'tb', 'tb_cpu.v')],
                   check=True)
    # tb_cpu keeps 128 characters of a file name: give it names relative to the root
    subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp, '+vec=' + os.path.relpath(vectors, root),
                    '+out=' + os.path.relpath(result, root)], check=True, stdout=subprocess.DEVNULL, cwd=root)
    with open(result) as f:
        return sum(1 for line in f if line.split()[2].strip('0') != '')


def interrupt_bench(sources, work):
    """Compile and run the two interrupt benches with these sources; return True if both pass."""
    root = run_tests.ROOT
    for bench in ('tb_cpu_int', 'tb_snes_nmi'):
        vvp = os.path.join(work, bench + '.vvp')
        subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', bench, '-o', vvp]
                       + sources + [os.path.join(root, 'tb', bench + '.v')], check=True)
        try:
            done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp], stdout=subprocess.DEVNULL,
                                  timeout=180, cwd=root)
        except subprocess.TimeoutExpired:
            return False
        if done.returncode != 0:
            return False
    return True


def run_cpu():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'cpu')
    vectors = os.path.join(work, 'vectors.txt')
    clean_work = os.path.join(work, 'clean')
    os.makedirs(clean_work, exist_ok=True)
    subprocess.run([sys.executable, os.path.join(root, 'sim', 'cpu_vectors.py'), vectors, str(CPU_CASES)],
                   check=True, stdout=subprocess.DEVNULL)
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(CPU_MUTANTS)]
    clean = cpu_bench(sources, clean_work, vectors)
    if clean or not interrupt_bench(sources, clean_work):
        print("ERROR: a test fails without any fault (%d vectors)" % clean)
        return 1

    def check(fault):
        """One fault: (number of failures, the text about the test that failed)."""
        faulty, folder = fault
        failed = cpu_bench(faulty, folder, vectors)
        how = "%d vectors" % failed
        if not failed and not interrupt_bench(faulty, folder):
            failed, how = 1, "interrupt test"
        return failed, how

    missed = 0
    # threads: the work is in the processes of iverilog and vvp
    for m, (failed, how) in zip(CPU_MUTANTS, in_parallel(ThreadPoolExecutor, check, faults)):
        missed += failed == 0
        print("%-8s %s (%s)" % ('FOUND' if failed else 'MISSED', m[3], how), flush=True)
    print("new core: %d faults of %d missed" % (missed, len(CPU_MUTANTS)))
    return 1 if missed else 0


def run_demo():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'demo')
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(DEMO_MUTANTS)]
    clean = demo_check.picture_problem(sources, os.path.join(work, 'clean'), quiet=True)
    if clean:
        print("ERROR: the demo fails without any fault: " + clean)
        return 1

    def check(fault):
        return demo_check.picture_problem(fault[0], fault[1], quiet=True) is not None

    missed = 0
    # threads: the work is mostly in the processes of iverilog and vvp
    for m, found in zip(DEMO_MUTANTS, in_parallel(ThreadPoolExecutor, check, faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("demo: %d faults of %d missed" % (missed, len(DEMO_MUTANTS)))
    return 1 if missed else 0


# faults that the interrupt tests must find (make cpu-mutation, needs iverilog)
IRQ_MUTANTS = [
    ('s5a22_timer', "wire from_zero = !now[0] || (htime == 9'd0);", "wire from_zero = (htime == 9'd0);",
     "the V timer waits for HTIME"),
    ('s5a22_timer', "wire this_ok = !now[1] || (vcnt == vtime);", "wire this_ok = 1'b1;", "the timer ignores VTIME"),
    ('s5a22_timer', "wire this_ok = !now[1] || (vcnt == vtime);",
     "wire this_ok = !now[1] || (vcnt[7:0] == vtime[7:0]);", "the timer compares 8 bits of the line"),
    ('s5a22_timer', "wire last_ok = !now[1] || (before_line == vtime);", "wire last_ok = this_ok;",
     "an event in the next line looks at the wrong line"),
    ('s5a22_timer', "else if (ack) timeup <= 1'b0;", "", "a read of $4211 keeps the flag"),
    ('s5a22_timer', "else if (event_now) timeup", "else if (event_now && !ack) timeup",
     "a read in the clk of an event loses it"),
    ('s5a22_timer', "if (rst || off) timeup", "if (rst) timeup", "the flag stays when the timer goes off"),
    ('s5a22_timer', "wire off = load && (load_mode == 2'd0);", "wire off = load;",
     "each write of $4200 clears the flag"),
    ('s5a22_timer', "wire [1:0] now = load ? load_mode : mode;", "wire [1:0] now = mode;",
     "the write that turns the timer on misses its own clk"),
    ('s5a22_timer', "wire event_now = tick && ", "wire event_now = ", "an event in each clk of a master clock"),
    ('s5a22_timer', "{1'b0, htime, 2'b00} + 12'd14;", "{1'b0, htime, 2'b00};", "no delay of 14 clocks"),
    ('s5a22_timer', "(since == 12'd1374)", "(since == 12'd1370)", "HTIME 0 at the wrong clock"),
    ('s5a22_timer', "(here || late);", "here;", "no event in the next line"),
    ('s5a22_timer', "(htime <= 9'd339)", "1'b1", "an HTIME above 339 gives an event"),
    ('s5a22_timer', "&& !skip_dot153 &&", "&&", "dot 153 exception ignored"),
    ('s_cpu_5a22', ".irq(timeup),", ".irq(1'b0),", "the timer does not reach the core"),
    ('s_cpu_5a22', "5'h12: rb = {vblank, hblank, 6'h00};", "5'h12: rb = {vblank, 1'b0, 6'h00};",
     "$4212 without the horizontal blank"),
    ('s_cpu_5a22', "5'h08: htime[8] <= bus_wdata[0];", "5'h08: htime[8] <= 1'b1;", "bit 8 of HTIME stuck"),
    ('s_cpu_5a22', "5'h0A: vtime[8] <= bus_wdata[0];", "5'h0A: vtime[8] <= 1'b0;", "bit 8 of VTIME stuck"),
    ('s_cpu_5a22', "if (!vblank && vblank_q) nmi_flag <= 1'b0;", "", "the NMI flag stays after the blank"),
    ('s_cpu_5a22', "if (cpu_rd && bus_addr[15:0] == 16'h4210) nmi_flag <= 1'b0;", "",
     "a read of $4210 keeps the flag"),
    ('s_cpu_5a22', "{nmi_flag, 3'b000, 4'h2}", "{nmi_flag, 3'b000, 4'h0}", "$4210 without the version"),
    ('s_cpu_5a22', "{nmi_flag, 3'b000, 4'h2}", "{1'b0, 3'b000, 4'h2}", "$4210 without the flag"),
    ('s_cpu_5a22', ".nmi(nmi_flag && nmitimen[7])", ".nmi(nmi_flag)", "the NMI ignores $4200 bit 7"),
    ('s_cpu_5a22', ".nmi(nmi_flag && nmitimen[7])", ".nmi(vblank && nmitimen[7])",
     "the NMI comes from the blank, not from the flag"),
    ('s_cpu_5a22', "if (vblank && !vblank_q) nmi_flag <= 1'b1;",
     "if (vblank && !vblank_q && !(cpu_rd && bus_addr[15:0] == 16'h4210)) nmi_flag <= 1'b1;",
     "a read in the clk of the NMI flag loses it"),
    ('s_cpu_5a22', "wire cpu_rd = bus_rd && !dma_active && ", "wire cpu_rd = bus_rd && ",
     "a transfer reads the flags"),
    ('s_cpu_5a22', "wire cpu_wr = bus_wr && !dma_active && ", "wire cpu_wr = bus_wr && ",
     "a transfer writes the registers"),
    ('s_cpu_5a22', "assign hv_gate = wrio[7];", "assign hv_gate = 1'b1;", "no latch pin in $4201"),
]

# the benches of the interrupts, the fastest first, with the program that each one reads
IRQ_BENCHES = [('tb_timer', None), ('tb_snes_nmi', 'nmi'), ('tb_snes_irq', 'irq')]


def irq_problem(sources, work):
    """True if one of the interrupt benches fails on these sources."""
    root = run_tests.ROOT
    os.makedirs(work, exist_ok=True)
    for bench, _ in IRQ_BENCHES:
        vvp = os.path.join(work, bench + '.vvp')
        subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', bench, '-o', vvp]
                       + sources + [os.path.join(root, 'tb', bench + '.v')], check=True, cwd=root)
        done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp], stdout=subprocess.DEVNULL, cwd=root,
                              timeout=1800)
        if done.returncode != 0:
            return True
    return False


def run_irq():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'irq')
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(IRQ_MUTANTS)]
    for _, name in IRQ_BENCHES:
        if name:
            subprocess.run([sys.executable, 'sim/asm.py', 'tests/%s_program.asm' % name, 'build/%s.hex' % name],
                           check=True, cwd=root, stdout=subprocess.DEVNULL)
    if irq_problem(sources, os.path.join(work, 'clean')):
        print("ERROR: an interrupt test fails without any fault")
        return 1
    missed = 0
    for m, found in zip(IRQ_MUTANTS, in_parallel(ThreadPoolExecutor, lambda f: irq_problem(*f), faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("irq: %d faults of %d missed" % (missed, len(IRQ_MUTANTS)))
    return 1 if missed else 0


# faults that the test of the master clock enable must find (make cpu-mutation, needs iverilog)
NCO_MUTANTS = [
    ('mclk_nco', "phase <= sum[31:0];", "phase <= sum[32] ? 32'd0 : sum[31:0];", "the phase restarts at each pulse"),
    ('mclk_nco', "{1'b0, phase} + {1'b0, step};", "{1'b0, phase} + {2'b00, step[30:0]};", "a step of 31 bits"),
    ('mclk_nco', "mce <= sum[32];", "mce <= 1'b1;", "a pulse in each clk"),
    ('mclk_nco', "      mce <= 1'b0;\n", "      mce <= 1'b1;\n", "a pulse during reset"),
    ('snes_plus_top', ".mce(mce), .pal(", ".mce(1'b1), .pal(", "the video counter ignores the enable"),
    ('snes_plus_top', ".mce(mce), .ext_en(", ".mce(1'b1), .ext_en(", "the processor ignores the enable"),
    ('ulx3s_top', ".mce(mce), ", ".mce(1'b1), ", "the board counts its own clock"),
    ('ulx3s_top', "32'd3689767234", "32'd3435973837", "the board has a wrong step"),
]


def nco_problem(sources, work):
    """True if tb_nco fails on these sources (the system and the board top)."""
    root = run_tests.ROOT
    os.makedirs(work, exist_ok=True)
    vvp = os.path.join(work, 'tb_nco.vvp')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-I', 'tb', '-s', 'tb_nco', '-o', vvp]
                   + sources + [os.path.join(root, 'tb', name) for name in
                                ('ecp5_models.v', 'sdram_model.v', 'tb_nco.v')],
                   check=True, cwd=root)
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp], stdout=subprocess.DEVNULL, cwd=root,
                          timeout=1800)
    return done.returncode != 0


def run_nco():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'nco')
    sources = video_run.sources()
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(NCO_MUTANTS)]
    if nco_problem(sources, os.path.join(work, 'clean')):
        print("ERROR: the test of the master clock fails without any fault")
        return 1
    missed = 0
    for m, found in zip(NCO_MUTANTS, in_parallel(ThreadPoolExecutor, lambda f: nco_problem(*f), faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("nco: %d faults of %d missed" % (missed, len(NCO_MUTANTS)))
    return 1 if missed else 0


# faults that the test of the cycle lengths must find (make bus-mutation, needs iverilog)
BUS_MUTANTS = [
    ('s5a22_bus', "low[15:13] == 3'b010) begin", "low[15:14] == 2'b01) begin", "$6000-$7FFF at 6 clocks"),
    ('s5a22_bus', "length = 4'd12;", "length = 4'd8;", "$4000-$41FF at 8 clocks"),
    ('s5a22_bus', "end else if (bank[6]) begin\n      if (bank[7] && memsel)",
     "end else if (bank[6]) begin\n      if (memsel)", "banks $40-$7F follow MEMSEL"),
    ('s5a22_bus', "end else if (low[15]) begin\n      if (bank[7] && memsel)",
     "end else if (low[15]) begin\n      if (memsel)", "the ROM of banks $00-$3F follows MEMSEL"),
    ('s5a22_bus', "    length = 4'd8;\n", "    length = (bank[7] && memsel) ? 4'd6 : 4'd8;\n",
     "the work RAM of the upper banks follows MEMSEL"),
    ('s5a22_bus', "if (!vda && !vpa) begin\n      length = 4'd6;",
     "if (!vda && !vpa) begin\n      length = 4'd8;", "a cycle without access at 8 clocks"),
    ('s5a22_bus', "      count <= 4'd0;\n      held <= 1'b0;\n      wait_rem <= 8'd0;\n      wait_zero <= 1'b1;\n    end else if (second || !halt)",
     "      held <= 1'b0;\n      wait_rem <= 8'd0;\n      wait_zero <= 1'b1;\n    end else if (second || !halt)", "the count stays from one cycle to the next"),
    ('s5a22_bus', "end else if (second || !halt) begin", "end else begin", "a cycle starts while halt is 1"),
    ('s5a22_bus', "{4'b0000, mce};", "5'd1;", "a cycle ends without its last pulse"),
    ('s5a22_bus', ": now < {1'b0, len}) || hold;", ": now <= {1'b0, len}) || hold;",
     "each cycle one master clock too long"),
    ('s5a22_bus', "quick <= fast && !(window && access);", "quick <= fast;",
     "accelerated mode also for the video and I/O chips"),
    ('s5a22_bus', "quick <= fast && !(window && access);", "quick <= 1'b0;", "no accelerated mode"),
    ('s5a22_bus', "low[15:10] == 6'b010000", "low[15:9] == 7'b0100000", "$4200-$43FF accelerated"),
    ('s5a22_bus', "wire window = !bank[6] && ", "wire window = ", "the video and I/O windows in all banks"),
    ('s5a22_bus', "quick ? !quick_done :", "(fast && !(window && access)) ? !quick_done :", "the speed changes inside a cycle"),
    ('s5a22_bus', "quick ? !quick_done :", "quick ? 1'b0 :", "a quick cycle of 2 clks"),
    ('s5a22_bus', "wait_rem <= speed;", "wait_rem <= 8'd0;", "$5F02 speed divider ignored"),
]


def bus_problem(sources, work):
    """True if the test of the bus unit alone fails on these sources."""
    root = run_tests.ROOT
    os.makedirs(work, exist_ok=True)
    unit = [p for p in sources if run_tests.module_name(p) == 's5a22_bus']
    vvp, log = os.path.join(work, 'tb_bus_speed.vvp'), os.path.join(work, 'speed.txt')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', 'tb_bus_speed', '-o', vvp]
                   + unit + [os.path.join(root, 'tb', 'tb_bus_speed.v')], check=True, cwd=root)
    # the bench keeps 128 characters of a file name: give it a name relative to the root
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp, '+log=' + os.path.relpath(log, root)],
                          stdout=subprocess.DEVNULL, cwd=root, timeout=1800)
    if done.returncode != 0:
        return True
    return subprocess.run([sys.executable, 'sim/snes_speed.py', log, '--regions'],
                          stdout=subprocess.DEVNULL, cwd=root).returncode != 0


def run_bus():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'bus')
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(BUS_MUTANTS)]
    if bus_problem(sources, os.path.join(work, 'clean')):
        print("ERROR: the test of the cycle lengths fails without any fault")
        return 1
    missed = 0
    for m, found in zip(BUS_MUTANTS, in_parallel(ThreadPoolExecutor, lambda f: bus_problem(*f), faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("bus: %d faults of %d missed" % (missed, len(BUS_MUTANTS)))
    return 1 if missed else 0


# faults that the test of the DMA times must find (make dma-mutation, needs iverilog)
DMA_MUTANTS = [
    ('s_cpu_5a22', "D_LAST: if (c_cyc_end) begin", "D_LAST: if (1'b1) begin", "no cycle after the write of $420B"),
    ('s_cpu_5a22', "if (mem_valid || (rd_q && !mem_pending)) din_q <= bus_rdata;",
     "if (rd_q) din_q <= bus_rdata;", "the read data loads at the strobe, before the memory answers"),
    ('s5a22_bus', "|| hold;", ";", "bus_wait ignores the memory"),
    ('sys_mem_bram', "mem_latency = 3'd4;", "mem_latency = 3'd5;", "the memory answers one clock late"),
    ('s_cpu_5a22', "mphase == 3'd7) begin", "hclk[2:0] == 3'd7) begin", "the alignment to the line"),
    ('s_cpu_5a22', "D_HEAD: if (slot_end) dstate", "D_HEAD: if (1'b1) dstate", "no time for the whole transfer"),
    ('s_cpu_5a22', "D_CHANNEL: if (slot_end) begin", "D_CHANNEL: if (!hd_own) begin", "no time for a channel"),
    ('s_cpu_5a22', "&& !ref_hold && sc == 3'd7;", "&& !ref_hold && sc[1:0] == 2'd3;", "4 master clocks for a slot"),
    ('s_cpu_5a22', "(pm + 4'd1 == next_length)", "(pm + 4'd1 == 4'd6)", "the end aligned to 6 master clocks"),
    ('s_cpu_5a22', "(fast || (mce && pm_next == 4'd0))", "1'b1", "no alignment at the end"),
    ('s_cpu_5a22', "begin dstate <= D_ALIGN; pm <= 4'd0; end", "dstate <= D_ALIGN;",
     "the end counts from the last transfer"),
    ('s5a22_bus', "else if (mce) mphase <= mphase + 3'd1;", "else mphase <= mphase + 3'd1;",
     "the phase counts clocks"),
    ('s_cpu_5a22', "(rcount == 6'd39)", "(rcount == 6'd31)", "a refresh of 32 master clocks"),
    ('s_cpu_5a22', "if (ref_point && !fast) begin", "if (ref_point) begin", "a refresh in accelerated mode"),
    ('s_cpu_5a22', "(first_frame ? (hclk == 11'd538) :", "(1'b1 ? (hclk == 11'd538) :", "master clock 538 in each frame"),
    ('s_cpu_5a22', "hclk >= 11'd532 && hclk <= 11'd539", "hclk >= 11'd548 && hclk <= 11'd555",
     "a refresh at the wrong place"),
    ('s_cpu_5a22', "wire ref_hold = refresh && !cpu_busy;", "wire ref_hold = refresh;",
     "the refresh counts inside a cycle"),
    ('s_cpu_5a22', "else if (ref_hold && mce) begin", "else if (ref_hold) begin", "the refresh counts clocks"),
    ('s_cpu_5a22', "wire slot_end = mce && !hd_own && !ref_hold && ", "wire slot_end = mce && !hd_own && ",
     "the DMA goes on during a refresh"),
    ('s_cpu_5a22', "wire halt = dma_stop | hd_req | refresh;", "wire halt = dma_stop | hd_req;",
     "no stop for the refresh"),
]


def dma_problem(sources, work):
    """True if the test of the DMA times, or the speed test, fails on these sources."""
    try:
        return dma_time.run(sources, work, report=None) != 0 or speed_test_problem(sources, work)
    except (subprocess.TimeoutExpired, ValueError, IndexError, KeyError):
        return True


def speed_test_problem(sources, work):
    """True if tb_speed fails on these sources (build/speed.hex must be there)."""
    root = run_tests.ROOT
    os.makedirs(work, exist_ok=True)
    vvp = os.path.join(work, 'tb_speed.vvp')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-I', 'tb', '-s', 'tb_speed', '-o', vvp]
                   + sources + [os.path.join(root, 'tb', 'tb_speed.v')], check=True, cwd=root)
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp], stdout=subprocess.DEVNULL, cwd=root,
                          timeout=900)
    return done.returncode != 0


def run_dma():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'dma')
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(DMA_MUTANTS)]
    subprocess.run([sys.executable, 'sim/asm.py', 'tests/speed_program.asm', 'build/speed.hex'], check=True,
                   cwd=root, stdout=subprocess.DEVNULL)
    if dma_problem(sources, os.path.join(work, 'clean')):
        print("ERROR: the test of the DMA times fails without any fault")
        return 1
    missed = 0
    for m, found in zip(DMA_MUTANTS, in_parallel(ThreadPoolExecutor, lambda f: dma_problem(*f), faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("dma: %d faults of %d missed" % (missed, len(DMA_MUTANTS)))
    return 1 if missed else 0


# faults in the model of the SDRAM: its directed sequences must find them (make sdram-mutation,
# needs iverilog). A model that misses a fault of the controller would let it pass
SDRAM_MUTANTS = [
    ('sdram_model', "if (short_of(active_at[bank], TRCD)) fail(E_TRCD);", "",
     "the model accepts a READ before tRCD"),
    ('sdram_model', "if ($realtime - last_refresh[a] > TREF) begin", "if (1'b0) begin",
     "the model misses a row without refresh at its ACTIVE"),
    ('sdram_model', "if ($realtime - last_refresh[i] > TREF) fail(E_REFRESH);", ";",
     "the model misses a row without refresh at the end"),
    ('sdram_model', "if (a[10]) precharge(bank, later(TWR_CLOCKS, active_at[bank]));", "",
     "no auto precharge after a write"),
    ('sdram_model', "precharge(bank, later(1, active_at[bank]));", "precharge(bank, later(0, active_at[bank]));",
     "the precharge after a read begins too soon"),
    ('sdram_model', "if (!dqm[1]) store[page * WORDS + column][15:8] = dq[15:8];",
     "store[page * WORDS + column][15:8] = dq[15:8];", "the mask of a written byte has no effect"),
    ('sdram_model', "if (short_of(power, T_START)) fail(E_START);", "if (1'b0) ;", "commands before 100 us"),
    ('sdram_model', "out_on <= #(TAC) ~mask_1;", "out_on <= #(0.001) ~mask_1;", "read data before TAC"),
]


# faults that the test of the cartridge port must find (make cart-mutation, needs iverilog)
CART_MUTANTS = [
    ('cart_map', "assign pending = want || taken || missed || (pf_match && !mp_rvalid);",
     "assign pending = taken || missed || (pf_match && !mp_rvalid);",
     "a request that waits does not hold the processor"),
    ('cart_map', "assign pending = want || taken || missed || (pf_match && !mp_rvalid);",
     "assign pending = want || taken || (pf_match && !mp_rvalid);",
     "a miss of the buffer does not hold the processor"),
    ('cart_map', "wire [22:0] asked = (want || looking) ? held : place;", "wire [22:0] asked = place;",
     "a request that waits follows the address bus"),
    ('cart_map', "taken <= 1'b0; looking <= 1'b0; full <= 8'h00;", "taken <= 1'b0; looking <= 1'b0;",
     "the buffer keeps old words after a reset"),
    ('cart_map', "looking <= start && fast;", "looking <= start;", "the buffer works in SNES mode"),
    ('cart_map', "(tag[slot] == held[22:4])", "1'b1", "the buffer gives the word of another place"),
    ('cart_map', "wire [22:0] place = raw_place & rom_mask;", "wire [22:0] place = raw_place;",
     "the size of the ROM has no effect"),
    ('cart_map', "wire is_lorom = (mapper == 2'd0);", "wire is_lorom = 1'b1;",
     "mapper is stuck in LoROM"),
    ('cart_map', "{is_exhi ? !addr[23] : 1'b0, addr[21:0]}", "{1'b0, addr[21:0]}",
     "ExHiROM ignores bit 22"),
    ('cart_map', "want <= cpu_want && (!mp_rdy || pf_taken);", "want <= 1'b0;", "a request that the memory did not take is lost"),
    ('cart_map', "if (prefetch && fast && valid && !start", "if (1'b0 && fast && valid && !start", "prefetch never starts"),
    ('cart_map', "held[0] ? given[15:8] : given[7:0]", "held[0] ? given[7:0] : given[15:8]",
     "the two bytes of a word change places"),
    ('cart_map', "wire start = rd && hit;", "wire start = rd;", "reads outside the ROM ask the memory"),
    ('mp_bram', "assign mp_rvalid = busy && (n == latency);", "assign mp_rvalid = busy && (n == 3'd4);",
     "the memory ignores the latency"),
    ('mp_bram', "if (n == 3'd2) low <= q;", "if (n == 3'd3) low <= q;", "the even byte is taken too late"),
]

# Faults in the APU (SPC700, IPL ROM, S-DSP, apu_top): make apu-mutation must find each one
APU_MUTANTS = [
    ('spc700', "wire [15:0] mul_prod = {8'd0, y} * {8'd0, a};",
     "wire [15:0] mul_prod = {8'd0, y} + {8'd0, a};", "SPC700 MUL adds instead of multiplying"),
    ('spc700', "wire [8:0] div_sub = {div_y[7:0], div_a[7]} - {1'b0, x};",
     "wire [8:0] div_sub = {div_y[7:0], div_a[7]} + {1'b0, x};", "SPC700 DIV adds instead of subtracting"),
    ('apu_top', "ctrl_reg <= 8'h80; // IPL ROM enabled after reset",
     "ctrl_reg <= 8'h00;", "IPL ROM disabled after reset"),
    ('sdsp', "if (flg[6]) begin", "if (!flg[6]) begin", "S-DSP mute bit inverted"),
    ('sdsp', "if (flg[5]) st <= S_OUT;", "if (!flg[5]) st <= S_OUT;", "S-DSP echo write disable inverted"),
    ('sdsp', "if (eon[v]) begin", "if (1'b0) begin", "S-DSP echo enable ignored"),
]

DAC_MUTANTS = [
    ('audio_dac', "wire [15:0] u_sample = {~sample[15], sample[14:0]};",
     "wire [15:0] u_sample = sample;", "audio DAC forgets sign-bit flip"),
    ('audio_dac', "err <= sum[11:0];", "err <= 12'd0;", "audio DAC drops sigma-delta error"),
]


# faults that the test of the SDRAM controller must find (make sdram-mutation)
SDRAM_CTRL_MUTANTS = [
    ('sdram_ctrl', "busy <= 3'd1;                                 // 2 more clks",
     "busy <= 3'd0;                                 // 2 more clks", "one clk short after an access"),
    ('sdram_ctrl', "PER_WINDOW = 4'd9;", "PER_WINDOW = 4'd8;", "a refresh lost in each window"),
    ('sdram_ctrl', "since == INTERVAL - 8'd1", "since == 8'd255", "too few refreshes"),
    ('sdram_ctrl', "{2'b00, last, here}", "{2'b00, 1'b0, here}", "no auto precharge"),
    ('sdram_ctrl', "sd_dqm <= we ? ~be : 2'b00;", "sd_dqm <= we ? {~be[0], ~be[1]} : 2'b00;",
     "the byte masks change places"),
    ('sdram_ctrl', "mp_rvalid <= read_due;", "mp_rvalid <= read_now;", "the read word comes one clk early"),
    ('sdram_ctrl', "START = 12'd2600", "START = 12'd2000", "a start shorter than 100 us"),
    ('sdram_ctrl', "sd_a <= 13'h0020;", "sd_a <= 13'h0030;", "CAS latency 3 in the mode register"),
    ('sdram_ctrl', "&& we && (n != 4'd0);", "&& we;", "mp_wnext in the clk of the first word"),
    ('sdram_ctrl', "? mp_addr[24:12] : mp_addr[23:11];", "? mp_addr[24:12] : mp_addr[24:12];",
     "the row of a chip of 32 MB from the wrong bits"),
    ('sdram_ctrl', "if (since == INTERVAL - 8'd1) since <= 8'd0;",
     "if (windowed || since == INTERVAL - 8'd1) since <= 8'd0;",
     "mode changes lose refreshes"),
]


# faults that the test of the arbiter must find (make sdram-mutation)
ARB_MUTANTS = [
    ('mp_arb', "      sel <= only_cpu ? 3'd0 :", "      sel <= c3_req ? 3'd3 :",
     "another client gets the port while the system runs in SNES mode"),
    ('mp_arb', "             c1_req   ? 3'd1 :\n             c2_req   ? 3'd2 :",
     "             c2_req   ? 3'd2 :\n             c1_req   ? 3'd1 :",
     "client 2 goes before client 1"),
    ('mp_arb', "if (mp_req && mp_rdy) owner <= sel;", "if (mp_req) owner <= sel;",
     "the words go to a client that waits"),
    ('mp_arb', "wire [2:0] data_from = mp_wnext ? owner : sel;", "wire [2:0] data_from = sel;",
     "the data of a write comes from another client"),
]

# faults of the system with the SDRAM that the DMA test must find (make sdram-mutation)
SYS_MUTANTS = [
    ('sys_mem_sdram', ".windowed(running_snes),", ".windowed(1'b0),",
     "the SDRAM refreshes outside the refresh stop"),
    ('sys_mem_sdram', ".window(window),", ".window(1'b0),", "no refresh in the refresh stop"),
    ('sdram_ctrl', "sd_a <= 13'h0020;", "sd_a <= 13'h0030;", "CAS latency 3: the data comes too late"),
]


# faults that the memory test of the board must find (make sdram-mutation)
BIST_MUTANTS = [
    ('sdram_bist', "if (!we && rdata != value) pass <= 1'b0;", ";", "a memory test that always passes"),
    ('sdram_bist', "wide <= (rdata == 16'hA55A);", "wide <= 1'b0;", "a chip of 64 MB taken for 32 MB"),
    ('sdram_bist', "col10 <= (rdata == 16'hA55A);", "col10 <= 1'b1;", "10 column bits for each chip"),
    ('sdram_bist', "if (inverted) begin state <= S_DONE; done <= 1'b1; end",
     "begin state <= S_DONE; done <= 1'b1; end", "no pass with the inverted values"),
]


# faults that the test of the host port must find (make host-mutation)
HOST_MUTANTS = [
    ('uart_rx', "count <= {1'b0, divider[7:1]};", "count <= 8'd0;", "a bit taken at its start"),
    ('uart_tx', "shift <= {1'b1, data, 1'b0};", "shift <= {1'b1, data, 1'b1};", "no start bit"),
    ('host_port', "if (left == 8'd0) begin byte_out <= \"K\"; state <= S_REPLY; end",
     "if (left == 8'd1) begin byte_out <= \"K\"; state <= S_REPLY; end", "the last byte of a block is lost"),
    ('host_port', "assign be = place[0] ? 2'b10 : 2'b01;", "assign be = place[0] ? 2'b01 : 2'b10;",
     "the two bytes of a word change places"),
    ('host_port', "\"G\": begin started <= 1'b1;", "\"G\": begin started <= 1'b0;", "the system does not start"),
    ('host_port', "refuse <= run;", "refuse <= 1'b0;", "an access while the system runs"),
    ('host_port', "assign boot = autoboot && !touched;", "assign boot = autoboot;",
     "the boot ROM stays after a command of the computer"),
    ('host_port', "\"S\": begin started <= 1'b0; touched <= 1'b1;", "\"S\": begin started <= 1'b0;",
     "the computer cannot stop a start"),
    ('host_port', "((23'h7F8000 >> (4'd8 - ((byte_in[3:0] > 4'd8) ? 4'd8 : byte_in[3:0]))) & 23'h7F8000)", "23'h008000",
     "each ROM size is 64 KB"),
    ('host_port', "if (quiet == {23{1'b1}}) state <= S_COMMAND;", ";", "a broken command waits for ever"),
]


# faults that the start from an SD card must find (make boot-mutation). A fault of the module
# "boot" changes the program of the boot ROM, tests/boot.asm.
BOOT_MUTANTS = [
    ('boot_unit', "assign boot_on = boot && !off;", "assign boot_on = boot;", "the boot ROM stays on"),
    ('boot_unit', "w_addr <= w_addr + 23'd1;", "w_addr <= w_addr;", "the address of the write port stands"),
    ('boot_unit', "if (w_req && w_rdy) begin", "if (w_req) begin", "a byte leaves before the memory takes it"),
    ('boot_unit', "sized <= 1'b1;", "sized <= 1'b0;", "the size of the ROM has no effect"),
    ('boot_unit', "8'h14: left <= 10'd512;", "8'h14: left <= 10'd511;", "the copy of a sector is one byte short"),
    ('boot_unit', "value = {copy || w_req, 7'h00};", "value = 8'h00;", "the program does not wait for the copy"),
    ('spi_sd', "SLOW = 5'd31;", "SLOW = 5'd3;", "the card starts with a fast clock"),
    ('spi_sd', "got <= {shift[6:0], level};", "got <= shift;", "the last bit of a byte is lost"),
    ('sys_mem_sdram', "(w_addr[0] ? 2'b10 : 2'b01)", "(w_addr[0] ? 2'b01 : 2'b10)",
     "the two bytes of a loaded word change places"),
    ('snes_plus_top', ".rd(bus_rd && !boot_on),", ".rd(bus_rd),", "the cartridge answers during the start"),
    ('boot', "LDA #$0001              ; the ROM starts", "LDA #$0000              ; the ROM starts",
     "the sectors of the ROM are off by one"),
    ('boot', "LDA #$0040              ; 32 KB", "LDA #$003F              ; 32 KB", "the last sector is not read"),
    ('boot', "STA $5F01               ; the speed of the console", "STA $5F00",
     "the ROM starts in accelerated mode"),
]


def run_boot():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'boot')
    sources = video_run.sources()
    faults = []
    for n, mutant in enumerate(BOOT_MUTANTS):
        folder = os.path.join(work, '%02d' % n)
        if mutant[0] != 'boot':
            faults.append(fault_files(sources, mutant, folder))
            continue
        with open(gen_boot_rom.SOURCE, encoding='utf-8') as f:
            text = f.read()
        if mutant[1] not in text:
            raise SystemExit("pattern not found for the fault: " + mutant[3])
        os.makedirs(folder, exist_ok=True)
        copy = os.path.join(folder, 'boot_rom.v')
        with open(copy, 'w', newline='\n') as f:
            f.write(gen_boot_rom.module(text.replace(mutant[1], mutant[2], 1)))
        faults.append(([copy if run_tests.module_name(p) == 'boot_rom' else p for p in sources], folder))

    def fails(item):
        files, folder = item
        try:
            return boot_run.problem(files, folder, quiet=True, modes=('short',)) is not None
        except (subprocess.TimeoutExpired, ValueError, IndexError, KeyError):
            return True

    text = boot_run.problem(sources, os.path.join(work, 'clean'), quiet=True, modes=('short',))
    if text is not None:
        print("ERROR: the start from a card fails without any fault: " + text)
        return 1
    missed = 0
    for m, found in zip(BOOT_MUTANTS, in_parallel(ThreadPoolExecutor, fails, faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("boot: %d faults of %d missed" % (missed, len(BOOT_MUTANTS)))
    return 1 if missed else 0


# faults that the short benchmark must find (make bench-mutation). They change the program of the
# benchmark, tests/bench.asm. The first word names the run of sim/bench_run.py that finds the fault.
BENCH_MUTANTS = [
    ('timed', "STA $5F01           ; 0 SNES", "STZ $5F01           ; 0 SNES", "the speed is never changed"),
    ('timed', "WDM $02", "NOP\n        NOP", "the WDM division does not run"),
    ('timed', "divide: STZ rest\n        LDY #$0020", "divide: STZ rest\n        LDY #$001F",
     "the division loses a bit"),
    ('timed', "CMP cfg_frames", "CMP #$0001", "a measurement ends after one picture"),
    ('timed', "LDA #$FF\n        STA $420C", "LDA #$00\n        STA $420C", "the HDMA stays off"),
    ('timed', "p_fast: LDA #$01", "p_fast: LDA #$00", "the fast ROM stays off"),
    ('timed', "LDX #$003C          ; 60", "LDX #$0032          ; 60", "a NTSC machine counts 50 pictures"),
    ('plain', "LDA found\n        BNE run", "LDA found\n        BRA run",
     "a SNES runs the columns of the 65816X"),
    ('score', "BEQ s_second", "BRA s_second", "the score takes a value of one picture as one of a second"),
    ('score', "BNE s_read", "BRA s_read", "the extended score reads the wrong results"),
    ('score', "s_compute: REP #$20\n        STZ sum\n", "s_compute: REP #$20\n",
     "the sum of the times goes on to the next column"),
    ('score', "ROR value\n        BRA scale", "BRA scale", "only one side of the division is halved"),
]
# the timed rows and the columns that a fault needs (a short run)
BENCH_SETTINGS = {
    "the speed is never changed": (0x001, 3),
    "the WDM division does not run": (0x100, 4),
    "the division loses a bit": (0x001, 1),
    "a measurement ends after one picture": (0x001, 1),
    "the HDMA stays off": (0x401, 1),
    "the fast ROM stays off": (0x005, 1),
    "a NTSC machine counts 50 pictures": (0x001, 1),
    "a SNES runs the columns of the 65816X": (0x001, 7),
}


def run_benchmark():
    text = bench_rom.source()
    work = os.path.join(run_tests.ROOT, 'build', 'mut', 'bench')
    for run, old, new, what in BENCH_MUTANTS:
        if old not in text:
            raise SystemExit("pattern not found for the fault: " + what)
    sources = run_tests.sdram_sources()

    def problems(run, folder, changed=None, what=None):
        rows, columns = BENCH_SETTINGS.get(what, (bench_run.ALL, 7))
        result = bench_run.run(run, folder, 2, text=changed, sources=sources, rows=rows, columns=columns)
        if run == 'timed':
            return bench_run.check_timed(result, 2, rows, columns)
        if run == 'plain':
            return bench_run.check_plain(result, 2, rows=rows, columns=columns)
        return bench_run.check_computed(result)

    def fails(item):
        n, (run, old, new, what) = item
        try:
            return bool(problems(run, os.path.join(work, '%02d' % n), text.replace(old, new, 1), what))
        except (subprocess.TimeoutExpired, ValueError, IndexError, KeyError):
            return True

    # each run without a fault, with the settings of one of its faults
    def clean_run(item):
        n, what = item
        run = next((m[0] for m in BENCH_MUTANTS if m[3] == what), 'score')
        return problems(run, os.path.join(work, 'clean%d' % n), what=what)

    names = ("the HDMA stays off", "the speed is never changed", "a SNES runs the columns of the 65816X", None)
    for clean in in_parallel(ThreadPoolExecutor, clean_run, list(enumerate(names))):
        if clean:
            print("ERROR: the benchmark fails without any fault: " + clean[0])
            return 1
    missed = 0
    for m, found in zip(BENCH_MUTANTS, in_parallel(ThreadPoolExecutor, fails, list(enumerate(BENCH_MUTANTS)))):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("bench: %d faults of %d missed" % (missed, len(BENCH_MUTANTS)))
    return 1 if missed else 0


def run_system_sdram():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'sys')
    sources = run_tests.sdram_sources()
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(SYS_MUTANTS)]

    def fails(item):
        files, folder = item
        try:
            return dma_time.run(files, folder, report=None) != 0
        except (subprocess.TimeoutExpired, ValueError, IndexError, KeyError):
            return True

    if fails((sources, os.path.join(work, 'clean'))):
        print("ERROR: the DMA test with the SDRAM fails without any fault")
        return 1
    missed = 0
    for m, found in zip(SYS_MUTANTS, in_parallel(ThreadPoolExecutor, fails, faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("system with the SDRAM: %d faults of %d missed" % (missed, len(SYS_MUTANTS)))
    return 1 if missed else 0


def run_bench(name, bench, files, mutants):
    """The faults of "mutants" in the files, each against the bench tb/<bench>.v."""
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', name)
    sources = [os.path.join(root, path) for path in files + ['tb/%s.v' % bench]]
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(mutants)]

    def fails(item):
        files, folder = item
        os.makedirs(folder, exist_ok=True)
        vvp = os.path.join(folder, bench + '.vvp')
        subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', bench, '-o', vvp]
                       + files, check=True, cwd=root)
        done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp, '+quiet'], stdout=subprocess.DEVNULL,
                              cwd=root, timeout=600)
        return done.returncode != 0

    if fails((sources, os.path.join(work, 'clean'))):
        print("ERROR: the test %s fails without any fault" % bench)
        return 1
    missed = 0
    for m, found in zip(mutants, in_parallel(ThreadPoolExecutor, fails, faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("%s: %d faults of %d missed" % (name, missed, len(mutants)))
    return 1 if missed else 0


# faults that the test of the video output must find (make video-mutation, needs iverilog)
VIDEO_MUTANTS = [
    ('vid_timing', "longer <= near_early ? 2'b11 : near_late ? 2'b01 : 2'b00;", "longer <= 2'b00;",
     "no correction after the first frame"),
    ('vid_timing', "near_early ? 2'b11 : near_late ? 2'b01 :", "near_early ? 2'b01 : near_late ? 2'b11 :",
     "the correction goes the wrong way"),
    ('vid_timing', "+ {9'd0, interlace};", ";", "no longer frame with interlace"),
    ('vid_timing', "pal ? 10'd800 : 10'd793;", "10'd793;", "PAL with the line of NTSC"),
    ('vid_timing', "tall ? (vbase - 10'd5) : 10'd9;", "10'd9;", "the lock line of the short picture with overscan"),
    ('vid_top', "lower <= sync_interlace[2] && sync_field[2];", "lower <= sync_interlace[2] && !sync_field[2];",
     "the other field stands lower"),
    ('vid_top', ".raddr({line[2:0], column[8:0]})", ".raddr({1'b0, line[1:0], column[8:0]})",
     "a ring of 4 lines on the screen side"),
    ('vid_top', "wire we = pix_valid || second;", "wire we = pix_valid;", "the right half of a dot is lost"),
    ('vid_top', "wire [9:0] column = h - 10'd64;", "wire [9:0] column = h - 10'd63;", "the picture starts one column early"),
    ('vid_top', "vid_de <= de;", "vid_de <= de && (h != 10'd639);", "a line of 639 pixels"),
    ('vid_top', "(done <= line)) late <= 1'b1;", "(1'b0)) late <= 1'b1;", "no flag for a late line"),
    ('vid_top', "else if (pix_valid && shown_s2[8] && ", "else if (1'b0 && ", "no flag for a lost line"),
    ('tmds_enc', "((ones_d == 4'd4) && !d[0]);", "1'b0;", "a byte with four ones keeps the direct form"),
    ('tmds_enc', "q <= {invert, m[8], invert ? ~m[7:0] : m[7:0]};", "q <= {invert, m[8], m[7:0]};",
     "no inversion of the byte"),
    ('tmds_enc', "(m_c0 ? 10'b0010101011 : 10'b1101010100);", "(m_c0 ? 10'b1101010100 : 10'b0010101011);",
     "two control symbols change places"),
    ('tmds_enc', "      disparity <= 5'd0;\n      q <= control;", "      q <= control;",
     "the disparity stays across the blank"),
    ('tmds_enc', "(disparity - excess + {3'd0, m[8], 1'b0})", "(disparity - excess)",
     "a correction of the disparity is lost"),
    ('vid_level', "wire q2 = (r1 >= 6'd31);", "wire q2 = 1'b0;", "some levels one too small"),
    ('vid_level', " + 13'd15;", ";", "the level rounds down"),
    ('vid_dvi', ".c0(hsync_q[1]), .c1(vsync_q[1]),", ".c0(vsync_q[1]), .c1(hsync_q[1]),",
     "hsync and vsync change places"),
    ('vid_dvi', "de_q <= {de_q[0], de};", "de_q <= {de, de};", "the picture bit comes one clock early"),
    ('hdmi_phy_ecp5', ".D0(send0[0]), .D1(send0[1]),", ".D0(send0[1]), .D1(send0[0]),",
     "the two bits of a clock change places"),
    ('hdmi_phy_ecp5', "10'b0000011111", "10'b0000111111", "a wrong clock lane"),
    ('hdmi_phy_ecp5', "load <= turn_s1 ^ turn_s2;", "load <= turn_s1 & !turn_s2;",
     "a new symbol only in each second pixel clock"),
    ('ulx3s_top', ".pix_even(pix_even), .pix_odd(pix_odd), .bright(bright), .frame_start",
     ".pix_even(pix_odd), .pix_odd(pix_even), .bright(bright), .frame_start",
     "the halves of a dot change places on the board"),
    ('ulx3s_top', ".red(tmds_red), .green(tmds_green),\n                       .blue(tmds_blue)",
     ".red(tmds_green), .green(tmds_red),\n                       .blue(tmds_blue)",
     "red and green change places on the pins"),
    ('pll_video', ".CLKOP_DIV(5),", ".CLKOP_DIV(4),", "a wrong divider of the PLL"),
]


# the mode of the video test that finds each fault; it runs first (measured in step P13)
VIDEO_FIRST_MODE = {
    "no correction after the first frame": 'interlace',
    "the correction goes the wrong way": 'ntsc',
    "no longer frame with interlace": 'interlace',
    "PAL with the line of NTSC": 'pal',
    "the lock line of the short picture with overscan": 'overscan',
    "the other field stands lower": 'interlace',
    "a ring of 4 lines on the screen side": 'ntsc',
    "the right half of a dot is lost": 'ntsc',
    "the picture starts one column early": 'ntsc',
    "a line of 639 pixels": 'ntsc',
    "no flag for a late line": 'late',
    "no flag for a lost line": 'lost',
    "a byte with four ones keeps the direct form": 'tmds',
    "no inversion of the byte": 'tmds',
    "two control symbols change places": 'tmds',
    "the disparity stays across the blank": 'tmds',
    "a correction of the disparity is lost": 'tmds',
    "some levels one too small": 'dvi',
    "the level rounds down": 'dvi',
    "hsync and vsync change places": 'dvi',
    "the picture bit comes one clock early": 'dvi',
    "the two bits of a clock change places": 'phy',
    "a wrong clock lane": 'phy',
    "a new symbol only in each second pixel clock": 'phy',
    "the halves of a dot change places on the board": 'board',
    "red and green change places on the pins": 'board',
    "a wrong divider of the PLL": 'phy',
}


def run_video():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'video')
    sources = video_run.sources()
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(VIDEO_MUTANTS)]
    if video_run.run(sources, os.path.join(work, 'clean'), report=None):
        print("ERROR: the video test fails without any fault")
        return 1

    def found(item):
        (files, folder), first = item
        order = [first] + [mode for mode in video_run.MODES if mode != first]
        return video_run.run(files, folder, modes=order, report=None, stop=True) != 0

    missed = 0
    first = [VIDEO_FIRST_MODE.get(m[3], 'ntsc') for m in VIDEO_MUTANTS]
    for m, hit in zip(VIDEO_MUTANTS, in_parallel(ThreadPoolExecutor, found, list(zip(faults, first)))):
        missed += not hit
        print("%-8s %s" % ('FOUND' if hit else 'MISSED', m[3]), flush=True)
    print("video: %d faults of %d missed" % (missed, len(VIDEO_MUTANTS)))
    return 1 if missed else 0


# faults that the HDMA test of the system must find (make hdma-mutation, needs iverilog)
HDMA_MUTANTS = [
    ('snes_plus_top', "assign bus_rdata = mem_valid ? rd_rom : devices;",
     "assign bus_rdata = rd_rom | devices;", "other devices add their bits to the byte of the cartridge"),
    ('s5a22_hdma', "CTAKE: if (ready) begin", "CTAKE: begin",
     "the HDMA takes a table byte before the memory answers"),
    ('s5a22_hdma', ": (r_das + 16'd1);", ": r_das;", "the indirect address does not move"),
    ('s5a22_hdma', "flag <= less[7] ? (flag | one) : (flag & ~one);", "flag <= flag & ~one;",
     "the repeat bit is ignored"),
    ('s5a22_hdma', "if (enable != 8'h00) state <= WAIT;", "", "no work at the start of a frame"),
    ('s5a22_hdma', "flag <= (enable != 8'h00) ? 8'hFF : 8'h00;", "flag <= 8'h00;",
     "a channel enabled later waits one line"),
    ('s5a22_hdma', "            done <= 8'h00;\n", "", "an ended channel stays ended in the next frame"),
    ('s5a22_hdma', "((state == LEND) && slot_end && done[ch] && last_one) ||", "",
     "the last channel reads two bytes at its end"),
    ('s5a22_hdma', "(mc == 5'd17)", "(mc == 5'd7)", "a start of 8 master clocks"),
    ('s5a22_hdma', "wire [7:0] senders = active & flag;", "wire [7:0] senders = active;",
     "a transfer without a set flag"),
    ('s5a22_hdma', "state <= reload ? CTAKE : CEND;",
     "state <= reload ? CTAKE : PICK;\n          if (!reload) todo <= todo & ~one;",
     "no time for a channel that only counts"),
    ('s5a22_hdma', "LTAKE: if (ready) state <= LEND;", "LTAKE: if (ready) state <= HREAD;",
     "one slot for the address of the data"),
    ('s5a22_hdma', "assign wr = x_end;", "assign wr = x_write;", "a byte is written before the end of its slot"),
    ('s5a22_hdma', "state <= last ? IDLE : PICK;", "state <= PICK;", "the work ends late"),
    ('s5a22_hdma', "wire last_one = ((active & (8'hFE << ch)) == 8'h00);", "wire last_one = 1'b1;",
     "each ending channel reads one byte"),
    ('s5a22_hdma', "if (rdata == 8'h00) begin done <= done | one;", "if (1'b0) begin done <= done | one;",
     "an entry 0 does not end the channel"),
    ('s5a22_hdma', "wire [7:0] active = enable & ~done;", "wire [7:0] active = enable;",
     "an ended channel goes on"),
    ('s5a22_hdma', "3'd5: boff = {7'd0, n[0]};", "3'd5: boff = 8'd0;", "mode 5 writes one register"),
    ('s5a22_hdma', "(mode == 3'd2) || (mode == 3'd6)) ?", "(mode == 3'd2)) ?", "mode 6 sends 4 bytes"),
    ('s5a22_hdma', "(r_ctrl[7] ? data_addr : b_addr);", "b_addr;", "no direction from the B bus"),
    ('s5a22_hdma', "dbuf <= rdata;", "", "the byte of a transfer is not taken"),
    ('s5a22_hdma', "{r_dasb, r_das}", "{r_a1b, r_das}", "the indirect data comes from the table bank"),
    ('s5a22_hdma', "? r_a1t : (r_a2a + 16'd1);", "? r_a2a : (r_a2a + 16'd1);",
     "the table address is not copied at the start of a frame"),
    ('s5a22_hdma', "if (pass_end && !last) begin", "if (1'b0) begin", "the counters never count"),
    ('s5a22_hdma', "wire line_point = tick && !vblank && ", "wire line_point = tick && ",
     "transfers in the vertical blank"),
    ('s5a22_hdma', "(hclk == 11'd1112);", "(hclk == 11'd500);", "transfers inside the picture"),
    ('s_cpu_5a22', "D_BYTE: if (!hd_own) begin", "D_BYTE: begin",
     "the general transfer goes on during the HDMA"),
    ('s_cpu_5a22', "mdmaen <= mdmaen & ~hd_used & ", "mdmaen <= mdmaen & ",
     "a general transfer on an HDMA channel goes on later"),
    # no fault "the HDMA takes the bus between a read and a write": since the times of step S7 of
    # phase F3, this cannot happen (docs/VERIFICATION.md, section 6)
    ('s_cpu_5a22', ".dma_split(cpu_busy || (dma_active && !byte_end)),",
     ".dma_split(dma_active && !byte_end),", "the HDMA takes the bus inside a cycle"),
    ('s_cpu_5a22', "wire halt = dma_stop | hd_req | refresh;", "wire halt = dma_stop | refresh;",
     "the processor does not stop"),
    ('s_cpu_5a22', "4'h8: rb = d_tl[bus_addr[6:4]];", "4'h8: rb = 8'h00;", "$43x8 reads as 0"),
]


def run_hdma(shard=(1, 1)):
    """Each fault must fail a case of sim/hdma_run.py, without the picture part (tb/ppu_stub.v).
    shard (k, n): only each n-th fault, from the k-th."""
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'hdma')
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    # all the faults, also those of other parts: a pattern that is not there stops each part
    files = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(HDMA_MUTANTS)]
    chosen = HDMA_MUTANTS[shard[0] - 1::shard[1]]
    faults = files[shard[0] - 1::shard[1]]

    def found(item):
        files, folder = item
        try:
            return hdma_run.run(files, os.path.join(folder, 'run'), stop=True, stub=True) != 0
        except (subprocess.TimeoutExpired, ValueError, IndexError, KeyError):
            return True                         # the log of a broken circuit can be of any form

    # without a fault, each case must pass: else the first failing case would "find" each fault
    if hdma_run.run(sources, os.path.join(work, 'clean'), stub=True,
                    report=lambda s: print(s, flush=True)):
        print("ERROR: the HDMA test fails without any fault")
        return 1
    missed = 0
    for m, hit in zip(chosen, in_parallel(ThreadPoolExecutor, found, faults)):
        missed += not hit
        print("%-8s %s" % ('FOUND' if hit else 'MISSED', m[3]), flush=True)
    print("hdma: %d faults of %d missed" % (missed, len(chosen)))
    return 1 if missed else 0


def system_problem(sources, work):
    """True if the test program fails on these sources: a value of tests/test_program.expect, an
    unknown instruction, no end, or a processor cycle of a wrong length."""
    root = run_tests.ROOT
    os.makedirs(work, exist_ok=True)
    vvp, log = os.path.join(work, 'sim.vvp'), os.path.join(work, 'speed.txt')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-I', 'build', '-I', 'tb', '-s',
                    'tb_snes_plus', '-o', vvp] + sources + [os.path.join(root, 'tb', 'tb_snes_plus.v')],
                   check=True, cwd=root)
    if os.path.exists(log):
        os.remove(log)
    try:
        # the bench keeps 128 characters of a file name: give it a name relative to the root
        done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp, '+speed=' + os.path.relpath(log, root)],
                              stdout=subprocess.DEVNULL, cwd=root, timeout=600)
    except subprocess.TimeoutExpired:
        return True
    return done.returncode != 0 or snes_speed.problem(log) is not None


def run_system():
    root = run_tests.ROOT
    work = os.path.join(root, 'build', 'mut', 'system')
    sources = [os.path.join(root, p) for p in run_tests.RTL]
    faults = [fault_files(sources, m, os.path.join(work, '%02d' % n)) for n, m in enumerate(MUTANTS)]
    if system_problem(sources, os.path.join(work, 'clean')):
        print("ERROR: the test program fails without any fault")
        return 1
    missed = 0
    for m, found in zip(MUTANTS, in_parallel(ThreadPoolExecutor, lambda f: system_problem(*f), faults)):
        missed += not found
        print("%-8s %s" % ('FOUND' if found else 'MISSED', m[3]), flush=True)
    print("system: %d faults of %d missed" % (missed, len(MUTANTS)))
    return 1 if missed else 0


if __name__ == '__main__':
    if sys.argv[1:] == ['--cpu']:
        sys.exit(run_cpu())
    if sys.argv[1:] == ['--ppu']:
        sys.exit(run_ppu())
    if sys.argv[1:3] == ['--ppu', '--shard'] and len(sys.argv) == 4:
        sys.exit(run_ppu(run_tests.shard_of(sys.argv[3])))
    if sys.argv[1:] == ['--hdma']:
        sys.exit(run_hdma())
    if sys.argv[1:3] == ['--hdma', '--shard'] and len(sys.argv) == 4:
        sys.exit(run_hdma(run_tests.shard_of(sys.argv[3])))
    if sys.argv[1:] == ['--irq']:
        sys.exit(run_irq())
    if sys.argv[1:] == ['--nco']:
        sys.exit(run_nco())
    if sys.argv[1:] == ['--bus']:
        sys.exit(run_bus())
    if sys.argv[1:] == ['--dma']:
        sys.exit(run_dma())
    if sys.argv[1:] == ['--video']:
        sys.exit(run_video())
    if sys.argv[1:] == ['--sdram']:
        bad = run_bench('sdram', 'tb_sdram_model', ['tb/sdram_model.v'], SDRAM_MUTANTS)
        bad += run_bench('sdramctl', 'tb_sdram', ['rtl/sdram_ctrl.v', 'tb/sdram_model.v'], SDRAM_CTRL_MUTANTS)
        bad += run_bench('arb', 'tb_mp_arb', ['rtl/mp_arb.v'], ARB_MUTANTS)
        bad += run_bench('bist', 'tb_bist', ['rtl/sdram_bist.v', 'rtl/mp_arb.v', 'rtl/sdram_ctrl.v',
                                             'tb/sdram_model.v'], BIST_MUTANTS)
        sys.exit(1 if run_system_sdram() or bad else 0)
    if sys.argv[1:] == ['--cart']:
        sys.exit(run_bench('cart', 'tb_cart', ['rtl/cart_map.v', 'rtl/mp_bram.v'], CART_MUTANTS))
    if sys.argv[1:] == ['--apu']:
        bad = run_bench('apu', 'tb_spc700', ['rtl/apu/spc700_ipl.v', 'rtl/apu/spc700.v',
                                             'rtl/apu/sdsp.v', 'rtl/apu/apu_top.v'], APU_MUTANTS)
        bad += run_bench('dac', 'tb_audio_dac', ['rtl/board/audio_dac.v'], DAC_MUTANTS)
        sys.exit(1 if bad else 0)
    if sys.argv[1:] == ['--host']:
        sys.exit(run_bench('host', 'tb_host', ['rtl/uart_rx.v', 'rtl/uart_tx.v', 'rtl/host_port.v', 'rtl/mp_arb.v',
                                              'rtl/sdram_ctrl.v', 'tb/sdram_model.v'], HOST_MUTANTS))
    if sys.argv[1:] == ['--boot']:
        sys.exit(run_boot())
    if sys.argv[1:] == ['--bench']:
        sys.exit(run_benchmark())
    if sys.argv[1:] == ['--demo']:
        sys.exit(run_demo())
    if sys.argv[1:]:                           # do not run another list than the one asked for
        raise SystemExit("unknown options: " + " ".join(sys.argv[1:]))
    sys.exit(run_system())
