#!/usr/bin/env python3
"""bench_run.py - the benchmark ROM on the full system in Icarus Verilog (tb/tb_bench.v), with
short measurements. It checks the values and the score against the lengths of the cycles.

Use: bench_run.py [--frames N] [--measure] [--picture]
  (none)      6 runs in parallel, N = 2:
                timed1, timed2, timed3
                         the timed rows on the 65816X in 3 parts, without a picture (tb/ppu_stub.v)
                plain    some rows on a system that hides the extensions, as a SNES
                sprites  the sprite rows with the video part, around the limits of a SNES
                score    the score from results that the bench writes into the memory
  --measure   long measurements, N = 30: each row in its own run, and the table with the scores in
              build/bench/results.txt. It takes much longer
  --picture   one run of each row with the video part, N = 2: the picture of the screen in
              build/bench/full/picture.png. It takes much longer"""
import argparse, concurrent.futures, os, subprocess, sys, threading
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm, bench_rom, ppu_cmp, rom_load, run_tests

ROOT = run_tests.ROOT
BENCH = 'tb_bench'
NONE = bench_rom.NONE
ROWS = bench_rom.NAMES
SCORE_ROW = bench_rom.SCORE_ROW
TIMED = bench_rom.TIMED
ALL = 0x0FFF
# the columns of each timed row: 0 SNES, 1 accelerated, 2 extended
COLUMNS = [(0, 1), (0, 1), (0,), (0, 1), (0, 1), (0, 1), (0, 1), (2,), (2,), (0, 1), (0, 1), (0, 1)]
# the work of one unit of each row (tests/bench.asm), and the rows in KB and for one picture
WORK = [128, 128, 128, 512, 512, 64, 32, 64, 32, 1024, 128, 16]
IN_KB = (3, 4)
ONE_PICTURE = (9, 11)
# the clocks of one picture, rounded up
PICTURE_CLOCKS = 420000
# The SNES column, from the lengths of the cycles (docs/PERFORMANCE.md): one pass of a loop in master
# clocks, and 346,888 master clocks in a picture without the refresh. The work of the program around
# each unit takes a few percent, so each value is a little lower. A short run adds an error of one
# unit of work (tolerance).
EXPECTED = {            # row: lowest and highest value
    0: (148000, 162000),        # 130 clocks for a pass, in RAM
    1: (148000, 162000),        # the same in the slow ROM
    2: (180000, 198000),        # 106 clocks in the fast ROM
    3: (260, 295),              # KB: 142 clocks for 2 bytes
    4: (355, 400),              # KB: 52 clocks for a byte
    5: (61000, 70000),          # 308 clocks for a product
    6: (50000, 57000),          # 378 clocks for a division
    9: (35000, 43000),          # bytes: 8 clocks each, and the start of each transfer
    11: (950, 1200),            # changes of the matrix: about 308 clocks each
}


def tolerance(row, frames):
    """The value of one unit of work: the resolution of a measurement of `frames` pictures."""
    value = WORK[row] / frames
    if row not in ONE_PICTURE:
        value *= bench_rom.RATE
    if row in IN_KB:
        value /= 1024
    return int(value) + 1


_COMPILE_GUARD = threading.Lock()
_COMPILE_LOCKS = {}
_COMPILED_VVP = {}


def compile_bench(sources, work, stub):
    key = (tuple(sources), bool(stub))
    with _COMPILE_GUARD:
        lock = _COMPILE_LOCKS.setdefault(key, threading.Lock())
    with lock:
        cached = _COMPILED_VVP.get(key)
        if cached and os.path.exists(cached):
            return cached
        os.makedirs(work, exist_ok=True)
        vvp = os.path.abspath(os.path.join(work, BENCH + '.vvp'))
        options = []
        if stub:
            sources = [s for s in sources if not s.endswith('ppu_top.v')]
            sources = sources + [os.path.join(ROOT, 'tb', 'ppu_stub.v')]
            options = ['-DPPU_STUB']
        options += ['-I', os.path.join(ROOT, 'tb')] + run_tests.defines(sources)
        subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', BENCH, '-o', vvp] + options
                       + sources + [os.path.join(ROOT, 'tb', BENCH + '.v')], check=True, cwd=ROOT)
        _COMPILED_VVP[key] = vvp
        return vvp


def clock_limit(frames, rows, columns, timed):
    """+max for a run without the sprite rows. A program that does not end then stops after some more
    pictures than a good run needs, and not after the time limit of the simulation."""
    measurements = sum(1 for row in range(TIMED) for column in COLUMNS[row]
                       if timed and rows >> row & 1 and columns >> column & 1)
    return '+max=%d' % ((measurements * (frames + 6) + 12) * PICTURE_CLOCKS)


def simulate(rom, work, stub, sources=None, extra=(), picture=False, limit=3600):
    """Run one ROM. Return (values, found, sink), or a text with the problem. values[row][column]."""
    os.makedirs(work, exist_ok=True)
    vvp = compile_bench(sources or run_tests.sdram_sources(), work, stub)
    rom_load.write_hex(os.path.join(work, 'rom.hex'), rom_load.convert(rom)[0])
    for old in ('bench.out', 'bench.log', 'frame.out', 'picture.png'):
        if os.path.exists(os.path.join(work, old)):
            os.remove(os.path.join(work, old))
    command = [os.environ.get('VVP', 'vvp'), '-n', os.path.abspath(vvp), '+out=bench.out'] + list(extra)
    if picture:
        command.append('+picture=frame.out')
    try:
        done = subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=limit)
    except subprocess.TimeoutExpired:
        return 'the simulation did not end in %d s' % limit
    with open(os.path.join(work, 'bench.log'), 'w', newline='\n') as f:
        f.write(done.stdout)
    out = os.path.join(work, 'bench.out')
    if done.returncode != 0 or not os.path.exists(out):
        return 'the simulation failed: ' + done.stdout.strip()[-300:]
    values = [[NONE] * 3 for _ in ROWS]
    found, sink = None, None
    with open(out) as f:
        for line in f:
            word = line.split()
            if word[0] == 'found':
                found = int(word[1])
            elif word[0] == 'sink':
                sink = (int(word[1]), int(word[2]))
            else:
                values[int(word[1])][int(word[2])] = int(word[3])
    if picture:
        ppu_cmp.picture(ppu_cmp.read_dump(os.path.join(work, 'frame.out')), os.path.join(work, 'picture.png'))
    return values, found, sink


def table(values):
    """The values as lines of text."""
    show = lambda v: '-' if v == NONE else str(v)
    out = ['%-11s %9s %9s %9s' % ('test', 'SNES', 'fast', 'extended')]
    for name, row in zip(ROWS, values):
        out.append('%-11s %9s %9s %9s' % (name, show(row[0]), show(row[1]), show(row[2])))
    return out


# ---- the score alone: the bench writes the results before the program computes the score ----

def score_values():
    """Results that no run gives: low values in the SNES column (the sum of the times is then more
    than 16 bits), high ones in the others, and large values for one picture."""
    values = [[NONE] * 3 for _ in ROWS]
    for row, (extended, picture, reference) in bench_rom.SCORE.items():
        per = bench_rom.RATE if picture else 1
        values[row][0] = (reference // 20 + 7 * row) // per
        values[row][1] = (reference * (20 + row) // 10) // per
    values[7][2] = bench_rom.SCORE[5][2] * 5
    values[8][2] = bench_rom.SCORE[6][2] * 7
    return values


def poke_arguments(values, work, labels):
    os.makedirs(work, exist_ok=True)
    with open(os.path.join(work, 'poke.txt'), 'w', newline='\n') as f:
        for row in range(TIMED):
            for column in range(3):
                for byte in range(4):
                    f.write('%x %02x\n' % (0x100 + row * 12 + column * 4 + byte,
                                           (values[row][column] >> (8 * byte)) & 0xFF))
    return ['+poke=poke.txt', '+at=%x' % labels['scoring']]


# ---- the checks ----

def check_timed(result, frames, rows=ALL, columns=7):
    """The problems of the timed rows on the 65816X. rows and columns: the ones that ran."""
    if isinstance(result, str):
        return [result]
    values, found, sink = result
    problems = []
    if found != 1:
        problems.append('the program did not find the 65816X')
    ran = lambda row, column: bool(rows >> row & 1) and bool(columns >> column & 1) and column in COLUMNS[row]
    for row in range(TIMED):
        for column in range(3):
            if (values[row][column] != NONE) != ran(row, column):
                problems.append('%s, column %d: %s' % (ROWS[row], column,
                                'a value' if values[row][column] != NONE else 'no value'))
    if problems:
        return problems
    for row, (low, high) in EXPECTED.items():
        spare = tolerance(row, frames)
        if ran(row, 0) and not low - spare <= values[row][0] <= high + spare:
            problems.append('%s in SNES mode: %d, expected %d to %d' % (ROWS[row], values[row][0], low, high))
    for row in (0, 1, 3, 4, 5, 6, 10, 11):
        if ran(row, 0) and ran(row, 1) and values[row][1] < values[row][0] * 12 // 10:
            problems.append('%s: %d accelerated, %d in SNES mode' % (ROWS[row], values[row][1], values[row][0]))
    if ran(0, 0) and ran(2, 0) and not values[0][0] * 110 // 100 <= values[2][0] <= values[0][0] * 135 // 100:
        problems.append('the fast ROM gives %d, the RAM %d' % (values[2][0], values[0][0]))
    # a DMA keeps 8 master clocks for each byte in each mode
    if ran(9, 0) and ran(9, 1) and not values[9][0] <= values[9][1] <= 44700 + tolerance(9, frames):
        problems.append('DMA: %d accelerated, %d in SNES mode' % (values[9][1], values[9][0]))
    for column in (0, 1):               # HDMA on 8 channels takes time from the loop
        if ran(0, column) and ran(10, column) and not (
                values[0][column] * 80 // 100 <= values[10][column] <= values[0][column] * 96 // 100):
            problems.append('HDMA: the loop gives %d with it, %d without' % (values[10][column], values[0][column]))
    for slow, wdm in ((5, 7), (6, 8)):
        if ran(slow, 1) and ran(wdm, 2) and values[wdm][2] < values[slow][1] * 12 // 10:
            problems.append('WDM is not faster than the 5A22: %d and %d' % (values[wdm][2], values[slow][1]))
    if ran(8, 2) and sink != (0xFEDC // 0x7B, 0xFEDC % 0x7B):
        problems.append('the WDM division left %s' % (sink,))
    if rows == ALL and columns == 7:
        problems += check_score(values)
        # the SNES column is the reference of the score
        if not 920 <= values[SCORE_ROW][0] <= 1080:
            problems.append('the score of the SNES mode is %d, expected about %d'
                            % (values[SCORE_ROW][0], bench_rom.SCORE_BASE))
        if not values[SCORE_ROW][0] * 12 // 10 <= values[SCORE_ROW][1] <= values[SCORE_ROW][2]:
            problems.append('the scores do not grow: %s' % values[SCORE_ROW])
    return problems


def check_score(values):
    """The problems of row 14: each score equals the one of this file."""
    want = [bench_rom.score(values, column) for column in range(3)]
    if values[SCORE_ROW] != want:
        return ['the scores are %s, expected %s' % (values[SCORE_ROW], want)]
    return []


def check_plain(result, frames, other=None, rows=ALL, columns=7):
    """The problems of the run that hides the extensions. other: the result with the extensions."""
    if isinstance(result, str):
        return [result]
    values, found, _ = result
    problems = []
    if found != 0:
        problems.append('the program found a 65816X')
    for row in range(TIMED):
        ran = bool(rows >> row & 1) and bool(columns & 1) and 0 in COLUMNS[row]
        if values[row][1] != NONE or values[row][2] != NONE:
            problems.append('%s: a value of the 65816X' % ROWS[row])
        if (values[row][0] != NONE) != ran:
            problems.append('%s: the SNES column is wrong' % ROWS[row])
        elif ran and other is not None and not isinstance(other, str):
            with_x = other[0][row][0]
            if abs(values[row][0] - with_x) > with_x // 20 + tolerance(row, frames):
                problems.append('%s: %d here, %d with the extensions' % (ROWS[row], values[row][0], with_x))
    if not problems:
        problems += check_score(values)             # with missing rows, there is no score
        if values[SCORE_ROW][1:] != [NONE, NONE]:
            problems.append('a score of the 65816X on a SNES')
    return problems


def check_sprites(result):
    """The problems of the sprite rows."""
    if isinstance(result, str):
        return [result]
    values = result[0]
    problems = []
    if values[12][0] != 32:
        problems.append('sprites in a line: %d, expected 32' % values[12][0])
    if values[13][0] != 34:
        problems.append('tiles in a line: %d, expected 34' % values[13][0])
    return problems


def check_computed(result):
    """The problems of the score run."""
    if isinstance(result, str):
        return [result]
    values = result[0]
    if [row[:] for row in values[:TIMED]] != score_values()[:TIMED]:
        return ['the bench did not write the results']
    return check_score(values)


# the timed rows of each part: 7 measurements in each
PARTS = {'timed1': 0x00F, 'timed2': 0x0F0, 'timed3': 0xF00}
# the rows of the run without the extensions
PLAIN_ROWS = 1 << 0 | 1 << 3 | 1 << 5 | 1 << 11

RUNS = {
    'timed': dict(rom=dict(sprites=False, screen=False), stub=True),
    'plain': dict(rom=dict(sprites=False, screen=False), stub=True, extra=['+snes']),
    'sprites': dict(rom=dict(timed=False, line_range=(31, 34), tile_range=(17, 19)), stub=False),
    'score': dict(rom=dict(timed=False, sprites=False, screen=False), stub=True),
}


def merge(parts):
    """One result of the timed rows from the results of the PARTS, with the scores of this file; or
    the text of the first problem."""
    values = [[NONE] * 3 for _ in ROWS]
    found, sink = 1, None
    for name, rows in PARTS.items():
        result = parts[name]
        if isinstance(result, str):
            return '%s: %s' % (name, result)
        for row in range(TIMED):
            if rows >> row & 1:
                values[row] = result[0][row]
            elif result[0][row] != [NONE] * 3:
                return '%s: a value of %s, which is not in this part' % (name, ROWS[row])
        found &= result[1]
        if rows >> 8 & 1:
            sink = result[2]
    values[SCORE_ROW] = [bench_rom.score(values, column) for column in range(3)]
    return values, found, sink


def run(name, work, frames, text=None, sources=None, rows=ALL, columns=7, part=None):
    """One of the RUNS, in the folder work/part (part: the name of the run). text: an other source of
    the program, for the fault checks."""
    settings = dict(RUNS[name])
    text = text or bench_rom.source()
    options = settings.pop('rom')
    rom = bench_rom.build(frames, text=text, rows=rows, columns=columns, **options)
    folder = os.path.join(work, part or name)
    if name == 'score':
        settings['extra'] = poke_arguments(score_values(), folder, asm.assemble(text)[1])
    if name != 'sprites':
        settings['extra'] = settings.get('extra', []) + [
            clock_limit(frames, rows, columns, options.get('timed', True))]
    return simulate(rom, folder, sources=sources, **settings)


def measure(work, frames):
    """Each timed row in its own run, and the sprites. Return (values, problems)."""
    def one(row):
        rom = bench_rom.build(frames, sprites=False, screen=False, rows=1 << row)
        return simulate(rom, os.path.join(work, 'row%02d' % row), True, limit=3 * 3600)

    with concurrent.futures.ThreadPoolExecutor(run_tests.jobs()) as pool:
        sprites = pool.submit(run, 'sprites', work, frames)
        done = list(pool.map(one, range(TIMED)))
        done_sprites = sprites.result()
    values = [[NONE] * 3 for _ in ROWS]
    sink, found = None, 1
    failed = ['row %s: %s' % (ROWS[row], result) for row, result in enumerate(done) if isinstance(result, str)]
    if failed:
        return None, failed
    for row, result in enumerate(done):
        values[row] = result[0][row]
        found &= result[1]
        if row == 8:
            sink = result[2]
    problems = check_sprites(done_sprites)
    if not problems:
        values[12:14] = done_sprites[0][12:14]
    values[SCORE_ROW] = [bench_rom.score(values, column) for column in range(3)]
    return values, problems + check_timed((values, found, sink), frames)


def main():
    p = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    p.add_argument('--frames', type=int)
    group = p.add_mutually_exclusive_group()
    group.add_argument('--measure', action='store_true')
    group.add_argument('--picture', action='store_true')
    args = p.parse_args()
    work = os.path.join(ROOT, 'build', 'bench')
    os.makedirs(work, exist_ok=True)
    if args.measure:
        frames = args.frames or 30
        values, problems = measure(work, frames)
        if values:
            lines = ['%d pictures for each measurement, score version %d' % (frames, bench_rom.SCORE_VERSION)]
            lines += table(values)
            with open(os.path.join(work, 'results.txt'), 'w', newline='\n') as f:
                f.write('\n'.join(lines) + '\n')
            print('\n'.join(lines))
    elif args.picture:
        frames = args.frames or 2
        result = simulate(bench_rom.build(frames), os.path.join(work, 'full'), False, picture=True,
                          limit=3 * 3600)
        problems = [result] if isinstance(result, str) else (check_timed(result, frames)
                                                             + check_sprites(result))
        if not isinstance(result, str):
            print('\n'.join(table(result[0])))
    else:
        frames = args.frames or 2
        todo = [(name, 'timed', rows) for name, rows in PARTS.items()]
        todo += [('plain', 'plain', PLAIN_ROWS), ('sprites', 'sprites', ALL), ('score', 'score', ALL)]
        with concurrent.futures.ThreadPoolExecutor(run_tests.jobs()) as pool:
            jobs = {part: pool.submit(run, name, work, frames, rows=rows, part=part)
                    for part, name, rows in todo}
            done = {part: job.result() for part, job in jobs.items()}
        timed = merge(done)
        if not isinstance(timed, str):
            values = [row[:] for row in timed[0]]
            if not isinstance(done['sprites'], str):
                values[12:14] = done['sprites'][0][12:14]
            print('\n'.join(table(values)))
        problems = (check_timed(timed, frames)
                    + check_plain(done['plain'], frames, timed, rows=PLAIN_ROWS)
                    + check_sprites(done['sprites']) + check_computed(done['score']))
    for problem in problems:
        print('     ' + problem)
    print('benchmark: %s' % ('FAIL' if problems else 'PASS'))
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
