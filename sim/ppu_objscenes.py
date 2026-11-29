#!/usr/bin/env python3
"""ppu_objscenes.py - the sprite scenes of the PPU (step P6): 20 directed scenes and 30 random
ones, with fixed seeds. sim/ppu_run.py writes them in build/ppu/gen/ at each run; only their CRC
lists (tests/ppu/<name>.expect) are in the repository.

Rule of the scenes: the sprite registers ($2101 to $2103) change only in the dots 256 to 277."""
import os, random
import ppu_bgscenes as bg

RANDOM_SCENES = 30
OBJ_BASE = 0x6000                             # $2101 bits 2-0 = 3; the second table is at $7000
OBSEL = 0x03


def oam():
    """A sprite memory with all sprites below the visible lines."""
    memory = [0] * 544
    for i in range(128):
        memory[4 * i + 1] = 240
    return memory


def sprite(memory, i, x, y, tile=0, palette=0, priority=3, mirror_x=0, mirror_y=0, big=0):
    memory[4 * i:4 * i + 4] = [x & 0xFF, y & 0xFF, tile & 0xFF,
                               ((tile >> 8) & 1) | (palette << 1) | (priority << 4) | (mirror_x << 6)
                               | (mirror_y << 7)]
    shift = 2 * (i % 4)
    memory[512 + i // 4] &= ~(3 << shift)
    memory[512 + i // 4] |= (((x >> 8) & 1) | (big << 1)) << shift


def sprite_tiles(s, base, first, count):
    """4-bit tiles that show their number: a pattern with holes, different in each direction."""
    for t in range(first, first + count):
        shape = [''.join('.' if x > y and (t + x) % 3 == 0 else format((t * 5 + x + 3 * y) % 15 + 1, 'x')
                         for x in range(8)) for y in range(8)]
        rows = [[0 if c == '.' else int(c, 16) for c in line] for line in shape]
        for pair in range(2):
            for y, row in enumerate(rows):
                low = sum(((n >> (2 * pair)) & 1) << (7 - x) for x, n in enumerate(row))
                high = sum(((n >> (2 * pair + 1)) & 1) << (7 - x) for x, n in enumerate(row))
                s.vram[(base + t * 16 + 8 * pair + y) & 0x7FFF] = low | (high << 8)


def sprite_colours(s):
    for i in range(128):
        hue, step = i // 16, i % 16
        r, g, b = ((31, 8, 4), (6, 30, 8), (8, 14, 31), (31, 28, 4), (28, 6, 28), (4, 28, 28),
                   (31, 20, 8), (28, 28, 28))[hue]
        k = 6 + step * 10 // 16
        s.cgram[128 + i] = (r * k // 16) | ((g * k // 16) << 5) | ((b * k // 16) << 10)


def plain(name, obsel=OBSEL):
    """A scene with sprites only, and with the tiles of both tables."""
    s = bg.Scene(name)
    s.cgram = bg.colours()
    sprite_colours(s)
    sprite_tiles(s, OBJ_BASE, 0, 512)
    s.oam = oam()
    s.set(0x2100, 0x0F)
    s.set(0x2101, obsel)
    s.set(0x2102, 0)
    s.set(0x2103, 0)
    s.set(0x212C, 0x10)
    s.set(0x212D, 0)
    s.frames, s.compare = 2, 1
    return s


def over_background(name, mode, bgmode=None):
    """The picture of bg.directed with sprites above it (second tile table only)."""
    s = bg.directed(name, mode, bgmode=bgmode)
    sprite_colours(s)
    sprite_tiles(s, OBJ_BASE + 0x1000, 0, 256)
    s.oam = oam()
    s.set(0x2101, OBSEL)
    s.set(0x2102, 0)
    s.set(0x2103, 0)
    s.set(0x212C, 0x1F)
    s.frames, s.compare = 2, 1
    return s


def directed_scenes():
    out = []
    s = over_background('obj_basic', 1)
    for i in range(48):                       # a grid: all priorities, colour groups, and mirrors
        sprite(s.oam, i, 5 + 30 * (i % 8), 6 + 36 * (i // 8), 0x100 + 2 * (i % 8), palette=i % 8,
               priority=(i // 8) % 4, mirror_x=i & 1, mirror_y=(i >> 1) & 1, big=(i // 4) & 1)
    out.append(s)
    for code in range(8):                     # each pair of sizes, with the four mirrors
        s = plain('obj_size%d' % code, (code << 5) | OBSEL)
        for m in range(4):
            sprite(s.oam, m, 4 + 66 * m, 4, 0x021, palette=m, mirror_x=m & 1, mirror_y=m >> 1, big=1)
            sprite(s.oam, 4 + m, 4 + 66 * m, 80, 0x043, palette=4 + m, mirror_x=m & 1, mirror_y=m >> 1)
            sprite(s.oam, 8 + m, 4 + 66 * m, 140, (0x0FF, 0x1EE, 0x1FE, 0x0F7)[m], palette=m,
                   mirror_x=m >> 1, mirror_y=m & 1, big=1)       # tiles that wrap in their table
        out.append(s)

    s = plain('obj_limit32')
    for i in range(40):                       # lines 21-28: 40 sprites, the last 8 are lost
        sprite(s.oam, i, 6 * i, 20, i, palette=i % 8)
    for i in range(40, 72):                   # lines 61-68: 31 on the screen, then X = 256, then one
        sprite(s.oam, i, 7 * (i - 40), 60, i, palette=i % 8)
    sprite(s.oam, 71, 256, 60, 5)             # X = -256 counts
    sprite(s.oam, 72, 200, 60, 6, palette=3)  # the 33rd: lost
    for i in range(73, 90):                   # fully off the screen: they do not count
        sprite(s.oam, i, 300 + i, 100, i)
    for i in range(90, 122):                  # exactly 32: no flag
        sprite(s.oam, i, 8 * (i - 90), 140, i, palette=i % 8)
    out.append(s)

    s = plain('obj_limit34')
    for i in range(20):                       # 40 tile lines of 16 x 16: 6 are lost
        sprite(s.oam, i, 12 * i, 20, 2 * i, palette=i % 8, big=1)
    for i in range(20, 37):                   # exactly 34: no flag
        sprite(s.oam, i, 14 * (i - 20), 60, 2 * i, palette=i % 8, big=1)
    for i in range(37, 55):                   # columns off the left and the right edge do not count
        sprite(s.oam, i, (-12 + 3 * (i - 37)) & 0x1FF if i % 2 else 244 + (i % 5) * 3, 100, i,
               palette=i % 8, big=1, mirror_x=(i >> 2) & 1)
    sprite(s.oam, 55, 256, 140, 7, big=1)     # X = -256 counts all its columns
    for i in range(56, 73):
        sprite(s.oam, i, 13 * (i - 56), 140, 2 * i, palette=i % 8, big=1, mirror_x=i & 1)
    out.append(s)

    s = plain('obj_rotation')
    for i in range(128):                      # crowded lines: the first sprite decides the picture
        sprite(s.oam, i, (9 * i) % 240, 8 + 70 * (i % 3) + 2 * ((i // 24) % 4), 2 * i, palette=i % 8, big=1)
    for k, line in enumerate(range(13, 224, 14)):
        s.at(line, 258, 0x2102, (11 * k + 2) & 0xFF)
        s.at(line, 262, 0x2103, 0x80 if k % 4 != 3 else 0x00)
    s.set(0x2102, 100)
    s.set(0x2103, 0x80)
    out.append(s)

    s = plain('obj_edges', (2 << 5) | OBSEL)     # 8 x 8 and 64 x 64
    xs = (-64, -63, -57, -56, -9, -8, -7, -1, 0, 1, 247, 248, 249, 255, 256, 257)
    for i, x in enumerate(xs):
        sprite(s.oam, i, x & 0x1FF, 10 + 4 * i, i, palette=i % 8, big=1)
        sprite(s.oam, 16 + i, x & 0x1FF, 100 + 6 * i, i, palette=i % 8)
    for i, y in enumerate((0, 1, 200, 215, 223, 224, 225, 250, 255)):       # the wrap of Y
        sprite(s.oam, 32 + i, 20 + 25 * i, y, 0x90 + i, palette=i % 8, big=i & 1)
    out.append(s)

    s = over_background('obj_prio', 0)
    for i in range(64):                       # all priorities over all layers
        sprite(s.oam, i, (31 * i) % 250, (17 * i) % 216, 0x100 + 2 * i, palette=i % 8, priority=i % 4,
               big=1)
    s.set(0x212D, 0x1F)
    for k, line in enumerate(range(13, 224, 14)):
        s.at(line, 290, 0x2105, (1, 9, 2, 3, 4, 5, 6, 7, 0)[k % 9])
    out.append(s)

    s = plain('obj_name')
    rng = random.Random(61)
    s.vram = {a: rng.getrandbits(16) for a in range(0x8000)}
    for i in range(64):
        sprite(s.oam, i, 8 + 31 * (i % 8), 8 + 27 * (i // 8), rng.randrange(512), palette=i % 8, big=1)
    for k, line in enumerate(range(9, 224, 11)):
        s.at(line, 260, 0x2101, ((k % 3) << 5) | (k % 8) | ((k % 4) << 3))
    out.append(s)

    s = over_background('obj_blank', 1)
    for i in range(96):
        sprite(s.oam, i, (23 * i) % 256, (7 * i) % 220, 0x100 + 2 * i, palette=i % 8, big=1)
    for k, line in enumerate(range(10, 220, 6)):          # black screen around dot 0 and dot 278
        on, off = ((279, 1), (277, 279), (339, 3), (100, 200), (0, 2), (270, 0))[k % 6]
        s.at(line, on, 0x2100, 0x80)
        s.at(line + (1 if off <= on else 0), off, 0x2100, 0x0F)
    out.append(s)

    s = plain('obj_cut34', (3 << 5) | OBSEL)     # 16 x 16 and 32 x 32
    for band, (top, left) in enumerate(((30, 40), (100, -12))):
        first = 20 * band                         # 32 tile lines, then a sprite that is cut
        sprite(s.oam, first, left & 0x1FF, top, 0x40, palette=1, mirror_x=1, big=1)
        for i in range(1, 17 - band):
            sprite(s.oam, first + i, 120 + 7 * i, top, 2 * i, palette=i % 8)
    out.append(s)

    s = plain('obj_wrap')                         # the rotation starts at sprite 120 and wraps
    for k in range(48):
        sprite(s.oam, (120 + k) % 128, 5 * k, 50, k, palette=k % 8)
    s.set(0x2102, 240)
    s.set(0x2103, 0x80)
    out.append(s)

    # writes of the memories in a black screen inside a line, with the values that are there
    s = plain('obj_midwrite')
    for i in range(64):
        sprite(s.oam, i, (29 * i) % 250, (13 * i) % 200, i, palette=i % 8, big=i & 1)
    s.set(0x2115, 0x80)
    for k, line in enumerate(range(12, 204, 8)):
        s.at(line - 1, 258, 0x2102, 0)            # the sprite memory address of the next writes
        s.at(line - 1, 260, 0x2103, 0)
        s.at(line, 10, 0x2100, 0x80)              # the choice goes on: it meets the writes
        for n in range(180):                      # the word writes fall on even and on odd dots
            s.at(line, 12 + (k & 1) + n, 0x2104, s.oam[n])
        s.at(line, 200, 0x2100, 0x0F)
        address = OBJ_BASE + 16 * (k % 32)
        s.at(line, 279, 0x2100, 0x80)             # the fetch goes on: it meets the writes
        s.at(line, 280, 0x2116, address & 0xFF)
        s.at(line, 281, 0x2117, address >> 8)
        for n in range(20):                       # one write in each dot
            s.at(line, 282 + 2 * n, 0x2118, s.vram[address + n] & 0xFF)
            s.at(line, 283 + 2 * n, 0x2119, s.vram[address + n] >> 8)
        s.at(line, 330, 0x2100, 0x0F)
    out.append(s)

    # the sprite memory written through the bus in the vertical blank
    s = plain('obj_bus')
    memory = oam()
    for i in range(128):
        sprite(memory, i, (19 * i) % 256, (11 * i) % 224, i, palette=i % 8, big=i & 1)
    sprite(memory, 3, 300, 40, 3, big=1)
    slot = 226 * 2 * bg.DOTS
    for register, data in [(0x2102, 0), (0x2103, 0)] + [(0x2104, b) for b in memory]:
        s.at(slot // (2 * bg.DOTS), slot % (2 * bg.DOTS) // 2, register, data)
        slot += 1
    out.append(s)
    return out


def random_scene(k):
    rng = random.Random(60000 + k)
    s = bg.Scene('obj_random%02d' % (k + 1))
    s.vram = {a: 0 if rng.random() < 0.2 else rng.getrandbits(16) for a in range(0x8000)}
    s.cgram = [rng.getrandbits(15) for _ in range(256)]
    s.oam = oam()
    rows = [rng.randrange(256) for _ in range(rng.randrange(1, 6))]
    crowd = rng.choice((0.3, 0.7, 0.95))                      # some scenes pass the limits often
    for i in range(128):
        x = rng.choice((rng.randrange(512), rng.randrange(256), (rng.randrange(-70, 12)) & 0x1FF,
                        rng.randrange(240, 270), 256))
        y = (rng.choice(rows) + rng.randrange(-12, 12)) & 0xFF if rng.random() < crowd else rng.randrange(256)
        sprite(s.oam, i, x, y, rng.randrange(512), palette=rng.randrange(8), priority=rng.randrange(4),
               mirror_x=rng.randrange(2), mirror_y=rng.randrange(2), big=int(rng.random() < 0.4))
    mode = k % 7

    def fetch_value(register):
        if register == 0x2105:
            return (rng.getrandbits(8) & 0xF8) | mode
        return rng.getrandbits(8)

    s.set(0x2100, 0x0F)
    s.set(0x2101, rng.getrandbits(8))
    s.set(0x2102, rng.getrandbits(8))
    s.set(0x2103, rng.choice((0, 0x80)))
    for register in (0x2105, 0x2107, 0x2108, 0x2109, 0x210A, 0x210B, 0x210C):
        s.set(register, fetch_value(register))
    for n in range(4):
        s.scroll(0x210D + 2 * n, rng.getrandbits(10))
        s.scroll(0x210E + 2 * n, rng.getrandbits(10))
    s.set(0x212C, 0x10 | (rng.randrange(16) if k % 3 else 0))
    s.set(0x212D, rng.randrange(32))
    for _ in range(40):                       # sprite registers: the dots 256 to 277
        line, dot = rng.randrange(0, 224), rng.randrange(256, 276)
        register = rng.choice((0x2101, 0x2102, 0x2103))
        s.at(line, dot, register, rng.getrandbits(8) if register != 0x2103 else rng.choice((0, 1, 0x80, 0x81)))
    for _ in range(60):                       # the screens, the black screen, and colours: anywhere
        line, dot = rng.randrange(0, 224), rng.randrange(0, 330)
        x = rng.random()
        if x < 0.4:
            s.at(line, dot, rng.choice((0x212C, 0x212D)), rng.randrange(32) | (0x10 if x < 0.3 else 0))
        elif x < 0.65:
            black = rng.random() < 0.35
            s.at(line, dot, 0x2100, rng.randrange(16) | (0x80 if black else 0))
            if black:
                s.at(min(line + rng.randrange(3), 225), rng.randrange(0, 330), 0x2100, 0x0F)
        else:
            s.at(line, dot, 0x2121, rng.randrange(256))
            s.at(line, dot + 1, 0x2122, rng.getrandbits(8))
            s.at(line, dot + 2, 0x2122, rng.getrandbits(8))
    for line, dot, register, _ in s.writes:   # the rules of the scenes
        assert not (0x2101 <= register <= 0x2103 and line and not 256 <= dot < 278), (s.name, line, dot)
        assert not (0x2105 <= register <= 0x2114 and 1 <= line <= 224 and 6 <= dot < 278), (s.name, line, dot)
    return s


def generate(directory, root):
    """Write all scenes; the paths of the .scn files, the directed ones first."""
    os.makedirs(directory, exist_ok=True)
    scenes = directed_scenes() + [random_scene(k) for k in range(RANDOM_SCENES)]
    return [s.save(directory, root) for s in scenes]
