#!/usr/bin/env python3
"""run_tests.py - assembla tests/test_program.asm, lo carica nella ROM simulata,
esegue il sistema SNES+ e confronta WRAM e VRAM con tests/test_program.expect."""
import os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import asm
import snes_speed
import vsim

PROGRAM = os.path.join(ROOT, 'tests', 'test_program.asm')
EXPECT = os.path.join(ROOT, 'tests', 'test_program.expect')
# nome della memoria nel file .expect -> percorso gerarchico sotto snes_plus_top
MEMS = {'wram': 'u_wram.mem', 'vram_l': 'u_ppu.u_regs.u_vram.vram_l',
        'vram_h': 'u_ppu.u_regs.u_vram.vram_h'}
MAX_CYCLES = 80000

def rtl_files():
    """Percorsi (relativi alla radice) elencati in rtl/files.f."""
    out = []
    for line in open(os.path.join(ROOT, 'rtl', 'files.f')):
        line = line.split('#')[0].strip()
        if line:
            out.append(line)
    return out

RTL = rtl_files()


def sdram_sources():
    """The sources of a build of the system with the SDRAM and its model (rtl/sdram.f), as full
    paths. The benches need -DSDRAM."""
    with open(os.path.join(ROOT, 'rtl', 'sdram.f')) as f:
        memory = [line.strip() for line in f if line.strip() and not line.startswith('#')]
    files = [path for path in RTL if path != 'rtl/sys_mem_bram.v'] + memory + ['tb/sdram_model.v']
    return [os.path.join(ROOT, path) for path in files]


def defines(sources):
    """The options of iverilog for these sources: -DSDRAM for a build with the SDRAM."""
    return ['-DSDRAM'] if any(os.path.basename(s) == 'sys_mem_sdram.v' for s in sources) else []

def module_name(path):
    return os.path.splitext(os.path.basename(path))[0]

def shard_of(text):
    """The text "k/n" as the pair (k, n)."""
    try:
        part, parts = (int(number) for number in text.split('/'))
    except ValueError:
        part = parts = 0
    if not 1 <= part <= parts:
        raise SystemExit("a shard is <k>/<n> with 1 <= k <= n, not " + repr(text))
    return part, parts


def jobs():
    """Number of tests that the runners start at the same time. The environment variable SIM_JOBS
    sets it; without it, one for each processor that this process can use."""
    if os.environ.get('SIM_JOBS'):
        return max(1, int(os.environ['SIM_JOBS']))
    if hasattr(os, 'sched_getaffinity'):
        return len(os.sched_getaffinity(0))
    return os.cpu_count() or 1

def load_expect():
    out = []
    for n, line in enumerate(open(EXPECT), 1):
        f = line.split('#')[0].split()
        if not f:
            continue
        if len(f) != 3 or f[0] not in MEMS:
            raise SystemExit("%s:%d: riga non valida" % (EXPECT, n))
        out.append((f[0], int(f[1], 16), int(f[2], 16)))
    return out

def load_sim():
    srcs = [open(os.path.join(ROOT, p)).read() for p in RTL]
    return vsim.Sim(srcs, 'snes_plus_top')

class Monitor:
    """The length of each processor cycle against sim/snes_speed.py, and no transfer while a cycle
    runs. MEMSEL and the speed come from the writes of the processor to $420D and $5F01, as they
    are at the start of the cycle."""
    def __init__(self, sim):
        self.sim, self.count, self.memsel, self.fast, self.enh, self.problem = sim, 0, 0, 0, 0, None
        self.start = (0, 0, 0)
        self.read = 0

    def look(self):
        peek = self.sim.peek
        running = peek('u_cpu.u_core.u_seq.ph')
        transfer = peek('u_cpu.dma_active') or peek('u_cpu.hd_own')
        if running and transfer:
            self.problem = "a transfer while a processor cycle runs"
        if self.count == 0:
            self.start = (self.memsel, self.fast, self.enh)
        if peek('bus_wr') and not transfer:
            address = peek('bus_addr')
            if address & 0x40FFFF == 0x00420D:
                self.memsel = peek('bus_wdata') & 1
            if address & 0x40FFFF == 0x005F01:
                wdata = peek('bus_wdata')
                self.fast = int(wdata in (1, 2))
                self.enh = int(wdata == 2)
        if running or not peek('u_cpu.halt'):
            self.count += 1
            if peek('u_cpu.c_rd'):
                self.read = 1
            if peek('u_cpu.c_cyc_end'):
                line = '%x %d %d %d %d %d %d 1 %d %d' % (peek('u_cpu.c_addr'), peek('u_cpu.c_vda'),
                                                        peek('u_cpu.c_vpa'), self.start[0], self.start[1],
                                                        self.count, self.count, self.read, self.start[2])
                self.read = 0
                self.problem = snes_speed.check_line(line)[0]
                self.count = 0

def main():
    img, labels = asm.assemble(open(PROGRAM).read())
    expect = load_expect()
    sim = load_sim()
    rom = sim.array('u_mem.u_bram.mem')
    rom[:len(img)] = list(img)
    sim.poke('mce', 1)                      # one clk is one master clock
    sim.poke('rst', 1)
    for _ in range(4):
        sim.tick()
    sim.poke('rst', 0)

    done = labels['done']
    t0 = time.time()
    cycles = 0
    hits = 0
    monitor = Monitor(sim)
    while cycles < MAX_CYCLES:
        monitor.look()
        if monitor.problem:
            print("FAIL: " + monitor.problem)
            return 1
        sim.tick()
        cycles += 1
        if sim.peek('dbg_pc') in (done, done + 2):
            hits += 1
            if hits > 8:
                break
    else:
        print("TIMEOUT: pc=%04X" % sim.peek('dbg_pc'))
        return 1
    print("programma terminato in %d cicli (%.1f s di simulazione)" % (cycles, time.time() - t0))

    arrays = {k: sim.array(v) for k, v in MEMS.items()}
    fails = 0
    for mem, addr, exp in expect:
        got = arrays[mem][addr]
        if got != exp:
            print("FAIL %s[%04X] = %02X, atteso %02X" % (mem, addr, got, exp))
            fails += 1
    print("%d/%d controlli superati" % (len(expect) - fails, len(expect)))
    if sim.peek('dbg_illegal'):
        print("FAIL: the program used an opcode that the core does not implement")
        return 1
    return 1 if fails else 0

if __name__ == '__main__':
    sys.exit(main())
