#!/usr/bin/env python3
"""ppu_sys.py - one picture of the whole system against the model (PPU step P15).

tests/ppu_demo.asm runs on the system in Icarus Verilog (tb/tb_hdma.v). It loads the video
memories with DMA, and shows mode 1 with sprites, windows, colour math, and HDMA. The picture of
frame 2 must equal the picture that sim/ppu_ref.py makes from the recorded writes of $21xx. The
HDMA writes and registers must equal sim/hdma_ref.py. The picture is in build/ppu-sys/.
This script makes the graphics, with a fixed seed."""
import math, os, random, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm, hdma_run, rom_load, run_tests, snes_speed

ROOT = run_tests.ROOT


def tiles(rng, count, planes):
    """The bytes of tiles with a frame and a pattern, so that the picture can be read."""
    out = []
    for n in range(count):
        colour = 1 + n % ((1 << planes) - 1)
        shape = rng.randrange(4)
        rows = []
        for y in range(8):
            row = []
            for x in range(8):
                if shape == 0:
                    inside = x in (0, 7) or y in (0, 7)
                elif shape == 1:
                    inside = (x - 3.5) ** 2 + (y - 3.5) ** 2 < 12
                elif shape == 2:
                    inside = (x + y) % 4 < 2
                else:
                    inside = rng.random() < 0.4
                row.append(colour if inside else 0)
            rows.append(row)
        for pair in range(0, planes, 2):
            for row in rows:
                for plane in (pair, pair + 1):
                    out.append(sum(((row[x] >> plane) & 1) << (7 - x) for x in range(8)))
    return out


def words_to_bytes(words):
    return [b for w in words for b in (w & 0xFF, w >> 8)]


def ramp(red, green, blue):
    """16 colours from dark to the given one (each part 0 to 31)."""
    return [(red * k // 15) | ((green * k // 15) << 5) | ((blue * k // 15) << 10) for k in range(16)]


def graphics():
    """{offset in the image: bytes}: the memories and the HDMA tables."""
    rng = random.Random(1500)
    vram = bytearray(0x8000)

    def place(word, data):
        vram[2 * word:2 * word + len(data)] = bytes(data)

    place(0x0000, [0] * 32 + tiles(rng, 127, 4))        # tile 0 of layer 1 is empty
    place(0x1000, tiles(rng, 128, 4))
    place(0x2000, tiles(rng, 256, 4))
    place(0x3000, [0] * 16 + tiles(rng, 127, 2))
    # maps of 32 x 32 entries: tile, palette, priority, mirrors
    # layer 1: blocks of 4 x 4 tiles with holes; layer 2: bands; layer 3: two lines at the top
    place(0x3800, words_to_bytes([(1 + (x + 5 * y) % 127) | ((1 + (x // 4) % 2) << 10) | (rng.randrange(4) << 14)
                                  if (x // 4 + y // 4) % 3 == 0 else 0
                                  for y in range(32) for x in range(32)]))
    place(0x3C00, words_to_bytes([(y // 4 * 7 + x % 3) % 128 | ((3 + (y // 6) % 2) << 10)
                                  for y in range(32) for x in range(32)]))
    place(0x3400, words_to_bytes([(1 + rng.randrange(127)) | (6 << 10) | (1 << 13) if y in (2, 3) and 4 <= x < 28 else 0
                                  for y in range(32) for x in range(32)]))
    palette = [0] * 256
    for group, colour in enumerate(((10, 10, 10), (6, 31, 10), (31, 22, 4), (8, 12, 22), (18, 8, 22),
                                    (20, 20, 20), (20, 20, 20), (20, 20, 20), (31, 6, 6), (31, 31, 8),
                                    (8, 31, 31), (31, 12, 31), (31, 31, 31), (31, 18, 6), (12, 31, 6),
                                    (14, 18, 31))):
        palette[16 * group:16 * group + 16] = ramp(*colour)
    palette[0] = 0x1000                                  # the backdrop: dark blue
    palette[25:28] = [0x7FFF, 0x03FF, 0x7FE0]            # layer 3: white, yellow, cyan
    colours = words_to_bytes(palette)
    low, high = [], [0] * 32
    for n in range(128):
        if n < 40:                                       # a ring of sprites, some of them large
            x = int(120 + 100 * math.cos(n * math.pi / 20))
            y = int(104 + 88 * math.sin(n * math.pi / 20))
            low += [x, y, rng.randrange(256), ((n % 8) << 1) | ((n % 4) << 4) | (rng.randrange(4) << 6)]
            high[n // 4] |= (2 if n % 5 == 0 else 0) << (2 * (n % 4))
        else:
            low += [0, 240, 0, 0]                        # below the picture
    window, fixed, scroll = [], [], []
    rows = []
    for line in range(224):
        d = line - 112
        r = int(math.sqrt(max(0, 90 * 90 - d * d)))
        rows.append((128 - r, 127 + r) if r else (1, 0))
    for start in range(0, 224, 100):                    # entries that send in each line
        part = rows[start:start + 100]
        window += [0x80 | len(part)] + [v for pair in part for v in pair]
    window += [0]
    for k in range(28):                                 # 8 lines for each value of blue
        fixed += [8, 0x80 | k]
    fixed += [0]
    for start in range(0, 224, 112):
        part = range(start, start + 112)
        scroll += [0x80 | 112]
        for line in part:
            x = int(12 * math.sin(line / 9.0)) & 0x3FF
            scroll += [x & 0xFF, x >> 8]
    scroll += [0]
    return {0x8000: vram, 0x4000: colours, 0x4200: low + high, 0x1000: window, 0x1800: fixed, 0x2000: scroll}


def image():
    code = bytearray(asm.assemble(open(os.path.join(ROOT, 'tests', 'ppu_demo.asm'), encoding='utf-8').read())[0])
    for offset, block in graphics().items():
        assert not any(code[offset:offset + len(block)]), 'two blocks at %04X' % offset
        code[offset:offset + len(block)] = bytes(block)
    return bytes(code)


# the registers of the channels that the program writes: the model starts with them
def channels():
    out = [hdma_run.channel(n, 0, 0, 0) for n in range(8)]
    # $43x5-$43x6 of a direct channel are never written: unknown (-1) in the bench and here
    out[1] = hdma_run.channel(1, 0x01, 0x26, 0x9000, das=-1)
    out[2] = hdma_run.channel(2, 0x00, 0x32, 0x9800, das=-1)
    out[3] = hdma_run.channel(3, 0x02, 0x0F, 0xA000, das=-1)
    return out


def check(sources, work):
    """The problems of the picture and of the HDMA."""
    vvp = hdma_run.compile_bench(sources, work)
    rom = image()
    rom_load.write_hex(os.path.join(work, 'rom.hex'), rom)
    for old in ('hdma.log', 'frame.out', 'picture.png'):
        if os.path.exists(os.path.join(work, old)):
            os.remove(os.path.join(work, old))
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', os.path.abspath(vvp),
                           '+frames=%d' % hdma_run.FRAMES, '+out=hdma.log', '+pic=frame.out',
                           '+speed=speed.txt'],
                          cwd=work, capture_output=True, text=True, timeout=1800)
    if done.returncode != 0 or not os.path.exists(os.path.join(work, 'frame.out')):
        return ['the simulation failed: ' + done.stdout.strip()[-300:]]
    log, order = hdma_run.read_log(os.path.join(work, 'hdma.log'))
    problems = []
    # only the channels 1 to 3 have registers that the model can know
    log['R'] = [r for r in log['R'] if r[0] in (1, 2, 3)]
    problems += hdma_run.check_model(rom, channels(), log, order)
    problems += hdma_run.check_picture(log, os.path.join(work, 'frame.out'), work)
    wrong = snes_speed.problem(os.path.join(work, 'speed.txt'), bool(run_tests.defines(sources)))
    if wrong:
        problems.append(wrong)
    moved = len(log['G'])
    if moved != 0x8000 + 0x200 + 0x220:
        problems.append('the DMA moved %d bytes' % moved)
    return problems


def main():
    work = os.path.join(ROOT, 'build', 'ppu-sys')
    os.makedirs(work, exist_ok=True)
    problems = check(run_tests.sdram_sources(), work)
    for problem in problems:
        print('     ' + problem)
    print('PPU system picture: %s (picture in build/ppu-sys/picture.png)' % ('FAIL' if problems else 'PASS'))
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
