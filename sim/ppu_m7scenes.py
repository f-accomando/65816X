#!/usr/bin/env python3
"""ppu_m7scenes.py - the scenes of mode 7 (step P9): 20 directed scenes and 50 random ones, with
fixed seeds. sim/ppu_run.py writes them in build/ppu/gen/ at each run; only their CRC lists
(tests/ppu/<name>.expect) are in the repository.

The video part reads the mode 7 registers while it draws a line: the scenes change them only
outside dots 6 to 277."""
import math, os, random
import ppu_bgscenes as bg
import ppu_objscenes as obj

RANDOM_SCENES = 50
M7SEL, M7A, M7B, M7C, M7D, M7X, M7Y = 0x211A, 0x211B, 0x211C, 0x211D, 0x211E, 0x211F, 0x2120
M7HOFS, M7VOFS, MOSAIC = 0x210D, 0x210E, 0x2106


def field():
    """The video memory of a playing field: the map in the low bytes (each tile number in a block,
    with borders), the tiles in the high bytes (a number in each tile, holes, and values with bit 7)."""
    words = {}
    for ty in range(128):
        for tx in range(128):
            tile = ((tx // 2) + 7 * (ty // 2)) % 63 + 1
            if tx % 16 == 0 or ty % 16 == 0:
                tile = 64 + (tx + ty) % 4
            words[128 * ty + tx] = tile
    for tile in range(256):
        for y in range(8):
            for x in range(8):
                if tile >= 64:
                    value = 200 + (tile & 3) * 8 + ((x ^ y) & 1) * 5
                elif x == y == 0 or (x > 4 and y == tile % 8):
                    value = 0
                else:                          # a frame, a diagonal, and a body with a number
                    value = (tile * 3 + (x == 0 or y == 0) * 100 + (x == 7 - y) * 40 + x // 4 * 128) % 256
                a = 64 * tile + 8 * y + x
                words[a] = words.get(a, 0) | (value << 8)
    return words


def twice(s, register, value, line=None, dot=None):
    """The two writes of a mode 7 register."""
    s.scroll(register, value & 0xFFFF, line, dot)


def matrix(s, a, b, c, d, line=None, dot=278):
    for k, (register, value) in enumerate(((M7A, a), (M7B, b), (M7C, c), (M7D, d))):
        twice(s, register, value, line, None if line is None else dot + 2 * k)


def turned(angle, scale_x=1.0, scale_y=1.0):
    c, n = math.cos(angle), math.sin(angle)
    return (int(round(256 * c * scale_x)), int(round(256 * n * scale_x)),
            int(round(-256 * n * scale_y)), int(round(256 * c * scale_y)))


def scene(name, abcd=(256, 0, 0, 256), centre=(0, 0), scroll=(0, 0), select=0):
    s = bg.Scene(name)
    s.vram = field()
    s.cgram = bg.colours()
    s.set(0x2100, 0x0F)
    s.set(0x2105, 7)
    s.set(M7SEL, select)
    matrix(s, *abcd)
    twice(s, M7X, centre[0] & 0x1FFF)
    twice(s, M7Y, centre[1] & 0x1FFF)
    twice(s, M7HOFS, scroll[0] & 0x1FFF)
    twice(s, M7VOFS, scroll[1] & 0x1FFF)
    s.set(0x212C, 0x01)
    s.set(0x212D, 0x00)
    return s


def bands(step=14, first=13):
    return enumerate(range(first, 224, step))


def directed_scenes():
    out = [scene('m7_identity')]

    s = scene('m7_scroll', scroll=(3, 5))
    for line in range(1, 224):                        # a new scroll in each line
        twice(s, M7HOFS, (line * 5) & 0x1FFF, line, 280)
        twice(s, M7VOFS, (line // 3 - 40) & 0x1FFF, line, 300)
    out.append(s)

    out.append(scene('m7_rotate', turned(0.5), centre=(128, 112), scroll=(40, -30)))

    s = scene('m7_turning', centre=(300, 260), scroll=(172, 148))
    for line in range(1, 224, 2):                     # a new matrix in each second line
        matrix(s, *turned(line / 36.0, 0.5 + line / 150.0, 0.7 + line / 300.0), line=line)
    out.append(s)

    s = scene('m7_perspective', centre=(512, 512), scroll=(384, 288))
    for line in range(1, 224):                        # nearer lines are larger
        k = 24000 // (line + 24)
        matrix(s, k, 0, 0, k, line=line)
    out.append(s)

    for name, select in (('m7_wrap', 0x40), ('m7_empty', 0x80), ('m7_tile0', 0xC0)):
        s = scene(name, turned(0.3, 5.0, 5.0), centre=(900, 80), scroll=(772, -32), select=select)
        out.append(s)

    s = scene('m7_flips', turned(0.2), centre=(100, 90), scroll=(11, 7))
    for k, line in bands():
        s.at(line, 290, M7SEL, k % 4)
    out.append(s)

    s = scene('m7_flip_over', turned(1.1, 3.0, 3.0), centre=(40, 50), scroll=(-90, -60))
    for k, line in bands():
        s.at(line, 290, M7SEL, (k % 4) | ((k // 4) % 4) << 6)
    out.append(s)

    # the 13-bit values and the cut of scroll - centre to 10 bits and a sign
    s = scene('m7_clip', turned(0.15, 1.2, 1.1), select=0x80)
    values = (0, 1, 1023, 1024, 2047, 4095, -4096, -1, -1023, -1024, -1025, -2048, 3000, -3000, 512, -512)
    for k, line in bands(7, 3):
        twice(s, M7HOFS, values[k % 16] & 0x1FFF, line, 278)
        twice(s, M7VOFS, values[(k * 3 + 1) % 16] & 0x1FFF, line, 286)
        twice(s, M7X, values[(k * 5 + 2) % 16] & 0x1FFF, line, 294)
        twice(s, M7Y, values[(k * 7 + 3) % 16] & 0x1FFF, line, 302)
    out.append(s)

    s = scene('m7_signs', centre=(256, 256), scroll=(128, 144))   # negative and large matrix values
    values = (256, -256, 0x7FFF, -0x8000, 1, -1, 63, -63, 64, -64, 0x1234, -0x1234, 511, -511, 127, 0)
    for k, line in bands(7, 3):
        matrix(s, values[k % 16], values[(k * 3 + 5) % 16], values[(k * 5 + 2) % 16], values[(k * 7 + 9) % 16],
               line=line)
    out.append(s)

    s = scene('m7_extbg', turned(0.1), centre=(128, 112), scroll=(9, 4))
    s.set(0x2133, 0x40)
    obj.sprite_colours(s)
    obj.sprite_tiles(s, 0x6000, 0, 256)
    s.oam = obj.oam()
    s.set(0x2101, 0x03)
    for i in range(32):
        obj.sprite(s.oam, i, (61 * i) % 240, (29 * i) % 200, i, palette=i % 8, priority=i % 4, big=1)
    s.set(0x212C, 0x13)
    for k, line in bands():
        s.at(line, 290, 0x212C, (0x13, 0x03, 0x11, 0x12, 0x02, 0x10)[k % 6])
        s.at(line, 292, 0x2133, 0x40 if k % 5 else 0x00)
    s.frames, s.compare = 2, 1
    out.append(s)

    s = scene('m7_extbg_math', turned(0.4), centre=(60, 60), scroll=(0, 0))
    for register, value in ((0x2133, 0x40), (0x212C, 0x01), (0x212D, 0x02), (0x2130, 0x02), (0x2123, 0x22),
                            (0x2126, 40), (0x2127, 200), (0x212E, 0x00), (0x212F, 0x00), (0x2125, 0x20)):
        s.set(register, value)
    for k, line in bands():
        s.at(line, 290, 0x2131, (0x01, 0x41, 0x81, 0x23, 0x02, 0x00)[k % 6])
        s.at(line, 292, 0x212E, k % 4)
        s.at(line, 294, 0x212C, 1 + (k // 3) % 3)
    out.append(s)

    s = scene('m7_direct', turned(0.2, 0.8, 0.8))
    s.set(0x2133, 0x40)                               # layer 2 never has direct colour
    s.set(0x212C, 0x01)
    for k, line in bands():
        s.at(line, 290, 0x2130, k & 1)
        s.at(line, 292, 0x212C, 1 + (k // 2) % 3)
    out.append(s)

    s = scene('m7_mosaic', turned(0.35), centre=(128, 112), scroll=(5, 3))
    for k, line in bands():
        s.at(line, 290, MOSAIC, ((k % 9) << 4) | (1, 3, 2, 0)[(k // 4) % 4])
    out.append(s)

    s = scene('m7_extbg_mosaic', turned(0.25, 1.1, 0.9), scroll=(21, 13))
    s.set(0x2133, 0x40)
    s.set(0x212C, 0x03)
    for k, line in bands(7, 3):
        s.at(line, 290, MOSAIC, ((1 + k % 7) << 4) | (k % 4))
        s.at(line, 292, 0x212C, (3, 2, 1)[(k // 4) % 3])
    out.append(s)

    s = scene('m7_flip_mosaic', turned(0.2), centre=(100, 90), scroll=(11, 7))   # blocks, then mirrors
    for k, line in bands():
        s.at(line, 290, M7SEL, k % 4)
        s.at(line, 292, MOSAIC, ((2 + k % 6) << 4) | 1)
    out.append(s)

    s = scene('m7_modes', turned(0.6), centre=(128, 112))        # modes 1 and 7 in one picture
    other = bg.directed('x', 1)
    s.vram.update({0x4000 + a: w for a, w in other.vram.items() if a < 0x4000})
    s.set(0x2107, 0x40)
    s.set(0x210B, 0x05)
    s.set(0x212C, 0x01)
    for k, line in bands():
        s.at(line, 290, 0x2105, (7, 7, 1, 7, 3)[k % 5])
    out.append(s)

    s = scene('m7_sprites', turned(0.7), centre=(200, 180), scroll=(30, 20))     # sprites and windows
    obj.sprite_colours(s)
    obj.sprite_tiles(s, 0x6000, 0, 256)
    s.oam = obj.oam()
    s.set(0x2101, 0x03)
    for i in range(48):
        obj.sprite(s.oam, i, (37 * i) % 246, (23 * i) % 208, i, palette=i % 8, priority=i % 4, big=1)
    for register, value in ((0x212C, 0x11), (0x212D, 0x10), (0x2123, 0x02), (0x2125, 0x22), (0x2126, 30),
                            (0x2127, 220), (0x212E, 0x11), (0x2130, 0x02), (0x2131, 0x31)):
        s.set(register, value)
    for k, line in bands():
        s.at(line, 290, 0x212C, (0x11, 0x01, 0x10)[k % 3])
        s.at(line, 292, 0x2130, (0x02, 0x12, 0x00)[k % 3])
    s.frames, s.compare = 2, 1
    out.append(s)

    # the scroll writes of layer 1 also load the mode 7 scroll, through the latch of mode 7
    s = scene('m7_latch', turned(0.1))
    rng = random.Random(91)
    for k, line in bands(7, 3):
        s.at(line, 278, rng.choice((M7HOFS, M7VOFS)), rng.randrange(256))
        s.at(line, 280, rng.choice((0x210F, 0x2110, M7A, M7X)), rng.randrange(8))
        s.at(line, 282, rng.choice((M7HOFS, M7VOFS)), rng.randrange(8))
    out.append(s)
    return out


def random_scene(k):
    rng = random.Random(90000 + k)
    s = scene('m7_random%02d' % (k + 1))
    s.vram = {a: rng.getrandbits(16) for a in range(0x4000)}
    s.cgram = [rng.getrandbits(15) for _ in range(256)]
    s.writes, s.used, s.cursor = [], {}, 0

    def word(small):
        if small:
            return rng.choice((rng.randrange(-512, 512), rng.randrange(-64, 64), 256, -256, 0))
        return rng.getrandbits(16)

    s.set(0x2100, 0x0F)
    s.set(0x2105, 7)
    s.set(M7SEL, rng.getrandbits(8))
    small = k % 5 != 4
    matrix(s, word(small), word(small), word(small), word(small))
    for register in (M7X, M7Y, M7HOFS, M7VOFS):
        twice(s, register, rng.randrange(-300, 1300) if small else rng.getrandbits(13))
    extbg = k % 2
    s.set(0x2133, 0x40 * extbg)
    s.set(MOSAIC, (rng.randrange(4) << 4) | rng.choice((0, 0, 1, 2, 3)))
    for register in (0x212C, 0x212D, 0x2130, 0x2131, 0x2123, 0x2125, 0x2126, 0x2127, 0x212E):
        s.set(register, rng.getrandbits(8) & (0x03 if register in (0x212C, 0x212D) else 0xFF))
    s.set(0x212C, 1 + 2 * extbg)
    for _ in range(rng.choice((5, 30, 90))):
        line, dot = rng.randrange(1, 224), rng.randrange(278, 320)
        x = rng.random()
        if x < 0.35:
            twice(s, rng.choice((M7A, M7B, M7C, M7D)), word(small) & 0xFFFF, line, dot)
        elif x < 0.6:
            twice(s, rng.choice((M7X, M7Y, M7HOFS, M7VOFS)), rng.randrange(-300, 1300) & 0x1FFF, line, dot)
        elif x < 0.7:
            s.at(line, dot, M7SEL, rng.getrandbits(8))
        elif x < 0.8:
            s.at(line, dot, MOSAIC, (rng.randrange(16) << 4) | rng.randrange(4))
        elif x < 0.9:
            s.at(line, dot, rng.choice((0x212C, 0x212D)), rng.randrange(4))
        else:
            register = rng.choice((0x2130, 0x2131, 0x2132, 0x2133))
            value = rng.getrandbits(8) & 0xFB       # of $2133 only the second layer: step P10 has the rest
            s.at(line, dot, register, value & 0x40 if register == 0x2133 else value)
    return s


def generate(directory, root):
    """Write all scenes; the paths of the .scn files, the directed ones first."""
    os.makedirs(directory, exist_ok=True)
    scenes = directed_scenes() + [random_scene(k) for k in range(RANDOM_SCENES)]
    return [s.save(directory, root) for s in scenes]
