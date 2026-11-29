#!/usr/bin/env python3
"""ppu_winscenes.py - the scenes of the windows and of the colour math (step P7): 16 directed
scenes and 60 random ones, with fixed seeds. sim/ppu_run.py writes them in build/ppu/gen/ at each
run; only their CRC lists (tests/ppu/<name>.expect) are in the repository.

The video part reads the window and colour math registers at each dot: the scenes change them
anywhere."""
import os, random
import ppu_bgscenes as bg
import ppu_objscenes as obj

RANDOM_SCENES = 60
WINDOW_REGISTERS = (0x2123, 0x2124, 0x2125, 0x2126, 0x2127, 0x2128, 0x2129, 0x212A, 0x212B, 0x212E, 0x212F)
MATH_REGISTERS = (0x2130, 0x2131, 0x2132)


def layers(name, mode=1, bgmode=None):
    """The layers of bg.directed, sprites of all colour groups and priorities, two windows."""
    s = obj.over_background(name, mode, bgmode)
    for i in range(48):
        obj.sprite(s.oam, i, (37 * i) % 246, (23 * i) % 208, 0x100 + 2 * i, palette=i % 8, priority=i % 4,
                   big=1)
    s.set(0x212C, 0x13)
    s.set(0x212D, 0x04)
    for register, value in ((0x2126, 40), (0x2127, 140), (0x2128, 100), (0x2129, 210)):
        s.set(register, value)
    return s


def bands(step=14, first=13):
    """A number and a line for each band of the picture (a write in dot 290 acts in the next line)."""
    return enumerate(range(first, 224, step))


def fixed(s, red, green, blue, line=None, dot=290):
    for k, value in enumerate((0x20 | red, 0x40 | green, 0x80 | blue)):
        if line is None:
            s.set(0x2132, value)
        else:
            s.at(line, dot + 2 * k, 0x2132, value)


def directed_scenes():
    out = []
    s = layers('win_logic')
    for register in (0x2123, 0x2124, 0x2125):
        s.set(register, 0xBA)                 # both windows, some of them inverted
    s.set(0x212E, 0x1F)
    s.set(0x212F, 0x04)
    for k, line in bands():
        s.at(line, 290, 0x212A, (k & 3) * 0x55)
        s.at(line, 292, 0x212B, ((k + 1) & 3) * 0x05)
        s.at(line, 294, 0x2123 + k % 3, (0xAA, 0xBA, 0xEB, 0xFE, 0x32, 0x8E)[k % 6])
    out.append(s)

    s = layers('win_empty')
    s.set(0x2123, 0x32)
    s.set(0x2124, 0x02)
    s.set(0x2125, 0x83)
    s.set(0x212E, 0x17)
    s.set(0x212B, 0x01)
    edges = ((200, 100, 0, 255), (100, 100, 101, 100), (0, 255, 1, 0), (255, 255, 0, 0), (1, 254, 255, 0),
             (128, 127, 127, 128))
    for k, line in bands():
        for n, value in enumerate(edges[k % len(edges)]):
            s.at(line, 290 + 2 * n, 0x2126 + n, value)
        if k % len(edges) == 5:
            s.at(line, 300, 0x2123, 0x23)
    out.append(s)

    s = layers('win_screens')
    for register in (0x2123, 0x2124, 0x2125):
        s.set(register, 0x22)
    for k, line in bands():
        s.at(line, 290, 0x212E, (k * 7) % 32)
        s.at(line, 292, 0x212F, (k * 11 + 5) % 32)
        s.at(line, 294, 0x2105, 5 if k % 5 == 4 else 1)         # the 512 mode shows the sub screen
    out.append(s)

    s = layers('win_move')
    rng = random.Random(71)
    s.set(0x2123, 0xA2)
    s.set(0x2125, 0x22)
    s.set(0x212E, 0x13)
    s.set(0x212A, 0x0A)
    for line in range(1, 224):
        for _ in range(2):
            s.at(line, rng.randrange(22, 270), 0x2126 + rng.randrange(4), rng.randrange(256))
    out.append(s)

    s = layers('cw_clip')
    s.set(0x2125, 0xA0)
    for k, line in bands():
        s.at(line, 290, 0x2130, (k % 4) << 6)
        s.at(line, 292, 0x2125, (0x20, 0x30, 0xA0, 0x00)[(k // 4) % 4])
    out.append(s)

    s = layers('cw_prevent')
    s.set(0x2125, 0xA0)
    s.set(0x2131, 0x3F)
    fixed(s, 12, 8, 4)
    for k, line in bands(7, 6):
        s.at(line, 290, 0x2130, ((k % 4) << 4) | (((k // 4) % 4) << 6))
    out.append(s)

    for name, adsub in (('math_add', 0x3F), ('math_sub', 0xBF)):
        s = layers(name)
        s.set(0x2131, adsub)
        for k, line in bands():
            fixed(s, (3 * k) % 32, (31 - 5 * k) % 32, (7 * k) % 32, line)
            s.at(line, 300, 0x2132, 0xE0 | k)                   # the three parts in one write
        out.append(s)

    s = layers('math_half')
    s.set(0x2125, 0x20)
    fixed(s, 20, 20, 20)
    for k, line in bands():
        s.at(line, 290, 0x2131, (0x7F, 0xFF, 0x3F, 0xBF)[k % 4])
        s.at(line, 292, 0x2130, (0x00, 0x40, 0x80, 0xC0)[(k // 4) % 4])
    out.append(s)

    s = layers('math_screen')
    s.set(0x2125, 0x20)
    fixed(s, 9, 0, 18)
    s.set(0x2130, 0x02)
    for k, line in bands():
        s.at(line, 290, 0x2131, (0x3F, 0x7F, 0xBF, 0xFF)[k % 4])
        s.at(line, 292, 0x212D, (0x04, 0x14, 0x02, 0x00, 0x07)[k % 5])
        s.at(line, 294, 0x2130, (0x02, 0x02, 0x42, 0x82, 0xC2, 0x22)[k % 6])
    out.append(s)

    s = layers('math_layers')
    fixed(s, 16, 16, 16)
    for k, line in bands():
        s.at(line, 290, 0x2131, (0x01, 0x02, 0x04, 0x10, 0x20, 0x00, 0x13)[k % 7] | (0x80 if k > 7 else 0))
    out.append(s)

    s = layers('math_clamp')
    s.cgram = [(0x7FFF, 0x0421, 0x7C1F, 0x03E0)[i % 4] for i in range(256)]
    s.set(0x2131, 0x3F)
    for k, line in bands():
        fixed(s, 31 - k, k, (k * 9) % 32, line)
        s.at(line, 300, 0x2131, (0x3F, 0xBF, 0x7F, 0xFF)[k % 4])
    out.append(s)

    s = layers('math_direct', 3)
    s.set(0x212D, 0x01)
    s.set(0x2130, 0x03)
    fixed(s, 5, 10, 15)
    for k, line in bands():
        s.at(line, 290, 0x2131, (0x21, 0x61, 0xA1, 0xE1)[k % 4])
    out.append(s)

    s = layers('math_hires', 5)
    s.set(0x2125, 0xA0)
    s.set(0x212D, 0x03)
    fixed(s, 8, 16, 4)
    for k, line in bands(7, 6):
        s.at(line, 290, 0x2130, (0x00, 0x02, 0x40, 0x82, 0x12, 0xC0, 0xE2, 0x22)[k % 8])
        s.at(line, 292, 0x2131, (0x3F, 0xBF, 0x7F, 0xFF)[(k // 8) % 4])
        s.at(line, 294, 0x212D, (0x03, 0x10, 0x00, 0x13)[(k // 2) % 4])
    out.append(s)

    s = layers('math_hires_backdrop', 5)      # an empty sub screen in 512 pixels: colour 0
    s.cgram = [0x001F] + s.cgram[1:]
    s.set(0x2125, 0xA0)
    s.set(0x212D, 0x00)
    fixed(s, 0, 0, 31)
    for k, line in bands(7, 6):
        s.at(line, 290, 0x2130, (0x00, 0x02, 0xC0, 0xC2, 0x40, 0x42)[k % 6])
        s.at(line, 292, 0x2131, (0x00, 0x20, 0x3F, 0xBF, 0x7F)[(k // 6) % 5])
        s.at(line, 294, 0x212D, (0x00, 0x00, 0x01)[(k // 2) % 3])
    out.append(s)

    s = layers('math_hires6', 6, bgmode=0x06)
    s.set(0x2131, 0x73)
    s.set(0x212D, 0x01)
    for k, line in bands():
        s.at(line, 290, 0x2105, (6, 5, 1, 6, 3)[k % 5])
        s.at(line, 292, 0x2130, (k & 1) * 2)
        fixed(s, k, 31 - k, 12, line, 296)
    out.append(s)

    s = layers('math_midline', 5)             # the registers change inside the lines
    rng = random.Random(72)
    s.set(0x2125, 0xA0)
    s.set(0x212D, 0x03)
    for line in range(1, 224):
        for _ in range(3):
            register = rng.choice(MATH_REGISTERS + (0x2100, 0x2126))
            value = rng.randrange(256)
            if register == 0x2100:
                value = rng.choice((0x0F, 0x0F, 0x0F, 0x80, 0x08))
            s.at(line, rng.randrange(22, 280), register, value)
    out.append(s)
    return out


def random_scene(k):
    rng = random.Random(70000 + k)
    s = bg.Scene('win_random%02d' % (k + 1))
    s.vram = {a: 0 if rng.random() < 0.35 else rng.getrandbits(16) for a in range(0x8000)}
    s.cgram = [rng.getrandbits(15) for _ in range(256)]
    s.oam = obj.oam()
    for i in range(64):
        obj.sprite(s.oam, i, rng.randrange(256), rng.randrange(224), rng.randrange(512), palette=rng.randrange(8),
                   priority=rng.randrange(4), mirror_x=rng.randrange(2), big=rng.randrange(2))
    mode = k % 7

    def value_for(register):
        if register == 0x2105:
            return (rng.getrandbits(8) & 0xF8) | mode
        if register in (0x212C, 0x212D):
            return rng.randrange(32) | rng.choice((0, 0, 1, 0x11))
        return rng.getrandbits(8)

    s.set(0x2100, 0x0F)
    s.set(0x2101, rng.getrandbits(8))
    for register in (0x2105, 0x2107, 0x2108, 0x2109, 0x210A, 0x210B, 0x210C, 0x212C, 0x212D):
        s.set(register, value_for(register))
    for register in WINDOW_REGISTERS + MATH_REGISTERS + (0x2132, 0x2132):
        s.set(register, value_for(register))
    for n in range(4):
        s.scroll(0x210D + 2 * n, rng.getrandbits(10))
        s.scroll(0x210E + 2 * n, rng.getrandbits(10))
    rate = rng.choice((60, 200, 600))         # some scenes change the registers often
    for _ in range(rate):
        line, dot = rng.randrange(1, 224), rng.randrange(0, 330)
        x = rng.random()
        if x < 0.45:
            register = rng.choice(WINDOW_REGISTERS)
        elif x < 0.85:
            register = rng.choice(MATH_REGISTERS)
        elif x < 0.95:
            register = rng.choice((0x212C, 0x212D))
        else:                                 # the brightness, or a short black screen
            black = rng.random() < 0.15
            s.at(line, dot, 0x2100, rng.randrange(16) | (0x80 if black else 0))
            if black:
                s.at(min(line + rng.randrange(2), 225), rng.randrange(dot, 336), 0x2100, 0x0F)
            continue
        s.at(line, dot, register, value_for(register))
    return s


def generate(directory, root):
    """Write all scenes; the paths of the .scn files, the directed ones first."""
    os.makedirs(directory, exist_ok=True)
    scenes = directed_scenes() + [random_scene(k) for k in range(RANDOM_SCENES)]
    return [s.save(directory, root) for s in scenes]
