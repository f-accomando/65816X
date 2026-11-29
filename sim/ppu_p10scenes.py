#!/usr/bin/env python3
"""ppu_p10scenes.py - the scenes of the screen settings $2133 (step P10): overscan, interlace,
sprite interlace, and pseudo high resolution; 18 directed scenes and 30 random ones, with fixed
seeds. sim/ppu_run.py writes them in build/ppu/gen/ at each run; only their CRC lists
(tests/ppu/<name>.expect) are in the repository.

The scenes change overscan and screen interlace only in line 0, the other bits of $2133 only
outside the dots 6 to 277, and $2101 only in the dots 256 to 277. A scene with interlace compares one field: frame 0 is field 0, and
frame 1 is field 1."""
import os, random
import ppu_bgscenes as bg
import ppu_m7scenes as m7
import ppu_objscenes as obj

RANDOM_SCENES = 30
SETINI = 0x2133


def sprites(name, mode=1, setini=0, obsel=0x63, compare=1, bgmode=None):
    """Layers of bg.directed and 64 sprites over the whole height, also below line 224."""
    s = obj.over_background(name, mode, bgmode)
    s.set(0x2101, obsel)
    for i in range(64):
        obj.sprite(s.oam, i, (37 * i) % 246, (11 * i + 4 * (i % 3)) % 256, 0x100 + 2 * i, palette=i % 8,
                   priority=i % 4, mirror_x=(i >> 1) & 1, mirror_y=(i >> 2) & 1, big=i & 1)
    for k in range(4):
        s.scroll(0x210E + 2 * k, 3 + 5 * k)
    if mode in (5, 6):
        s.set(0x212D, 0x13)
    s.set(SETINI, setini)
    s.frames, s.compare = 2, compare
    return s


def bands(step=14, first=13, last=224):
    return enumerate(range(first, last, step))


def directed_scenes():
    out = [sprites('ov_basic', setini=0x04)]

    s = sprites('ov_scroll', 0, setini=0x04)
    for line in range(1, 240):
        s.scroll(0x210D, line // 2, line, 285)
        s.scroll(0x2110, (line * 3) % 512, line, 300)
    s.set(0x2106, 0x37)
    out.append(s)

    s = m7.scene('ov_mode7', m7.turned(0.4), centre=(128, 120))
    s.set(SETINI, 0x04)
    out.append(s)

    out.append(sprites('il_hires_even', 5, setini=0x01, compare=0))
    out.append(sprites('il_hires_odd', 5, setini=0x01, compare=1))

    s = sprites('il_offsets', 6, setini=0x01, bgmode=0x06)
    rng = random.Random(101)
    bg.offset_table(s, lambda column, row: rng.randrange(0x400) | (rng.choice((1, 2, 3)) << 13))
    out.append(s)

    for name, compare in (('il_mosaic_even', 0), ('il_mosaic_odd', 1)):
        s = sprites(name, 5, setini=0x01, compare=compare)
        for k, line in bands():
            s.at(line, 290, 0x2106, ((k % 6) << 4) | (1, 2, 3, 0)[k % 4])
        out.append(s)

    s = sprites('il_tall', 5, setini=0x01, bgmode=0x35)           # 16 x 16 tiles, and scroll per line
    for line in range(1, 224, 3):
        s.scroll(0x210E, (line * 5) % 1024, line, 285)
    out.append(s)

    out.append(sprites('il_low_modes', 1, setini=0x01))          # the other modes show both fields alike

    out.append(sprites('objil_even', setini=0x02, compare=0))
    out.append(sprites('objil_odd', setini=0x02, compare=1))

    s = sprites('objil_sizes', setini=0x02, compare=1)
    for k, line in bands():
        s.at(line, 290, 0x2101, ((k % 8) << 5) | 0x03)
        s.at(line, 292, SETINI, 0x02 if k % 4 else 0x00)
    out.append(s)

    s = sprites('objil_all', 5, setini=0x07, obsel=0xC3, compare=0)        # with interlace and overscan
    out.append(s)

    s = sprites('pseudo_basic', 1, setini=0x08)
    s.set(0x212C, 0x11)
    s.set(0x212D, 0x06)
    out.append(s)

    s = sprites('pseudo_math', 1, setini=0x08)
    for register, value in ((0x212C, 0x13), (0x212D, 0x04), (0x2125, 0xA0), (0x2126, 40), (0x2127, 180),
                            (0x2132, 0x2C), (0x2132, 0x48), (0x2132, 0x90)):
        s.set(register, value)
    for k, line in bands(7, 6):
        s.at(line, 290, 0x2130, (0x00, 0x02, 0x40, 0x82, 0x12, 0xC0, 0xE2, 0x22)[k % 8])
        s.at(line, 292, 0x2131, (0x3F, 0xBF, 0x7F, 0xFF)[(k // 8) % 4])
        s.at(line, 294, SETINI, 0x08 if k % 5 else 0x00)
    out.append(s)

    s = sprites('pseudo_direct', 3, setini=0x08)
    s.set(0x212C, 0x01)
    s.set(0x212D, 0x02)
    s.set(0x2130, 0x03)
    s.set(0x2131, 0x61)
    out.append(s)

    s = m7.scene('pseudo_mode7', m7.turned(0.2))
    s.set(SETINI, 0x48)
    s.set(0x212C, 0x01)
    s.set(0x212D, 0x02)
    out.append(s)
    return out


def random_scene(k):
    rng = random.Random(100000 + k)
    s = bg.Scene('scr_random%02d' % (k + 1))
    s.vram = {a: 0 if rng.random() < 0.35 else rng.getrandbits(16) for a in range(0x8000)}
    s.cgram = [rng.getrandbits(15) for _ in range(256)]
    s.oam = obj.oam()
    for i in range(80):
        obj.sprite(s.oam, i, rng.randrange(256), rng.randrange(256), rng.randrange(512), palette=rng.randrange(8),
                   priority=rng.randrange(4), mirror_x=rng.randrange(2), mirror_y=rng.randrange(2),
                   big=rng.randrange(2))
    mode = (5, 6, 5, 1, 0, 2, 3, 4, 5, 6, 7)[k % 11]
    fixed_bits = rng.getrandbits(8) & 0x05               # screen interlace and overscan, for the frame
    if mode in (5, 6) and k % 3:
        fixed_bits |= 0x01

    def value_for(register):
        if register == 0x2105:
            return (rng.getrandbits(8) & 0xF8) | mode
        if register in (0x212C, 0x212D):
            return rng.randrange(32) | rng.choice((0, 0, 1, 0x11))
        if register == SETINI:
            return fixed_bits | (rng.getrandbits(8) & 0x4A)
        return rng.getrandbits(8)

    s.set(0x2100, 0x0F)
    s.set(0x2101, rng.getrandbits(8))
    for register in (0x2105, 0x2107, 0x2108, 0x2109, 0x210A, 0x210B, 0x210C, 0x212C, 0x212D, SETINI,
                     0x2106, 0x2130, 0x2131, 0x2132, 0x211A, 0x2123, 0x2125, 0x2126, 0x2127, 0x212E):
        s.set(register, value_for(register))
    for n in range(4):
        s.scroll(0x210D + 2 * n, rng.getrandbits(10))
        s.scroll(0x210E + 2 * n, rng.getrandbits(10))
    for register in (0x211B, 0x211C, 0x211D, 0x211E):
        s.scroll(register, rng.randrange(-512, 512) & 0xFFFF)
    for _ in range(rng.choice((6, 30, 90))):
        line = rng.randrange(1, 224)
        dot = rng.randrange(278, 336)
        x = rng.random()
        if x < 0.35:
            s.at(line, dot, SETINI, value_for(SETINI))
        elif x < 0.55:
            s.scroll(0x210D + rng.randrange(8), rng.getrandbits(10), line, dot)
        elif x < 0.65:                       # the sprite registers: only before the fetch of the sprites
            s.at(line, rng.randrange(256, 276), 0x2101, value_for(0x2101))
        else:
            register = rng.choice((0x2105, 0x2106, 0x212C, 0x212D, 0x2130, 0x2131))
            s.at(line, dot, register, value_for(register))
    s.frames, s.compare = 2, k % 2
    return s


def generate(directory, root):
    """Write all scenes; the paths of the .scn files, the directed ones first."""
    os.makedirs(directory, exist_ok=True)
    scenes = directed_scenes() + [random_scene(k) for k in range(RANDOM_SCENES)]
    return [s.save(directory, root) for s in scenes]
