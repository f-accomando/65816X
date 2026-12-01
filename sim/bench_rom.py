#!/usr/bin/env python3
"""bench_rom.py - make the ROM of the benchmark (tests/bench.asm): a LoROM of 32 KB with the font,
the HDMA table, the texts, and the header.

Use: bench_rom.py [-o <file>] [--frames N] [--no-sprites]
  -o            the file to write (default build/bench/bench.sfc)
  --frames      pictures of each measurement (default 170: the run takes about one minute)
  --no-sprites  leave out the test of the sprites on a line

The ROM runs on a SNES, an emulator, or the 65816X."""
import argparse, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm

ROOT = os.path.dirname(HERE)
SOURCE = os.path.join(ROOT, 'tests', 'bench.asm')
FRAMES = 170
TITLE = '65816X BENCHMARK'

# our own 5 x 7 font: 7 rows of 5 dots for each character
GLYPHS = {
    '0': '0E 11 13 15 19 11 0E', '1': '04 0C 04 04 04 04 0E', '2': '0E 11 01 02 04 08 1F',
    '3': '1E 01 01 0E 01 01 1E', '4': '02 06 0A 12 1F 02 02', '5': '1F 10 1E 01 01 11 0E',
    '6': '06 08 10 1E 11 11 0E', '7': '1F 01 02 04 08 08 08', '8': '0E 11 11 0E 11 11 0E',
    '9': '0E 11 11 0F 01 02 0C', 'A': '0E 11 11 1F 11 11 11', 'B': '1E 11 11 1E 11 11 1E',
    'C': '0E 11 10 10 10 11 0E', 'D': '1C 12 11 11 11 12 1C', 'E': '1F 10 10 1E 10 10 1F',
    'F': '1F 10 10 1E 10 10 10', 'G': '0E 11 10 17 11 11 0F', 'H': '11 11 11 1F 11 11 11',
    'I': '0E 04 04 04 04 04 0E', 'J': '07 02 02 02 02 12 0C', 'K': '11 12 14 18 14 12 11',
    'L': '10 10 10 10 10 10 1F', 'M': '11 1B 15 15 11 11 11', 'N': '11 11 19 15 13 11 11',
    'O': '0E 11 11 11 11 11 0E', 'P': '1E 11 11 1E 10 10 10', 'Q': '0E 11 11 11 15 12 0D',
    'R': '1E 11 11 1E 14 12 11', 'S': '0F 10 10 0E 01 01 1E', 'T': '1F 04 04 04 04 04 04',
    'U': '11 11 11 11 11 11 0E', 'V': '11 11 11 11 11 0A 04', 'W': '11 11 11 15 15 15 0A',
    'X': '11 11 0A 04 0A 11 11', 'Y': '11 11 0A 04 04 04 04', 'Z': '1F 01 02 04 08 10 1F',
    ':': '00 0C 0C 00 0C 0C 00', '-': '00 00 00 1F 00 00 00', '/': '00 01 02 04 08 10 00',
    '=': '00 00 1F 00 1F 00 00', ',': '00 00 00 00 0C 04 08', '.': '00 00 00 00 00 0C 0C',
    '+': '00 04 04 1F 04 04 00', '(': '02 04 08 08 08 04 02', ')': '08 04 02 02 02 04 08',
}

NAMES = ['RAM LOOP', 'ROM LOOP', 'FASTROM', 'COPY16 KB', 'MVN KB', 'MUL 5A22', 'DIV 5A22',
         'MUL WDM', 'DIV WDM', 'DMA B/PIC', 'LOOP+HDMA8', 'MODE7 /PIC', 'SPRITES/LN', 'TILES/LN',
         'SCORE']
SCORE_ROW = 14
TIMED = 12              # the timed rows are the first ones
NONE = 0xFFFFFFFF       # no value
RATE = 60               # pictures in a second (NTSC)

# The global score, version 1. For each row of the score: the row of the extended column, 1 for a
# value of one picture, and the reference: the value of a SNES for one second. The references come
# from the SNES column of "make bench-measure" (docs/PERFORMANCE.md, section 7). A change of a row,
# of its work, or of a reference gives a new version of the score.
SCORE_VERSION = 1
SCORE_BASE = 1000       # the score of a SNES
SCORE = {               # row: (row of the extended column, one picture, reference)
    0: (0, 0, 155648),          # RAM loop
    1: (1, 0, 155648),          # ROM loop
    3: (3, 0, 283),             # 16-bit copy, KB
    4: (4, 0, 382),             # MVN, KB
    5: (7, 0, 66048),           # multiply: WDM in the extended column
    6: (8, 0, 53056),           # divide: WDM in the extended column
    9: (9, 1, 2365440),         # DMA, bytes: 39,424 in one picture
    10: (10, 0, 140800),        # loop with 8 HDMA channels
    11: (11, 1, 61860),         # changes of the Mode 7 matrix: 1,031 in one picture
}


def score(values, column, rate=RATE):
    """The score of one column, as the program computes it, or NONE if a value is missing.
    values[row][column]."""
    total = 0
    for row, (extended, picture, reference) in SCORE.items():
        source, at = row, column
        if column == 2:
            if extended != row:
                source = extended
            else:
                at = 1          # the extended mode runs as fast as the fast one
        value = values[source][at]
        if value == NONE:
            return NONE
        if picture:
            value = (value * rate) & 0xFFFFFFFF
        top = (reference * 1000) & 0xFFFFFFFF
        shift = max(0, value.bit_length() - 16)
        if value >> shift == 0:
            return NONE
        total += (top >> shift) // (value >> shift)
    shift = max(0, total.bit_length() - 16)
    if total >> shift == 0:
        return NONE
    return ((len(SCORE) * SCORE_BASE * 1000) >> shift) // (total >> shift)

TEXTS = {
    't_title': TITLE + ': ONE MINUTE',
    't_snes': 'MACHINE: SNES (NO 65816X)',
    't_x': 'MACHINE: 65816X',
    't_head': 'TEST       ' + '   SNES' + '   FAST' + '    EXT',
    't_video': 'ENHANCED VIDEO  NOT SUPPORTED',
    't_na': 'N/A = NOT SUPPORTED',
    't_units': 'PER SECOND, /PIC = PER PICTURE',
    't_dash': '      -',
    't_no': '    N/A',
    't_sprites': 'SPRITE TEST     ',
    't_done': 'DONE            ',
    't_running': 'RUNNING 00',
    't_note': 'SCORE V%d: A SNES GIVES %d' % (SCORE_VERSION, SCORE_BASE),
}


def tiles(text):
    """The tile numbers of a text: the code of a character minus 32."""
    for c in text:
        if c != ' ' and c not in GLYPHS:
            raise ValueError("no glyph for %r" % c)
    return [ord(c) - 32 for c in text]


def font():
    """64 tiles of 2 bits for each dot (characters 32 to 95); only the first plane is used."""
    data = []
    for code in range(32, 96):
        rows = [int(v, 16) for v in GLYPHS.get(chr(code), '00 00 00 00 00 00 00').split()] + [0]
        for row in rows:
            data += [row << 1, 0]
    return data


def hdma_table():
    """A byte for each of the 224 lines: 127 lines with a transfer, then 97, then the end."""
    return [0xFF] + [0] * 127 + [0x80 | 97] + [0] * 97 + [0]


assert len(SCORE) == 9          # the count in tests/bench.asm (CMP #$0009)


def lines(label, values):
    out = [label + ':']
    for i in range(0, len(values), 16):
        out.append('        .byte ' + ', '.join('$%02X' % v for v in values[i:i + 16]))
    return out


def source():
    with open(SOURCE, encoding='utf-8') as f:
        text = f.read()
    out = []
    for label, string in TEXTS.items():
        out += lines(label, tiles(string) + [0xFF])
    names = []
    for name in NAMES:
        names += tiles(name.ljust(11)) + [0xFF]
    out += lines('t_names', names)
    out += lines('font', font())
    out += lines('table', hdma_table())
    out.append('scoretab:')
    for row, (extended, picture, reference) in SCORE.items():
        out.append('        .byte %d, %d, %d, 0' % (row, extended, picture))
        top = reference
        out.append('        .word $%04X, $%04X' % (top & 0xFFFF, top >> 16))
    # the header and the vectors of a SNES cartridge
    out.append('        .org $FFC0')
    out += lines('header', [ord(c) for c in TITLE.ljust(21)] + [0x20, 0, 5, 0, 1, 0, 0,
                                                                0xFF, 0xFF, 0, 0])
    out.append('        .org $FFE4')
    out.append('        .word stray, stray, stray, nmi, stray, stray')
    out.append('        .org $FFF4')
    out.append('        .word stray, stray, stray, stray, reset, stray')
    return text + '\n'.join(out) + '\n'


def build(frames=FRAMES, sprites=True, line_range=(1, 128), tile_range=(1, 32), text=None,
          timed=True, screen=True, rows=0x0FFF, columns=7):
    """The 32 KB of the ROM. text: an other source, for the fault checks."""
    if not 1 <= frames <= 3000:
        raise ValueError("frames must be from 1 to 3000")
    image, labels = asm.assemble(text or source())
    rom = bytearray(image[:0x8000])
    at = lambda name: labels[name] - 0x8000
    rom[at('cfg_frames'):at('cfg_frames') + 2] = frames.to_bytes(2, 'little')
    rom[at('cfg_skip')] = (0 if sprites else 1) | (0 if timed else 2) | (0 if screen else 4)
    rom[at('cfg_rows'):at('cfg_rows') + 2] = rows.to_bytes(2, 'little')
    rom[at('cfg_cols')] = columns
    rom[at('cfg_lines'):at('cfg_lines') + 2] = bytes(line_range)
    rom[at('cfg_tiles'):at('cfg_tiles') + 2] = bytes(tile_range)
    # the checksum: the sum of all bytes with the 4 bytes of the checksum at FF FF 00 00
    rom[0x7FDC:0x7FE0] = bytes([0xFF, 0xFF, 0, 0])
    total = sum(rom) & 0xFFFF
    rom[0x7FDC:0x7FE0] = (total ^ 0xFFFF).to_bytes(2, 'little') + total.to_bytes(2, 'little')
    return bytes(rom)


def main():
    p = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    p.add_argument('-o', default=os.path.join(ROOT, 'build', 'bench', 'bench.sfc'))
    p.add_argument('--frames', type=int, default=FRAMES)
    p.add_argument('--no-sprites', action='store_true')
    args = p.parse_args()
    rom = build(args.frames, not args.no_sprites)
    os.makedirs(os.path.dirname(os.path.abspath(args.o)), exist_ok=True)
    with open(args.o, 'wb') as f:
        f.write(rom)
    print("benchmark ROM: %s, %d pictures for each measurement" % (os.path.relpath(args.o), args.frames))


if __name__ == '__main__':
    main()
