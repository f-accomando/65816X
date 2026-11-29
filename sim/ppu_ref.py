#!/usr/bin/env python3
"""ppu_ref.py - reference model of the PPU.

Written from the documented behaviour of the SNES, without looking at the Verilog. To solve a
difference, find which of the two is wrong (the rule of sim/cpu_ref.py). The sources and the points
where they differ are in docs/design/ppu-plan.md, section 1.5.

Two uses:
  ppu_ref.py <scene.scn> <dump.out>         the picture of a scene: backgrounds of modes 0 to 7
                                            (with EXTBG), mosaic, sprites, windows, and colour math
  ppu_ref.py --regs <seed> <count> <file>   random register accesses with the expected results,
                                            for tb/tb_ppu_regs.v

Timing rules of the scene player: the colour of a dot uses the registers as they are before the
writes of that dot. A write during dot H acts from dot H + 1. The background registers (mode, maps,
tiles, scroll, mosaic, and the Mode 7 registers $210D, $210E, $211A-$2120, $2133) are read while a
line is fetched: the scenes change them only outside dots 6 to 277. A write that changes $2106
starts new blocks at its line, also after the picture of the line.
Mode 7: the matrix uses the screen line (1 to 224) as Y and the screen x (0 to 255) as X. The sums
are exact (no wrap). Background 2 is the EXTBG layer ($2133 bit 6): the pixel value of background 1
at its own mosaic position, bit 7 its priority, the low 7 bits its colour.
Sprites: the sprites of screen line v + 1 are chosen on line v, at dot 0, and their tiles are read
at dot 278. A black screen ($2100 bit 7) at one of these two moments gives a line without sprites.
The scenes change the sprite registers ($2101-$2103) only in the dots 256 to 277.
Dump: one line for each screen line, 512 values "bbbbbgggggrrrrr:bright:main:sub". In a 256-wide
mode each pixel appears twice. In the modes 5 and 6, the first value of a pair is the sub screen
and the second one the main screen. main and sub: the layer of each screen: 0 backdrop, 1 to 4 a
background (2 is the EXTBG layer in mode 7), 5 the sprites, 7 forced blank. main has 8 more where the colour math acts.
The sprite flags of $213E go to a second list: "line dot range time", one entry at each change in
the compared frame."""
import os, random, sys
import ppu_scenes

FIRST_DOT, WIDTH = 22, 256
LAYER_BACKDROP, LAYER_BLANK = 0, 7
# bits for each pixel of the backgrounds of each mode (mode 7: background 2 is the EXTBG layer)
DEPTHS = {0: (2, 2, 2, 2), 1: (4, 4, 2), 2: (4, 4), 3: (8, 4), 4: (8, 2), 5: (4, 2), 6: (4,), 7: (8, 7)}
OFFSET_MODES = (2, 4, 6)                      # the map of background 3 gives scrolls for each column
HIRES_MODES = (5, 6)                          # 512 pixels in a line
LAYER_OBJ = 5
O = 'obj'                                     # a sprite entry: (O, sprite priority)
# (background, priority bit) or (O, priority), from the front to the back
ORDER_MODE0 = ((O, 3), (0, 1), (1, 1), (O, 2), (0, 0), (1, 0), (O, 1), (2, 1), (3, 1), (O, 0), (2, 0), (3, 0))
ORDER_MODE1 = ((O, 3), (0, 1), (1, 1), (O, 2), (0, 0), (1, 0), (O, 1), (2, 1), (O, 0), (2, 0))
ORDER_MODE1_BG3 = ((2, 1), (O, 3), (0, 1), (1, 1), (O, 2), (0, 0), (1, 0), (O, 1), (O, 0), (2, 0))
ORDER_TWO = ((O, 3), (0, 1), (O, 2), (1, 1), (O, 1), (0, 0), (O, 0), (1, 0))       # modes 2 to 5
ORDER_ONE = ((O, 3), (0, 1), (O, 2), (O, 1), (0, 0), (O, 0))                       # mode 6
ORDER_MODE7 = ((O, 3), (O, 2), (O, 1), (0, 0), (O, 0))                            # no priority bit
ORDER_EXTBG = ((O, 3), (O, 2), (1, 1), (O, 1), (0, 0), (O, 0), (1, 0))             # mode 7, $2133 bit 6
# width and height of the two sprite sizes, for each value of $2101 bits 7 to 5
OBJ_SIZES = (((8, 8), (16, 16)), ((8, 8), (32, 32)), ((8, 8), (64, 64)), ((16, 16), (32, 32)),
             ((16, 16), (64, 64)), ((32, 32), (64, 64)), ((16, 32), (32, 64)), ((16, 32), (32, 32)))
OBJ_RANGE, OBJ_TILES = 32, 34                 # sprites and 8 x 8 tile lines in one screen line
PPU1_VERSION, PPU2_VERSION = 1, 3
# write-only addresses that read back the data latch of the PPU1
READ_MDR1 = {0x2100 + x * 0x10 + n for x in range(3) for n in (4, 5, 6, 8, 9, 10)}

# the registers that tb_ppu_regs compares, in the order of its numbers
REGISTERS = ('inidisp obsel oam_reload oam_prio bgmode mosaic bg1sc bg2sc bg3sc bg4sc bg12nba bg34nba '
             'bg1hofs bg2hofs bg3hofs bg4hofs bg1vofs bg2vofs bg3vofs bg4vofs m7hofs m7vofs vmain vmadd '
             'm7sel m7a m7b m7c m7d m7x m7y w12sel w34sel wobjsel wh0 wh1 wh2 wh3 wbglog wobjlog '
             'tm ts tmw tsw cgwsel cgadsub col_r col_g col_b setini oam_addr cg_addr').split()
SIMPLE = {0x01: 'obsel', 0x05: 'bgmode', 0x06: 'mosaic', 0x07: 'bg1sc', 0x08: 'bg2sc', 0x09: 'bg3sc',
          0x0A: 'bg4sc', 0x0B: 'bg12nba', 0x0C: 'bg34nba', 0x15: 'vmain', 0x1A: 'm7sel',
          0x23: 'w12sel', 0x24: 'w34sel', 0x25: 'wobjsel', 0x26: 'wh0', 0x27: 'wh1', 0x28: 'wh2',
          0x29: 'wh3', 0x2A: 'wbglog', 0x2B: 'wobjlog', 0x2C: 'tm', 0x2D: 'ts', 0x2E: 'tmw',
          0x2F: 'tsw', 0x30: 'cgwsel', 0x31: 'cgadsub', 0x33: 'setini'}
MODE7 = {0x1B: ('m7a', 0xFFFF), 0x1C: ('m7b', 0xFFFF), 0x1D: ('m7c', 0xFFFF), 0x1E: ('m7d', 0xFFFF),
         0x1F: ('m7x', 0x1FFF), 0x20: ('m7y', 0x1FFF)}


def signed(value, bits):
    return value - (1 << bits) if value >> (bits - 1) else value


def remap(address, mode):
    """The word that a VRAM access uses: the low 8, 9, or 10 bits rotate left by 3."""
    if mode:
        n = 7 + mode
        low = address & ((1 << n) - 1)
        low = ((low << 3) | (low >> (n - 3))) & ((1 << n) - 1)
        address = (address & ~((1 << n) - 1)) | low
    return address & 0x7FFF


class Ppu:
    def __init__(self):
        for name in REGISTERS:
            setattr(self, name, 0)
        self.inidisp = 0x80                    # after reset: forced blank
        self.m7a, self.mul_b = 0xFFFF, 0xFF    # documented power-up values: the product reads 1
        self.cgram = [0] * 256
        self.cg_low = 0                        # the first byte of a word, until the second one comes
        self.cg_byte = 0                       # one flip-flop for $2122 and $213B
        self.vram = [0] * 0x8000
        self.vram_buffer = 0
        self.oam = [0] * 544
        self.oam_latch = 0
        self.bgofs_latch = self.bghofs_latch = self.m7_latch = 0
        self.ophct = self.opvct = 0x1FF
        self.ophct_byte = self.opvct_byte = 0
        self.latched = 0
        self.gate = 1                          # the latch pin: $4201 bit 7
        self.mdr1 = self.mdr2 = 0
        # position, given by the timing unit
        self.v = self.h = self.field = self.pal = 0
        self.vblank = False
        # sprites: the chosen ones, the pixels of the next line and of this line, the flags
        self.obj_chosen = []
        self.obj_next, self.obj_now = {}, {}
        self.obj_range_dot = None
        self.obj_time_pending = False
        self.range_over = self.time_over = 0
        # mosaic: the line where the blocks start
        self.mosaic_start = 1
        # colour math: the palette of the front sprite, and the choices of the pixel before this one
        self.found_high = False
        self.before = None

    # ---- position ----
    def last_line(self):
        """The last line of the picture: 224, or 239 with overscan ($2133 bit 2)."""
        return 239 if self.setini & 4 else 224

    def in_vblank(self):
        return self.vblank                     # set at the start of a line

    def set_gate(self, gate):
        """The latch pin. From 1 to 0 it latches the counters."""
        if self.gate and not gate:
            self.ophct, self.opvct, self.latched = self.h, self.v, 1
        self.gate = gate

    def position(self, v, h, field=0, pal=0):
        was = self.in_vblank()
        self.v, self.h, self.field, self.pal = v, h, field, pal
        self.vblank = v > self.last_line()
        if self.in_vblank() and not was and not self.inidisp & 0x80:
            self.reload_oam()

    def blank(self):
        return bool(self.inidisp & 0x80) or self.in_vblank()

    # ---- helpers ----
    def reload_oam(self):
        self.oam_addr = (self.oam_reload & 0x1FF) << 1

    @staticmethod
    def oam_index(a):
        return a if a < 0x200 else 0x200 | (a & 0x1F)

    def vram_load(self):
        if self.blank():                       # in the active display the buffer keeps its value
            self.vram_buffer = self.vram[remap(self.vmadd, (self.vmain >> 2) & 3)]

    def vram_step(self):
        self.vmadd = (self.vmadd + (1, 32, 128, 128)[self.vmain & 3]) & 0xFFFF

    # ---- writes ----
    def write(self, addr, data):
        r = addr - 0x2100
        # a new size, or the first layer with the mosaic, starts new blocks at this line
        if r == 0x06 and (data >> 4 != self.mosaic >> 4 or (not self.mosaic & 15 and data & 15)):
            self.mosaic_start = self.v
        if r in SIMPLE:
            setattr(self, SIMPLE[r], data)
        elif r == 0x00:
            if self.v == self.last_line() + 1 and self.inidisp & 0x80:      # first line of the vertical blank
                self.reload_oam()
            self.inidisp = data
        elif r == 0x02:
            self.oam_reload = (self.oam_reload & 0x100) | data
            self.reload_oam()
        elif r == 0x03:
            self.oam_reload = ((data & 1) << 8) | (self.oam_reload & 0xFF)
            self.oam_prio = data >> 7
            self.reload_oam()
        elif r == 0x04:
            a = self.oam_addr
            if not a & 1:
                self.oam_latch = data
            if self.blank():                   # a write in the active display is lost (approximation)
                if a >= 0x200:
                    self.oam[self.oam_index(a)] = data
                elif a & 1:
                    self.oam[a - 1], self.oam[a] = self.oam_latch, data
            self.oam_addr = (a + 1) & 0x3FF
        elif 0x0D <= r <= 0x14:
            bg = (r - 0x0D) // 2 + 1
            if (r - 0x0D) % 2 == 0:
                value = (data << 8) | (self.bgofs_latch & ~7) | (self.bghofs_latch & 7)
                setattr(self, 'bg%dhofs' % bg, value & 0x3FF)
                self.bgofs_latch = self.bghofs_latch = data
            else:
                setattr(self, 'bg%dvofs' % bg, ((data << 8) | self.bgofs_latch) & 0x3FF)
                self.bgofs_latch = data
            if r in (0x0D, 0x0E):
                setattr(self, 'm7hofs' if r == 0x0D else 'm7vofs', ((data << 8) | self.m7_latch) & 0x1FFF)
                self.m7_latch = data
        elif r in (0x16, 0x17):
            if r == 0x16:
                self.vmadd = (self.vmadd & 0xFF00) | data
            else:
                self.vmadd = (data << 8) | (self.vmadd & 0xFF)
            self.vram_load()
        elif r in (0x18, 0x19):
            high = r - 0x18
            if self.blank():
                a = remap(self.vmadd, (self.vmain >> 2) & 3)
                if high:
                    self.vram[a] = (self.vram[a] & 0x00FF) | (data << 8)
                else:
                    self.vram[a] = (self.vram[a] & 0xFF00) | data
            if self.vmain >> 7 == high:
                self.vram_step()
        elif r in MODE7:
            name, mask = MODE7[r]
            setattr(self, name, ((data << 8) | self.m7_latch) & mask)
            self.m7_latch = data
            if r == 0x1C:
                self.mul_b = data
        elif r == 0x21:
            self.cg_addr = data
            self.cg_byte = 0
        elif r == 0x22:
            if self.cg_byte == 0:
                self.cg_low = data
            else:                              # accepted at any time (approximation)
                self.cgram[self.cg_addr] = ((data & 0x7F) << 8) | self.cg_low
                self.cg_addr = (self.cg_addr + 1) & 0xFF
            self.cg_byte ^= 1
        elif r == 0x32:
            if data & 0x20:
                self.col_r = data & 31
            if data & 0x40:
                self.col_g = data & 31
            if data & 0x80:
                self.col_b = data & 31

    # ---- reads ----
    def read(self, addr, gate=None):
        """gate: bit 7 of $4201, which lets the counters latch. Without it: the pin (set_gate)."""
        gate = self.gate if gate is None else gate
        r = addr - 0x2100
        if r in (0x34, 0x35, 0x36):
            product = signed(self.m7a, 16) * signed(self.mul_b, 8) & 0xFFFFFF
            self.mdr1 = (product >> (8 * (r - 0x34))) & 0xFF
            return self.mdr1
        if r == 0x37:
            if gate:
                self.ophct, self.opvct, self.latched = self.h, self.v, 1
            return 0                            # the open bus of the processor: not modelled
        if r == 0x38:
            self.mdr1 = self.oam[self.oam_index(self.oam_addr)]
            self.oam_addr = (self.oam_addr + 1) & 0x3FF
            return self.mdr1
        if r in (0x39, 0x3A):
            high = r - 0x39
            self.mdr1 = (self.vram_buffer >> (8 * high)) & 0xFF
            if self.vmain >> 7 == high:
                self.vram_load()               # from the old address
                self.vram_step()
            return self.mdr1
        if r == 0x3B:
            word = self.cgram[self.cg_addr]
            if self.cg_byte == 0:
                self.mdr2 = word & 0xFF
            else:
                self.mdr2 = (self.mdr2 & 0x80) | (word >> 8)
                self.cg_addr = (self.cg_addr + 1) & 0xFF
            self.cg_byte ^= 1
            return self.mdr2
        if r in (0x3C, 0x3D):
            counter, flip = ('ophct', 'ophct_byte') if r == 0x3C else ('opvct', 'opvct_byte')
            value = getattr(self, counter)
            if getattr(self, flip):
                self.mdr2 = (self.mdr2 & 0xFE) | (value >> 8)
            else:
                self.mdr2 = value & 0xFF
            setattr(self, flip, getattr(self, flip) ^ 1)
            return self.mdr2
        if r == 0x3E:
            self.mdr1 = (self.time_over << 7) | (self.range_over << 6) | (self.mdr1 & 0x10) | PPU1_VERSION
            return self.mdr1
        if r == 0x3F:
            self.mdr2 = ((self.field << 7) | (self.latched << 6) | (self.mdr2 & 0x20) | (self.pal << 4)
                         | PPU2_VERSION)
            if gate:
                self.latched = 0
            self.ophct_byte = self.opvct_byte = 0
            return self.mdr2
        return self.mdr1 if addr in READ_MDR1 else 0

    # ---- sprites ----
    def sprite(self, i):
        """The sprite i of the sprite memory, with its size."""
        x_low, y, tile, attr = self.oam[4 * i:4 * i + 4]
        extra = self.oam[512 + i // 4] >> (2 * (i % 4))
        width, height = OBJ_SIZES[self.obsel >> 5][(extra >> 1) & 1]
        return {'x': x_low | ((extra & 1) << 8), 'y': y, 'tile': tile | ((attr & 1) << 8),
                'palette': (attr >> 1) & 7, 'priority': (attr >> 4) & 3, 'mirror_x': (attr >> 6) & 1,
                'mirror_y': attr >> 7, 'width': width, 'height': height}

    @staticmethod
    def sliver_places(s):
        """(column, screen position) of each 8-pixel column of a sprite that counts for the 34."""
        x = s['x']
        left = x - 512 if x > 256 else x
        out = []
        for column in range(s['width'] // 8):
            at = left + 8 * column
            if x == 256 or -8 < at < 256:      # X = -256 counts all its columns (a fault of the chip)
                out.append((column, at))
        return out

    def choose_sprites(self, line):
        """The sprites of the screen line after `line`, in their order of priority. Also set the dot
        where the range flag comes, and note a time overflow."""
        first = (self.oam_reload >> 1) & 127 if self.oam_prio else 0
        chosen = []
        for k in range(128):
            s = self.sprite((first + k) & 127)
            row = (line - s['y']) & 255
            interlace = (self.setini >> 1) & 1       # sprite interlace: half as high
            if row >= s['height'] >> interlace:
                continue
            if not (s['x'] <= 256 or s['x'] + s['width'] > 512):      # fully left or right of the screen
                continue
            if len(chosen) == OBJ_RANGE:
                self.obj_range_dot = 2 * k
                break
            s['row'] = 2 * row + self.field if interlace else row
            chosen.append(s)
        self.obj_chosen = chosen
        self.obj_time_pending = sum(len(self.sliver_places(s)) for s in chosen) > OBJ_TILES

    def sliver_words(self, s, column):
        """The two video memory words of the line of one 8 x 8 tile of a sprite."""
        width, height, row = s['width'], s['height'], s['row']
        if s['mirror_y']:
            if width == height:
                row = height - 1 - row
            elif row < width:                  # a high sprite mirrors as two squares
                row = width - 1 - row
            else:
                row = 3 * width - 1 - row
        if s['mirror_x']:
            column = width // 8 - 1 - column
        low = ((s['tile'] & 15) + column) & 15                 # no carry from the column to the row
        high = (((s['tile'] >> 4) & 15) + row // 8) & 15
        address = ((self.obsel & 7) << 13) + ((high * 16 + low) << 4) + (row & 7)
        if s['tile'] & 0x100:
            address += (((self.obsel >> 3) & 3) + 1) << 12
        return self.vram[address & 0x7FFF], self.vram[(address + 8) & 0x7FFF]

    def fetch_sprites(self):
        """The sprite pixels of the next line: {x: (priority, palette, colour number)}."""
        pixels = {}
        left = OBJ_TILES
        for s in reversed(self.obj_chosen):    # the last one first: the first one ends in front
            for column, at in self.sliver_places(s):
                if not left:
                    return pixels
                left -= 1
                if s['x'] == 256:
                    continue
                first, second = self.sliver_words(s, column)
                for n in range(8):
                    bit = n if s['mirror_x'] else 7 - n
                    number = (((first >> bit) & 1) | (((first >> (bit + 8)) & 1) << 1)
                              | (((second >> bit) & 1) << 2) | (((second >> (bit + 8)) & 1) << 3))
                    if number and 0 <= at + n < 256:
                        pixels[at + n] = (s['priority'], s['palette'], number)
        return pixels

    def sprite_dot(self, v, h):
        """The work of the sprite unit at the start of dot h of line v."""
        black = bool(self.inidisp & 0x80)
        if h == 0:
            self.obj_now, self.obj_next = self.obj_next, {}
            if self.obj_time_pending:
                self.time_over, self.obj_time_pending = 1, False
            if v == 0 and not black:           # the end of the vertical blank
                self.range_over = self.time_over = 0
            self.obj_chosen, self.obj_range_dot = [], None
            if v < self.last_line() and not black:
                self.choose_sprites(v)
        if h == self.obj_range_dot:
            self.range_over = 1
        if h == 278 and not black:
            self.obj_next = self.fetch_sprites()

    # ---- picture ----
    def map_word(self, n, px, py):
        """The map word of background n for the position (px, py) in its own pixels (256 wide)."""
        big = (self.bgmode >> (4 + n)) & 1
        wide = 0 if (self.bgmode & 7) in HIRES_MODES else big      # 512 modes: 8 columns of 256
        sc = (self.bg1sc, self.bg2sc, self.bg3sc, self.bg4sc)[n]
        tx, ty = px >> (3 + wide), py >> (3 + big)
        where = ((sc >> 2) << 10) + (ty % 32) * 32 + tx % 32
        right, below = sc & 1 and (tx >> 5) & 1, sc & 2 and (ty >> 5) & 1
        if right:
            where += 0x400
        if below:
            where += 0x800 if sc & 1 else 0x400
        return self.vram[where & 0x7FFF]

    def scrolls(self, n, x):
        """The scroll of background n for screen pixel x, with the offset of its column."""
        hofs = (self.bg1hofs, self.bg2hofs, self.bg3hofs, self.bg4hofs)[n]
        vofs = (self.bg1vofs, self.bg2vofs, self.bg3vofs, self.bg4vofs)[n]
        mode = self.bgmode & 7
        column = (x + (hofs & 7)) >> 3
        if mode not in OFFSET_MODES or n > 1 or column == 0:      # the first column keeps its scroll
            return hofs, vofs
        at_x = ((column - 1) * 8 + (self.bg3hofs & ~7)) & 0x3FF
        first = self.map_word(2, at_x, self.bg3vofs)
        if mode == 4:                          # one word: bit 15 says which scroll it replaces
            across, down = (0, first) if first & 0x8000 else (first, 0)
        else:
            across, down = first, self.map_word(2, at_x, (self.bg3vofs + 8) & 0x3FF)
        valid = 0x2000 << n
        if across & valid:
            hofs = (hofs & 7) | (across & 0x3F8)
        if down & valid:
            vofs = down & 0x3FF
        return hofs, vofs

    def background(self, n, x, line, half):
        """The pixel of background n (0 to 3) at screen pixel x: (colour number, priority bit,
        palette), or None if transparent. half: the pixel of the pair in a 512 mode (0 or 1)."""
        mode = self.bgmode & 7
        if mode == 7:
            return self.mode7(n, x, line)
        depth = DEPTHS[mode][n]
        hires = mode in HIRES_MODES
        big = (self.bgmode >> (4 + n)) & 1
        if self.mosaic & (1 << n):             # the block shows its upper left pixel
            size = (self.mosaic >> 4) + 1
            x -= x % size
            line -= (line - self.mosaic_start) % size
            half = 0                           # 512 modes: the left pixel of the pair
        hofs, vofs = self.scrolls(n, x)
        px = (x + hofs) & 0x3FF
        if hires and self.setini & 1:          # interlace in the 512 modes: row 2v + field
            line = 2 * line + (0 if self.mosaic & (1 << n) else self.field)
        py = (line + vofs) & 0x3FF
        entry = self.map_word(n, px, py)
        tile, palette, priority = entry & 0x3FF, (entry >> 10) & 7, (entry >> 13) & 1
        mirror_x, mirror_y = (entry >> 14) & 1, entry >> 15
        fy = py & 7
        if big:                                # the lower half of a high tile: tile n + 16
            tile += 16 * (((py >> 3) & 1) ^ mirror_y)
        if hires:                              # 16 pixels of 512: tiles n and n + 1
            fine = (px & 7) * 2 + half
            if mirror_x:
                fine = 15 - fine
            tile += fine >> 3
            fx = fine & 7
        else:
            fx = px & 7
            if big:
                tile += ((px >> 3) & 1) ^ mirror_x
            if mirror_x:
                fx = 7 - fx
        if mirror_y:
            fy = 7 - fy
        base = (self.bg12nba, self.bg12nba >> 4, self.bg34nba, self.bg34nba >> 4)[n] & 15
        start = (base << 12) + (tile & 0x3FF) * depth * 4 + fy
        number = 0
        for pair in range(depth // 2):         # two bit planes in each word
            word = self.vram[(start + 8 * pair) & 0x7FFF]
            number |= ((word >> (7 - fx)) & 1) << (2 * pair)
            number |= ((word >> (15 - fx)) & 1) << (2 * pair + 1)
        if not number:
            return None
        return (number, priority, palette)

    @staticmethod
    def clip(a):
        """Scroll minus centre: bit 13 is the sign, the low 10 bits stay."""
        return a | ~0x3FF if a & 0x2000 else a & 0x3FF

    def mode7(self, n, x, line):
        """The pixel of background n in mode 7 (1: the EXTBG layer): (colour number, priority bit, 0),
        or None if transparent."""
        size = (self.mosaic >> 4) + 1
        if self.mosaic & (2 if n else 1):      # horizontal blocks: bit 1 for the EXTBG layer
            x -= x % size
        if self.mosaic & 1:                    # vertical blocks: bit 0 for both layers
            line -= (line - self.mosaic_start) % size
        if self.m7sel & 1:
            x ^= 255
        if self.m7sel & 2:
            line ^= 255
        a, b, c, d = (signed(r, 16) for r in (self.m7a, self.m7b, self.m7c, self.m7d))
        cx, cy = signed(self.m7x, 13), signed(self.m7y, 13)
        h = self.clip(signed(self.m7hofs, 13) - cx)
        v = self.clip(signed(self.m7vofs, 13) - cy)
        vx = ((a * h) & ~63) + ((b * v) & ~63) + ((b * line) & ~63) + (cx << 8) + a * x
        vy = ((c * h) & ~63) + ((d * v) & ~63) + ((d * line) & ~63) + (cy << 8) + c * x
        px, py = vx >> 8, vy >> 8
        fill = self.m7sel >> 6
        if fill >= 2 and not (0 <= px < 1024 and 0 <= py < 1024):
            if fill == 2:                      # outside the field: transparent
                return None
            tile = 0                           # outside the field: tile 0
        else:                                  # inside, or the field repeats
            tile = self.vram[((py & 0x3FF) >> 3) * 128 + ((px & 0x3FF) >> 3)] & 0xFF
        value = self.vram[tile * 64 + (py & 7) * 8 + (px & 7)] >> 8
        priority = 0
        if n:
            value, priority = value & 0x7F, value >> 7
        if not value:
            return None
        return (value, priority, 0)

    def colour_number(self, n, number, palette):
        mode = self.bgmode & 7
        depth = DEPTHS[mode][n]
        if depth == 8:
            return number
        if mode == 0:
            return n * 32 + palette * 4 + number
        return palette * (1 << depth) + number

    # ---- windows ----
    def windows(self, x):
        """For screen pixel x: one value for the backgrounds 1 to 4, the sprites, and the colour window."""
        in1 = self.wh0 <= x <= self.wh1
        in2 = self.wh2 <= x <= self.wh3
        out = []
        for sel, how in ((self.w12sel, self.wbglog), (self.w12sel >> 4, self.wbglog >> 2),
                         (self.w34sel, self.wbglog >> 4), (self.w34sel >> 4, self.wbglog >> 6),
                         (self.wobjsel, self.wobjlog), (self.wobjsel >> 4, self.wobjlog >> 2)):
            use1, use2 = sel & 2, sel & 8
            v1 = in1 != bool(sel & 1)
            v2 = in2 != bool(sel & 4)
            if use1 and use2:
                value = (v1 or v2, v1 and v2, v1 != v2, v1 == v2)[how & 3]
            elif use1:
                value = v1
            elif use2:
                value = v2
            else:
                value = False
            out.append(value)
        return out

    @staticmethod
    def blend(a, b, subtract, half):
        """Colour math on the three parts: add or subtract, halve, keep from 0 to 31."""
        out = 0
        for shift in (0, 5, 10):
            x, y = (a >> shift) & 31, (b >> shift) & 31
            value = max(x - y, 0) if subtract else x + y
            if half:
                value >>= 1
            out |= min(value, 31) << shift
        return out

    def screen(self, x, line, enabled, half):
        """(colour, layer) of one screen: enabled is $212C or $212D."""
        mode = self.bgmode & 7
        if mode == 0:
            order = ORDER_MODE0
        elif mode == 1:
            order = ORDER_MODE1_BG3 if self.bgmode & 8 else ORDER_MODE1
        elif mode in (2, 3, 4, 5):
            order = ORDER_TWO
        elif mode == 6:
            order = ORDER_ONE
        else:
            order = ORDER_EXTBG if self.setini & 0x40 else ORDER_MODE7
        pixels = {}
        for n, priority in order:
            if n == O:
                found = self.obj_now.get(x) if enabled & 16 else None
                if found and found[0] == priority:
                    self.found_high = found[1] >= 4
                    return self.cgram[128 + found[1] * 16 + found[2]], LAYER_OBJ
                continue
            if not enabled & (1 << n):
                continue
            if n not in pixels:
                pixels[n] = self.background(n, x, line, half)
            found = pixels[n]
            if found and found[1] == priority:
                number, _, palette = found
                if n == 0 and mode in (3, 4, 7) and self.cgwsel & 1:     # direct colour
                    red = ((number & 7) << 2) | ((palette & 1) << 1)
                    green = (((number >> 3) & 7) << 2) | (palette & 2)
                    blue = (((number >> 6) & 3) << 3) | (palette & 4)
                    return red | (green << 5) | (blue << 10), n + 1
                return self.cgram[self.colour_number(n, number, palette)], n + 1
        return self.cgram[0], LAYER_BACKDROP

    def pixel(self, x, line):
        """(left colour, right colour, brightness, main layer + 8 with math, sub layer)."""
        bright = self.inidisp & 15
        hires = (self.bgmode & 7) in HIRES_MODES or bool(self.setini & 8)     # pseudo hires: $2133 bit 3
        window = self.windows(x)
        hidden = sum(1 << n for n in range(5) if window[n])
        main, main_layer = self.screen(x, line, self.tm & ~(self.tmw & hidden), 1)
        high = main_layer == LAYER_OBJ and self.found_high
        sub, sub_layer = self.screen(x, line, self.ts & ~(self.tsw & hidden), 0)
        fixed = self.col_r | (self.col_g << 5) | (self.col_b << 10)
        under = sub if sub_layer else fixed                 # an empty sub screen: the fixed colour
        inside = window[5]
        clip = (False, not inside, inside, True)[self.cgwsel >> 6]
        prevent = (False, not inside, inside, True)[(self.cgwsel >> 4) & 3]
        bit = (5, 0, 1, 2, 3, 4)[main_layer]
        math = bool(self.cgadsub & (1 << bit)) and not prevent
        if main_layer == LAYER_OBJ and not high:            # the sprite groups 0 to 3 never take part
            math = False
        from_sub = bool(self.cgwsel & 2)
        base = 0 if clip else main
        subtract = bool(self.cgadsub & 0x80)
        half = bool(self.cgadsub & 0x40) and not clip and not (from_sub and not sub_layer)
        right = self.blend(base, under if from_sub else fixed, subtract, half) if math else base
        left = right
        if hires:                       # the left pixel takes the choices of the main pixel before it
            before = self.before if x else None
            left = 0 if before and before['clip'] else sub      # an empty sub screen: colour 0
            if before and before['math']:
                # the operand is the main colour as it was, also when it was clipped
                left = self.blend(left, before['main'] if from_sub else fixed, subtract, before['half'])
        self.before = {'clip': clip, 'math': math, 'half': half, 'main': main}
        if self.inidisp & 0x80:
            return (0, 0, bright, LAYER_BLANK, LAYER_BLANK)
        return (left, right, bright, main_layer + 8 * math, sub_layer)


def render(scene, root=ppu_scenes.ROOT, flags=None):
    """The lines of the dump of the compared frame. flags: a list that receives the changes of the
    sprite flags in that frame, as "line dot range time"."""
    ppu = Ppu()
    if 'cgram' in scene['loads']:
        words = open(os.path.join(root, scene['loads']['cgram'])).read().split()
        ppu.cgram[:len(words)] = [int(w, 16) & 0x7FFF for w in words]
    if 'vram' in scene['loads']:
        for where, word in ppu_scenes.read_vram(os.path.join(root, scene['loads']['vram'])):
            ppu.vram[where] = word
    if 'oam' in scene['loads']:
        values = [int(b, 16) for b in open(os.path.join(root, scene['loads']['oam'])).read().split()]
        ppu.oam[:len(values)] = values
    def by_dot(writes):
        found = {}
        for v, h, a, d in writes:
            found.setdefault((v, h), []).append((a, d))
        return found

    at = by_dot(scene['writes'])        # the same writes in each frame
    lines = []
    for frame in range(scene['compare'] + 1):
        if 'frames_writes' in scene:    # or the writes of each frame (sim/hdma_run.py)
            at = by_dot(scene['frames_writes'].get(frame, []))
        ppu.field = frame & 1
        v = -1
        while True:
            # with interlace, field 0 has one line more
            if v >= ppu_scenes.LINES[scene['region']] - 1 + (ppu.setini & 1 and not ppu.field):
                break
            v += 1
            ppu.v = v
            ppu.vblank = v > ppu.last_line()
            if v == 1:                         # the first line of the picture starts the blocks
                ppu.mosaic_start = 1
            row = []
            for h in range(ppu_scenes.DOTS):
                before = (ppu.range_over, ppu.time_over)
                ppu.sprite_dot(v, h)
                if flags is not None and frame == scene['compare'] and before != (ppu.range_over, ppu.time_over):
                    flags.append("%d %d %d %d" % (v, h, ppu.range_over, ppu.time_over))
                if 1 <= v <= ppu.last_line() and FIRST_DOT <= h < FIRST_DOT + WIDTH:
                    left, right, bright, main, sub = ppu.pixel(h - FIRST_DOT, v)
                    row += ["%s:%x:%d:%d" % (format(colour, '015b'), bright, main, sub) for colour in (left, right)]
                for a, d in at.get((v, h), []):
                    ppu.write(a, d)
            if row and frame == scene['compare']:
                lines.append(' '.join(row))
    return lines


# ---- random register accesses ------------------------------------------------------------------

def register_stimulus(seed, count):
    """Command lines for tb/tb_ppu_regs.v:
       P line dot field pal   position from the timing unit (decimal)
       W address data         write (hexadecimal)
       R address value        read, with the expected value
       C number value         internal register REGISTERS[number]
       V / G / O address value   a word of the VRAM or of the colour memory, a byte of the OAM"""
    rng = random.Random(seed)
    ppu = Ppu()
    out, done = [], [0]

    def move():
        v = rng.choice((0, 1, 100, 224, 225, 226, 261, rng.randrange(262)))
        h, field, pal = rng.randrange(340), rng.randrange(2), int(rng.random() < 0.2)
        ppu.position(v, h, field, pal)
        out.append("P %x %x %x %x" % (v, h, field, pal))

    def w(a, d):
        ppu.write(a, d)
        out.append("W %x %x" % (a, d))
        done[0] += 1

    def r(a):
        value = ppu.read(a)
        out.append("R %x %x" % (a, value))
        done[0] += 1

    def pin():
        gate = int(rng.random() < 0.6)
        ppu.set_gate(gate)
        out.append("H %x" % gate)

    def check():
        for n, name in enumerate(REGISTERS):
            out.append("C %x %x" % (n, getattr(ppu, name)))

    def screen(on):
        w(0x2100, rng.randrange(16) if on else 0x80 | rng.randrange(16))

    def vram_burst():
        w(0x2115, rng.randrange(256) if rng.random() < 0.5 else rng.choice((0x80, 0x00, 0x84, 0x08, 0x8C)))
        base = rng.choice((0, 0x20, 0x80, 0x400, 0x7FF0, 0x8000, 0xFFFF))
        w(0x2116, (base + rng.randrange(8)) & 0xFF)
        w(0x2117, base >> 8)
        for _ in range(rng.randrange(4, 24)):
            if rng.random() < 0.5:
                w(rng.choice((0x2118, 0x2119)), rng.randrange(256))
            else:
                r(rng.choice((0x2139, 0x213A)))

    def oam_burst():
        w(0x2102, rng.choice((0, 1, 0x7F, 0xFF, rng.randrange(256))))
        w(0x2103, rng.choice((0, 0, 1, 0x80, 0x81, rng.randrange(256))))
        for _ in range(rng.randrange(4, 24)):
            if rng.random() < 0.65:
                w(0x2104, rng.randrange(256))
            else:
                r(0x2138)

    def cg_burst():
        w(0x2121, rng.choice((0, 1, 255, rng.randrange(256))))
        for _ in range(rng.randrange(3, 16)):
            if rng.random() < 0.6:
                w(0x2122, rng.randrange(256))
            else:
                r(0x213B)

    def mixed():
        for _ in range(rng.randrange(4, 30)):
            x = rng.random()
            if x < 0.30:
                a = rng.choice((0x210D, 0x210E, 0x210F, 0x2110, 0x2111, 0x2112, 0x2113, 0x2114,
                                0x211B, 0x211C, 0x211D, 0x211E, 0x211F, 0x2120))
                w(a, rng.randrange(256))
            elif x < 0.50:
                w(rng.randrange(0x2101, 0x2134), rng.randrange(256))
            elif x < 0.62:
                r(rng.choice((0x2134, 0x2135, 0x2136)))
            elif x < 0.80:
                r(rng.choice((0x2137, 0x213C, 0x213C, 0x213D, 0x213D, 0x213E, 0x213F)))
            else:
                r(rng.randrange(0x2100, 0x2140))

    r(0x2134)                                  # the values after reset
    r(0x213C)
    r(0x213C)
    r(0x213F)
    move()
    checks = 0
    while done[0] < count:
        if rng.random() < 0.35:
            move()
        if rng.random() < 0.25:
            screen(rng.random() < 0.5)
        if rng.random() < 0.15:
            pin()
        rng.choice((vram_burst, oam_burst, cg_burst, mixed, mixed))()
        if done[0] // 200 > checks:
            checks = done[0] // 200
            check()
    check()
    out += ["V %x %x" % (a, v) for a, v in enumerate(ppu.vram) if v]
    out += ["G %x %x" % (a, v) for a, v in enumerate(ppu.cgram)]
    out += ["O %x %x" % (a, v) for a, v in enumerate(ppu.oam)]
    return out


if __name__ == '__main__':
    if len(sys.argv) == 5 and sys.argv[1] == '--regs':
        with open(sys.argv[4], 'w', newline='\n') as f:
            f.write('\n'.join(register_stimulus(int(sys.argv[2]), int(sys.argv[3]))) + '\n')
    elif len(sys.argv) == 3:
        with open(sys.argv[2], 'w', newline='\n') as f:
            f.write('\n'.join(render(ppu_scenes.parse(sys.argv[1]))) + '\n')
    else:
        raise SystemExit("use: ppu_ref.py <scene.scn> <dump.out> | --regs <seed> <count> <file>")
