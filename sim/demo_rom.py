#!/usr/bin/env python3
"""demo_rom.py - build the demo ROM (64 KB, LoROM) from tests/demo.asm and from the pictures
that this file defines. It also computes the picture that the ROM must show, from the same
definitions and from the rules of the mode 1, without the reference model of the PPU.

Use: demo_rom.py <demo.sfc>"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm

SOURCE = os.path.join(HERE, '..', 'tests', 'demo.asm')

# places in ROM bank 1 (file offset $8000 is $01:8000); demo.asm uses the same
AT_COLOURS, AT_MAP1, AT_MAP3, AT_TILES1, AT_TILES3 = 0x8000, 0x8200, 0x8A00, 0x9200, 0x9400

FONT = {'6': ('###', '#..', '###', '#.#', '###'), '5': ('###', '#..', '###', '..#', '###'),
        '8': ('###', '#.#', '###', '#.#', '###'), '1': ('.#.', '##.', '.#.', '.#.', '###'),
        'X': ('#.#', '#.#', '.#.', '#.#', '#.#')}
TEXT = '65816X'
TEXT_COLUMN, TEXT_ROW = 4, 11


def rgb(r, g, b):
    return r | (g << 5) | (b << 10)


def colours():
    c = [0] * 256
    c[0] = rgb(2, 2, 8)                       # backdrop
    c[1], c[2] = rgb(31, 31, 31), rgb(10, 10, 14)       # letters: face and edge
    for n in range(1, 16):                    # the colour groups 2 to 5 of layer 1
        c[32 + n] = rgb(8 + n, n // 2, 2)
        c[48 + n] = rgb(1, 6 + n, 10 + n // 2)
        c[64 + n] = rgb(4 + n, 2, 8 + n)
        c[80 + n] = rgb(2, 5 + n, 3)
    return c


def tiles1():
    """Layer 1, 16 colours: empty, diagonal stripes, squares inside squares."""
    stripes = [[(x + y) % 15 + 1 for x in range(8)] for y in range(8)]
    squares = [[max(abs(2 * x - 7), abs(2 * y - 7)) + 1 for x in range(8)] for y in range(8)]
    return [[[0] * 8 for _ in range(8)], stripes, squares]


def tiles3():
    """Layer 3, 4 colours: empty, and a block with an edge below and on the right."""
    block = [[2 if x == 7 or y == 7 else 1 for x in range(8)] for y in range(8)]
    return [[[0] * 8 for _ in range(8)], block]


def map1():
    """Entries of layer 1: tile, colour group, mirrors."""
    out = []
    for row in range(32):
        for col in range(32):
            tile = 1 + ((col + row) & 1)
            group = 2 + (row // 4) % 4
            mirror_x = (col // 2) & 1
            mirror_y = (row // 2) & 1
            out.append(tile | (group << 10) | (mirror_x << 14) | (mirror_y << 15))
    return out


def map3():
    out = [0] * 1024
    for n, letter in enumerate(TEXT):
        for y, line in enumerate(FONT[letter]):
            for x, mark in enumerate(line):
                if mark == '#':
                    out[(TEXT_ROW + y) * 32 + TEXT_COLUMN + 4 * n + x] = 1 | 0x2000
    return out


def words(values):
    return b''.join(bytes((v & 0xFF, v >> 8)) for v in values)


def tile_bytes(tile, planes):
    """The bytes of one tile: for each pair of planes, 8 words (low plane first)."""
    out = bytearray()
    for pair in range(planes // 2):
        for row in tile:
            for plane in (2 * pair, 2 * pair + 1):
                value = 0
                for x, number in enumerate(row):
                    value |= ((number >> plane) & 1) << (7 - x)
                out.append(value)
    return bytes(out)


def build():
    """The 64 KB of the ROM."""
    with open(SOURCE) as f:
        code, labels = asm.assemble(f.read())
    rom = bytearray(code)
    if any(rom[0x7F00:0x8000]):
        raise SystemExit("the program is too long: it reaches the header")

    def place(at, data):
        rom[at:at + len(data)] = data

    place(AT_COLOURS, words(colours()))
    place(AT_MAP1, words(map1()))
    place(AT_MAP3, words(map3()))
    place(AT_TILES1, b''.join(tile_bytes(t, 4) for t in tiles1()))
    place(AT_TILES3, b''.join(tile_bytes(t, 2) for t in tiles3()))
    # the internal header: title, LoROM, no extra chip, 64 KB, then the reset vector
    place(0x7FC0, b'65816X DEMO'.ljust(21) + bytes((0x20, 0x00, 0x06, 0x00, 0x01, 0x00, 0x00)))
    place(0x7FFC, words([labels['reset']]))
    place(0x7FDC, words([0xFFFF, 0x0000]))
    total = sum(rom) & 0xFFFF
    place(0x7FDC, words([total ^ 0xFFFF, total]))
    return bytes(rom)


def expected():
    """224 lines of 256 colours (15 bits): the picture of the demo."""
    colour, first, third = colours(), map1(), map3()
    t1, t3 = tiles1(), tiles3()
    picture = []
    for y in range(224):
        line = []
        for x in range(256):
            cell = (y // 8) * 32 + x // 8
            e3, e1 = third[cell], first[cell]
            n3 = t3[e3 & 0x3FF][y % 8][x % 8]
            px = 7 - x % 8 if e1 & 0x4000 else x % 8
            py = 7 - y % 8 if e1 & 0x8000 else y % 8
            n1 = t1[e1 & 0x3FF][py][px]
            if n3:
                line.append(colour[((e3 >> 10) & 7) * 4 + n3])
            elif n1:
                line.append(colour[((e1 >> 10) & 7) * 16 + n1])
            else:
                line.append(colour[0])
        picture.append(line)
    return picture


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit("use: demo_rom.py <demo.sfc>")
    with open(sys.argv[1], 'wb') as f:
        f.write(build())
    print("demo ROM written:", sys.argv[1])
