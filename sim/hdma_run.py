#!/usr/bin/env python3
"""hdma_run.py - the HDMA of the full system against the reference model (sim/hdma_ref.py).

Each case is a program that the processor runs on the system (tb/tb_hdma.v, in Icarus Verilog):
  picture     HDMA changes the scroll and the fixed colour. The picture must equal the picture that
              sim/ppu_ref.py makes from the recorded writes.
  pause       a long general transfer on another channel: it must arrive whole, around the HDMA
  conflict    a long general transfer on an HDMA channel: it must end early
  sparse      the case "pause" with a pulse of mce in 3 of 4 clks, at random
  random<n>   random registers, tables, and changes of $420C, with fixed seeds
In each case, each write of the HDMA and the registers $43x5-$43x6 and $43x8-$43xA must equal the
model. Option: names of cases (without them, all cases)."""
import os, random, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm, hdma_ref, ppu_cmp, ppu_ref, rom_load, run_tests

ROOT = run_tests.ROOT
BENCH = 'tb_hdma'
RANDOM_CASES = 8
FRAMES = 2                      # the last frame of a case; the first one after reset is 0
STUB_FRAMES = 1                 # without the picture part: the fault checks
UNIT = hdma_ref.UNIT_LEN


def lda_sta(value, address):
    return ['        LDA #$%02X' % (value & 0xFF), '        STA $%04X' % address]


def delay(name, count):
    return ['        LDY #$%04X' % count, '%s: DEY' % name, '        BNE %s' % name]


def channel(n, dmap, bbad, a1t, a1b=0, das=0, dasb=0, a2a=0, ntrl=0):
    return {'dmap': dmap, 'bbad': bbad, 'a1t': a1t, 'a1b': a1b, 'das': das, 'dasb': dasb,
            'a2a': a2a, 'ntrl': ntrl}


def channel_code(n, c):
    base = 0x4300 + 16 * n
    values = (c['dmap'], c['bbad'], c['a1t'], c['a1t'] >> 8, c['a1b'], c['das'], c['das'] >> 8, c['dasb'],
              c['a2a'], c['a2a'] >> 8, c['ntrl'])
    out = []
    for k, value in enumerate(values):
        out += lda_sta(value, base + k)
    return out


def build(body, channels, data):
    """The 64 KB image: the program of "body" after the common start, and the blocks of data
    {offset in the image: bytes}."""
    lines = ['        .org $8000', 'reset:  CLC', '        XCE', '        SEP #$20', '        REP #$10']
    for n, c in enumerate(channels):
        lines += channel_code(n, c)
    lines += body + ['        STP', '        .org $FFFC', '        .word reset']
    image = bytearray(asm.assemble('\n'.join(lines) + '\n')[0])
    assert not any(image[0x0F00:0x1000]), 'the program is too near the tables'
    for offset, block in data.items():
        assert not any(image[offset:offset + len(block)]), 'two blocks at %04X' % offset
        image[offset:offset + len(block)] = bytes(block)
    return bytes(image)


# ---- the picture case ----

# registers written and read back; $43xB and $43xF are one byte
REGISTERS = ((0x7, 0x12), (0x8, 0x34), (0x9, 0x56), (0xA, 0x78), (0xB, 0x9A), (0xF, 0xBC))
READ_BACK = [0x12, 0x34, 0x56, 0x78, 0xBC, 0xBC]

def picture_case():
    rng = random.Random(1201)
    body = lda_sta(0x80, 0x2100) + lda_sta(0x00, 0x2105) + lda_sta(0x00, 0x2107) + lda_sta(0x01, 0x210B)
    body += lda_sta(0x00, 0x2121)
    for colour in (0x2000, 0x7FFF, 0x03E0, 0x001F):
        body += lda_sta(colour, 0x2122) + lda_sta(colour >> 8, 0x2122)
    body += lda_sta(0x80, 0x2115) + lda_sta(0x00, 0x2116) + lda_sta(0x10, 0x2117)
    for row in (0, 0, 0xFF, 0x81, 0x99, 0x81, 0x81, 0xFF, 0x00, 0, 0, 0, 0, 0, 0, 0):   # tiles 0 and 1
        body += lda_sta(row, 0x2118) + lda_sta(row >> 4, 0x2119)
    body += lda_sta(0x00, 0x2116) + lda_sta(0x00, 0x2117)
    body += ['        LDX #$0400', 'map:    TXA', '        AND #$01', '        STA $2118',
             '        LDA #$00', '        STA $2119', '        DEX', '        BNE map']
    # $43x7-$43xB and $43xF of a channel that stays off, read back to the WRAM port
    for register, value in REGISTERS:
        body += lda_sta(value, 0x4330 + register)
    for register, _ in REGISTERS:
        body += ['        LDA $%04X' % (0x4330 + register), '        STA $2180']
    body += lda_sta(0x01, 0x212C) + lda_sta(0x00, 0x2130) + lda_sta(0x21, 0x2131) + lda_sta(0xE0, 0x2132)
    body += lda_sta(0x0F, 0x2100) + lda_sta(0x06, 0x420C)
    # channel 1: BG1HOFS, two bytes to one register; direct, with single and repeated entries
    scroll = []
    for k in range(14):
        if k % 2:
            scroll += [0x8C] + [b for line in range(12) for b in ((3 * line + k) & 0xFF, 0)]
        else:
            scroll += [9, rng.randrange(256), 0]
    scroll += [0]
    # channel 2: the fixed colour, one byte; indirect, with data in the second bank
    colours = bytes(rng.choice((0x20, 0x40, 0x80)) | rng.randrange(32) for _ in range(512))
    table = []
    for k in range(24):
        count = (0x87, 0x05, 0x01, 0x8B)[k % 4]
        pointer = 0x8000 + 17 * k
        table += [count, pointer & 0xFF, pointer >> 8]
    table += [0]
    channels = [channel(n, 0, 0x7F, 0x9000) for n in range(8)]
    # $43x8-$43xA: the start of the table, and 1 line, for the part of frame 0 after the enable
    channels[1] = channel(1, 0x02, 0x0D, 0x9000, a2a=0x9000, ntrl=1)
    channels[2] = channel(2, 0x40, 0x32, 0x9800, das=0x8000, dasb=1, a2a=0x9800, ntrl=1)
    image = build(body, channels, {0x1000: scroll, 0x1800: table, 0x8000: colours})
    # the program then writes these registers of channel 3, which the model starts with
    channels[3].update(dasb=0x12, a2a=0x5634, ntrl=0x78)
    return image, channels


# ---- general transfers beside the HDMA ----

def transfer_case(shared):
    rng = random.Random(1202)
    source = bytes(rng.randrange(256) for _ in range(3000))
    table = [0x83] + [rng.randrange(256) for _ in range(6)]
    table = (table * 60)[:60 * len(table)] + [0]
    channels = [channel(n, 0, 0x7F, 0x9000) for n in range(8)]
    channels[0] = channel(0, 0x01, 0x0D, 0x9000, a2a=0x9000, ntrl=1)
    body = lda_sta(0x80, 0x2100) + lda_sta(0x00, 0x2181) + lda_sta(0x10, 0x2182) + lda_sta(0x00, 0x2183)
    body += lda_sta(0x01, 0x420C)
    # the transfer starts after the HDMA of line 0 has set up its channel
    body += delay('wait', 0x0200)
    n = 0 if shared else 7
    base = 0x4300 + 16 * n
    body += lda_sta(0x00, base) + lda_sta(0x80, base + 1) + ['        LDX #$C000', '        STX $%04X' % (base + 2)]
    body += lda_sta(0x00, base + 4) + ['        LDX #$%04X' % len(source), '        STX $%04X' % (base + 5)]
    body += lda_sta(1 << n, 0x420B)
    body += lda_sta(0x5A, 0x2180)              # one more byte: the program goes on after the transfer
    return build(body, channels, {0x1000: table, 0x4000: source}), channels, source


# ---- random cases ----

def random_table(rng, c, size):
    out = []
    while len(out) < size - 140:
        pick = rng.randrange(40)
        count = 0 if pick == 0 else 0x80 if pick == 1 else rng.randrange(1, 12) if pick < 22 else \
            0x80 + rng.randrange(1, 12) if pick < 38 else rng.randrange(256)
        out.append(count)
        if count == 0:
            out += [rng.randrange(256), rng.randrange(256)]       # the pointer of an indirect end
        elif c['dmap'] & 0x40:
            pointer = rng.randrange(0xC000, 0xDF00) if c['dasb'] == 0 else rng.randrange(0x8000, 0xFE00)
            out += [pointer & 0xFF, pointer >> 8]
        else:
            lines = (count & 0x7F or 128) if count & 0x80 else 1
            out += [rng.randrange(256) for _ in range(min(lines * UNIT[c['dmap'] & 7], 120))]
    return out + [0] * (size - len(out))


def random_case(k):
    rng = random.Random(1210 + k)
    channels, data = [], {}
    for n in range(8):
        indirect = rng.randrange(2)
        if rng.randrange(6) == 0:               # from the product $2134-$2135 to the A bus
            dmap, bbad = 0x80 | (indirect << 6) | rng.choice((0, 1, 2, 5, 6)), 0x34
        else:
            dmap, bbad = (indirect << 6) | rng.randrange(8) | rng.choice((0, 0, 0x18)), rng.randrange(0x7C)
        base = 0x9000 + 0x600 * n
        c = channel(n, dmap, bbad, base + rng.randrange(8), das=rng.randrange(0x8000, 0xDF00),
                    dasb=rng.randrange(2) if dmap & 0x40 else 0, a2a=base + rng.choice((0, 0, rng.randrange(0x100))),
                    ntrl=rng.choice((1, 2, 0x83, rng.randrange(256))))
        channels.append(c)
        table = random_table(rng, c, 0x5F0)
        data[base - 0x8000 + 8] = table[8:]
        data[base - 0x8000] = table[:8] if any(table[:8]) else [1] * 8
    data[0x4000] = [rng.randrange(1, 256) for _ in range(0x2000)]
    data[0x8000] = [rng.randrange(256) for _ in range(0x8000)]
    body = lda_sta(0x80, 0x2100) + lda_sta(0x34, 0x211B) + lda_sta(0x12, 0x211B) + lda_sta(0x57, 0x211C)
    masks = [rng.choice((0xFF, 1 << rng.randrange(8), rng.randrange(256))) if k % 4 else rng.randrange(256)]
    for step in range(26):
        body += lda_sta(masks[-1], 0x420C) + delay('d%d' % step, rng.choice((rng.randrange(1, 400),
                                                                           rng.randrange(1000, 8000))))
        masks.append(rng.choice((0xFF, 0x00, rng.randrange(256), rng.randrange(256),
                                 masks[-1] ^ (1 << rng.randrange(8)))))
    return build(body, channels, data), channels


# ---- running and checking ----

def compile_bench(sources, work, stub=False):
    """stub: tb/ppu_stub.v in the place of the video part, for a run without a picture."""
    os.makedirs(work, exist_ok=True)
    vvp = os.path.join(work, BENCH + '.vvp')
    options = []
    if stub:
        # the timing unit of the video part stays; the other files of it are not used
        sources = [s for s in sources if not s.endswith('ppu_top.v')] + [os.path.join(ROOT, 'tb', 'ppu_stub.v')]
        options = ['-DPPU_STUB']
    options += ['-I', os.path.join(ROOT, 'tb')] + run_tests.defines(sources)
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', BENCH, '-o', vvp] + options
                   + sources + [os.path.join(ROOT, 'tb', BENCH + '.v')], check=True, cwd=ROOT)
    return vvp


def read_log(path):
    log = {key: [] for key in 'FLHIGWRED'}
    order = []
    with open(path) as f:
        for line in f:
            words = line.split()
            values = tuple(int(w) if w.isdigit() else -1 for w in words[1:])   # -1: unknown (x)
            log[words[0]].append(values)
            order.append((words[0], values))
    return log, order


def check_model(image, channels, log, order):
    """The problems of the HDMA writes and of the final registers against the model."""
    product = (0x1234 * 0x57) & 0xFFFFFF

    # outside the ROM and the product, a wrong table address of a random case can point anywhere:
    # the model takes the byte that the circuit read at the same address, in the same order
    other = {}
    for a, d in log['I']:
        other.setdefault(a, []).append(d)
    unread = []

    def read(a):
        if a in (0x002134, 0x002135, 0x002136):
            return (product >> (8 * (a - 0x002134))) & 0xFF
        if a & 0x8000 and a >> 16 < 2:
            return image[((a >> 16) << 15) | (a & 0x7FFF)]
        if other.get(a):
            return other[a].pop(0) & 0xFF
        unread.append(a)
        return 0

    model = hdma_ref.Hdma([dict(c) for c in channels])
    writes, where, works = [], [0, 0], []

    def write(a, d):
        writes.append((where[0], where[1], a, d, model.clock))

    problems = []
    for key, values in order:
        if key == 'F':
            model.frame_start(values[1], read)
        elif key == 'L':
            where[0], where[1] = values[0], values[1]
            model.line(values[2], read, write)
        else:
            continue
        if model.clocks:
            works.append(model.clocks)
    if unread:
        problems.append('the model reads %06X, which the circuit did not read' % unread[0])
    # a long work can end in the next line, before the picture starts
    got = [(f, v if h >= 278 else (v - 1), a, d, t) for f, v, a, d, h, t in log['H']]
    early = [(f, v, h) for f, v, _, _, h, _ in log['H'] if 22 <= h < 278]
    if early:
        problems.append('an HDMA write inside the picture: %s' % early[:3])
    times = [clocks for _, _, clocks in log['D']]
    if times != works[:len(times)] or len(works) - len(times) > 1:
        first = next((i for i, (a, b) in enumerate(zip(times, works)) if a != b), min(len(times), len(works)))
        problems.append('HDMA times differ at work %d of %d (model %d): circuit %s, model %s'
                        % (first, len(times), len(works), times[first:first + 4], works[first:first + 4]))
    if got != writes:
        first = next((i for i, (a, b) in enumerate(zip(got, writes)) if a != b), min(len(got), len(writes)))
        problems.append('HDMA writes differ at %d of %d (model %d): circuit %s, model %s'
                        % (first, len(got), len(writes), got[first:first + 3], writes[first:first + 3]))
    for n, a2a, das, ntrl in log['R']:
        c = model.ch[n]
        if (a2a, das, ntrl) != (c['a2a'], c['das'], c['ntrl']):
            problems.append('registers of channel %d: circuit %04X %04X %02X, model %04X %04X %02X'
                            % (n, a2a, das, ntrl, c['a2a'], c['das'], c['ntrl']))
    return problems


def check_picture(log, picture, work):
    per_frame = {}
    for frame, v, h, a, d in log['W']:
        per_frame.setdefault(frame, []).append((v, h, a, d))
    scene = {'loads': {}, 'writes': [], 'frames_writes': per_frame, 'region': 'ntsc', 'compare': FRAMES,
             'frames': FRAMES + 1}
    model = [line.split() for line in ppu_ref.render(scene)]
    got = ppu_cmp.read_dump(picture)
    cut = lambda rows: [[value.split(':')[:2] for value in row] for row in rows]
    ppu_cmp.picture(got, os.path.join(work, 'picture.png'))
    wrong = [(x // 2, y) for y, (a, b) in enumerate(zip(cut(got), cut(model))) for x in range(len(a)) if a[x] != b[x]]
    different = len({value.split(':')[0] for row in got for value in row})
    problems = []
    if wrong or len(got) != len(model):
        problems.append('%d pixels differ from the model, first %s' % (len(wrong), wrong[:4]))
    if different < 40:
        problems.append('the picture has only %d colours' % different)
    return problems


def run_case(name, vvp, work, picture=True):
    """The problems of one case."""
    folder = os.path.join(work, name)
    os.makedirs(folder, exist_ok=True)
    source = None
    if name == 'picture':
        image, channels = picture_case()
    elif name in ('pause', 'conflict', 'sparse'):
        image, channels, source = transfer_case(name == 'conflict')
    else:
        image, channels = random_case(int(name[6:]))
    rom_load.write_hex(os.path.join(folder, 'rom.hex'), image)
    for old in ('hdma.log', 'frame.out'):
        if os.path.exists(os.path.join(folder, old)):
            os.remove(os.path.join(folder, old))
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', os.path.abspath(vvp), '+frames=%d' % (FRAMES if picture else STUB_FRAMES),
                           '+out=hdma.log', '+pic=frame.out', '+pattern=%d' % (name == 'sparse')], cwd=folder, capture_output=True, text=True,
                          timeout=1800)
    if done.returncode != 0 or not os.path.exists(os.path.join(folder, 'frame.out')):
        return ['the simulation failed: ' + done.stdout.strip()[-300:]]
    log, order = read_log(os.path.join(folder, 'hdma.log'))
    if source is None:
        problems = check_model(image, channels, log, order)
        if len(log['H']) < 200:
            problems.append('only %d HDMA writes' % len(log['H']))
        if name == 'picture':
            back = [d for _, _, _, a, d in log['W'] if a == 0x2180]
            if back != READ_BACK:
                problems.append('$43x7-$43xF read back as %s' % back)
            if picture:
                problems += check_picture(log, os.path.join(folder, 'frame.out'), folder)
        return problems
    problems = []
    moved = [d for _, a, d in log['G']]
    last_g = max((i for i, (key, _) in enumerate(order) if key == 'G'), default=-1)
    first_g = next((i for i, (key, _) in enumerate(order) if key == 'G'), len(order))
    hdma_between = any(key == 'H' for key, _ in order[first_g:last_g])
    after = [d for _, _, _, a, d in log['W'] if a == 0x2180 and d == 0x5A]
    if log['E'] != [(0,)]:
        problems.append('general transfers still pending: %s' % log['E'])
    if not after:
        problems.append('the program did not go on after the transfer')
    if name in ('pause', 'sparse'):
        if moved != list(source):
            problems.append('the transfer moved %d bytes of %d, or in another order' % (len(moved), len(source)))
        if not hdma_between:
            problems.append('no HDMA write inside the transfer: the case tests nothing')
    else:
        if not 0 < len(moved) < len(source) or moved != list(source[:len(moved)]):
            problems.append('a transfer on an HDMA channel moved %d bytes of %d' % (len(moved), len(source)))
    return problems


CASES = ['picture', 'pause', 'conflict', 'sparse'] + ['random%d' % k for k in range(RANDOM_CASES)]


def run(sources, work, cases=CASES, report=None, stop=False, stub=False):
    """Run the cases; return the number of cases with problems. stop: end at the first one."""
    vvp = compile_bench(sources, work, stub)
    bad = 0
    if stop:
        for name in cases:
            if run_case(name, vvp, work, not stub):
                return 1
        return 0
    with ThreadPoolExecutor(max_workers=run_tests.jobs()) as pool:
        for name, problems in zip(cases, pool.map(lambda n: run_case(n, vvp, work, not stub), cases)):
            bad += bool(problems)
            if report:
                report('%s %s' % ('FAIL' if problems else 'PASS', name))
                for problem in problems:
                    report('     ' + problem)
    return bad


def main():
    cases = sys.argv[1:] or CASES
    unknown = [c for c in cases if c not in CASES]
    if unknown:
        raise SystemExit('unknown cases: ' + ' '.join(unknown))
    sources = [os.path.join(ROOT, p) for p in run_tests.RTL]
    bad = run(sources, os.path.join(ROOT, 'build', 'hdma'), cases, report=lambda s: print(s, flush=True))
    print('HDMA: %d of %d cases with differences' % (bad, len(cases)))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
