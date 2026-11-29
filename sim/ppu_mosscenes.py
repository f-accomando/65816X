#!/usr/bin/env python3
"""ppu_mosscenes.py - the scenes of the mosaic (step P8): 10 directed scenes and 20 random ones,
with fixed seeds. sim/ppu_run.py writes them in build/ppu/gen/ at each run; only their CRC lists
(tests/ppu/<name>.expect) are in the repository.

The video part reads $2106 and the background registers while it fetches a line: the scenes change
them only outside dots 6 to 277."""
import os, random
import ppu_bgscenes as bg
import ppu_objscenes as obj

RANDOM_SCENES = 20
MOSAIC = 0x2106


def blanking(rng):
    """A dot outside the dots 6 to 277."""
    return rng.choice((rng.randrange(0, 5), rng.randrange(278, 339)))


def scrolled(name, mode, entry=None, bgmode=None):
    """The picture of bg.directed with a different fine scroll in each layer."""
    s = bg.directed(name, mode, entry or bg.flip_entry, bgmode=bgmode)
    for n, (h, v) in enumerate(((3, 5), (250, 2), (13, 77), (1, 510))):
        s.scroll(0x210D + 2 * n, h)
        s.scroll(0x210E + 2 * n, v)
    return s


def directed_scenes():
    out = []
    s = scrolled('mos_sizes', 1)                      # each size, 14 lines
    s.set(MOSAIC, 0x0F)
    for k in range(1, 16):
        s.at(14 * k, 290, MOSAIC, (k << 4) | 0x0F)
    out.append(s)

    s = scrolled('mos_same', 0)                       # the same value again does not start new blocks
    s.set(MOSAIC, 0x6F)
    for line in range(10, 224, 11):
        s.at(line, 290, MOSAIC, 0x6F)
    s.at(100, 295, MOSAIC, 0x6E)                      # nor does a change of the layer bits
    s.at(150, 295, MOSAIC, 0x60)
    s.at(180, 295, MOSAIC, 0x6F)                      # the first layer starts them
    out.append(s)

    s = scrolled('mos_layers', 0)                     # each set of layers
    for k, line in enumerate(range(1, 224, 13)):
        s.at(line, 280, MOSAIC, 0x40 | (k % 16))
    out.append(s)

    s = scrolled('mos_scroll', 1)                     # the blocks stay on the screen while the picture moves
    s.set(MOSAIC, 0x47)
    for line in range(1, 224):
        s.scroll(0x210D, line // 2, line, 285)
        s.scroll(0x2110, line // 3, line, 300)
    out.append(s)

    s = scrolled('mos_dots', 1)                       # writes before and after the picture of a line
    for k, line in enumerate(range(2, 220, 9)):
        s.at(line, (0, 4, 278, 338)[k % 4], MOSAIC, ((2 + k % 5) << 4) | 0x07)
    out.append(s)

    # The blocks of the first frame start at line 100. In the second frame the value does not change:
    # the blocks start at line 1 again.
    s = scrolled('mos_frames', 1)
    s.at(100, 290, MOSAIC, 0x67)
    s.frames, s.compare = 2, 1
    out.append(s)

    s = scrolled('mos_hires', 5)                      # 512 mode: both pixels show the left one
    s.set(0x212D, 0x03)
    for k, line in enumerate(range(1, 224, 14)):
        s.at(line, 290, MOSAIC, (((0, 0, 1, 2, 3, 7, 15, 4)[k % 8]) << 4) | (3 if k % 5 else 1))
    out.append(s)

    s = scrolled('mos_offset', 2)                     # offset per tile in the modes 2, 4, and 6
    rng = random.Random(81)
    s.set(0x212D, 0x01)
    bg.offset_table(s, lambda column, row: rng.randrange(0x400) | (rng.choice((1, 2, 3)) << 13)
                    | (rng.randrange(2) << 15))
    for k, line in enumerate(range(1, 224, 14)):
        s.at(line, 290, 0x2105, (2, 4, 6)[k % 3])
        s.at(line, 292, MOSAIC, ((k % 11) << 4) | 0x03)
    out.append(s)

    s = scrolled('mos_direct', 3)                     # the palette bits of the first pixel: direct colour
    s.set(0x2130, 0x01)
    for k, line in enumerate(range(1, 224, 20)):
        s.at(line, 290, MOSAIC, ((k + 2) << 4) | 0x03)
    out.append(s)

    s = obj.over_background('mos_obj', 1)             # the sprites and the windows have no blocks
    for i in range(48):
        obj.sprite(s.oam, i, (37 * i) % 246, (23 * i) % 208, 0x100 + 2 * i, palette=i % 8, priority=i % 4,
                   big=1)
    for register, value in ((0x2123, 0x22), (0x2125, 0x22), (0x2126, 41), (0x2127, 142), (0x212E, 0x13),
                            (0x212D, 0x04), (0x2130, 0x02), (0x2131, 0x33)):
        s.set(register, value)
    s.set(MOSAIC, 0x77)
    out.append(s)
    return out


def random_scene(k):
    rng = random.Random(80000 + k)
    s = bg.Scene('mos_random%02d' % (k + 1))
    s.vram = {a: 0 if rng.random() < 0.35 else rng.getrandbits(16) for a in range(0x8000)}
    s.cgram = [rng.getrandbits(15) for _ in range(256)]
    mode = k % 7

    def value_for(register):
        if register == 0x2105:
            return (rng.getrandbits(8) & 0xF8) | mode
        if register in (0x212C, 0x212D):
            return rng.randrange(16)
        return rng.getrandbits(8)

    def mosaic():
        return (rng.choice((0, 1, 2, rng.randrange(16))) << 4) | rng.choice((0xF, 0xF, rng.randrange(16)))

    s.set(0x2100, 0x0F)
    for register in (0x2105, 0x2107, 0x2108, 0x2109, 0x210A, 0x210B, 0x210C, 0x212C, 0x212D, 0x2130):
        s.set(register, value_for(register))
    s.set(MOSAIC, mosaic())
    for n in range(4):
        s.scroll(0x210D + 2 * n, rng.getrandbits(10))
        s.scroll(0x210E + 2 * n, rng.getrandbits(10))
    for _ in range(rng.choice((8, 40, 150))):
        line, dot = rng.randrange(0, 224), blanking(rng)
        x = rng.random()
        if x < 0.6:
            s.at(line, dot, MOSAIC, mosaic())
        elif x < 0.8:
            register = 0x210D + rng.randrange(8)
            s.scroll(register, rng.getrandbits(10), line, rng.choice((0, 280, 320)))
        else:
            register = rng.choice((0x2105, 0x2107, 0x2108, 0x212C, 0x212D))
            s.at(line, dot, register, value_for(register))
    return s


def generate(directory, root):
    """Write all scenes; the paths of the .scn files, the directed ones first."""
    os.makedirs(directory, exist_ok=True)
    scenes = directed_scenes() + [random_scene(k) for k in range(RANDOM_SCENES)]
    return [s.save(directory, root) for s in scenes]
