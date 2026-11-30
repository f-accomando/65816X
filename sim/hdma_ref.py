"""Independent reference model of SNES (5A22) HDMA.

Derived only from public documentation (see NOTES.md for sources and
the choices made where sources disagree or are silent).

Interface:
    h = Hdma(channels)          # list of 8 dicts, kept and changed in place
    h.frame_start(enabled, read)        # HDMA init near the start of line 0
    h.line(enabled, read, write)        # HDMA work of one scanline

All bus accesses go through read(addr24) -> byte and write(addr24, byte).
B-bus registers are 0x002100 + low byte.

Time, in master clocks (docs/design/snes-timing.md, section 1): after frame_start() and line(),
"clocks" is the time of that work, and each write() happens "clock" master clocks after the start
of the work. A work takes 18, then slots of 8: one for each byte of a transfer, one for each channel
(its counter, or its first table read), and one for each byte of an address of data that it reads.
A byte of a transfer is written at the end of its slot. Without work, "clocks" is 0.
"""

# ---------------------------------------------------------------------------
# Timing facts (data only; the caller decides when to call the methods).
# ---------------------------------------------------------------------------
TIMING = {
    # Per-line HDMA runs on V = 0 .. 224 (225 lines) when $2133 bit 2
    # (overscan) = 0, and on V = 0 .. 239 (240 lines) when overscan = 1.
    # Sources: wiki.superfamicom.org/dma-and-hdma ("V=0 to V=$e0, or
    # V=$ef with overscan"); wiki.superfamicom.org/timing ("0-224 or
    # 0-239"); bsnes/higan public behaviour (vcounter <= 224 / 239).
    'lines_224': (0, 224),
    'lines_239': (0, 239),
    # Init (frame_start): on V = 0, near H = 6 dots
    # (wiki.superfamicom.org/timing: "at about V=0 H=6"); bsnes places it
    # at about master clock 12..20 of line 0 (depends on DMA counter
    # alignment). It runs even if no line HDMA has yet run this frame.
    'init_line': 0,
    'init_dot_approx': 6,
    'init_master_clock_approx': (12, 24),
    # Per-line transfers: dot 278 of the line (wiki.superfamicom.org/timing:
    # "dot 278 of the scanline, or just after"); bsnes uses master clock
    # 1104 (= dot 276, 4 master clocks per dot) as the trigger position.
    'line_dot': 278,
    'line_master_clock': 1104,
    'source': 'wiki.superfamicom.org/timing, wiki.superfamicom.org/dma-and-hdma, '
              'bsnes/higan public HDMA behaviour; see NOTES.md',
}


def hdma_lines(overscan=False):
    """Return the list of scanlines (V) on which line() must be called.

    overscan False -> 224-line picture -> V 0..224 (225 calls).
    overscan True  -> 239-line picture -> V 0..239 (240 calls).
    frame_start() is called once per frame on V=0 before line(0).
    """
    last = 239 if overscan else 224
    return list(range(0, last + 1))


# Number of bytes of one HDMA unit per transfer mode (DMAP bits 2-0).
UNIT_LEN = (1, 2, 2, 4, 4, 4, 2, 4)

# B-bus offset of byte i of a unit, per transfer mode.
B_OFFSETS = (
    (0,),            # 0: +0
    (0, 1),          # 1: +0 +1
    (0, 0),          # 2: +0 +0
    (0, 0, 1, 1),    # 3: +0 +0 +1 +1
    (0, 1, 2, 3),    # 4: +0 +1 +2 +3
    (0, 1, 0, 1),    # 5: +0 +1 +0 +1
    (0, 0),          # 6: same as 2
    (0, 0, 1, 1),    # 7: same as 3
)


def b_address(bbad, mode, index):
    """24-bit B-bus address of byte `index` of a unit (wraps inside $21xx)."""
    return 0x002100 | ((bbad + B_OFFSETS[mode][index]) & 0xFF)


class Hdma:
    def __init__(self, channels, dummy_table_read=False):
        if len(channels) != 8:
            raise ValueError('need 8 channel dicts')
        self.ch = channels
        # Internal per-channel flags that are not visible in $43xx.
        # Power-on value: no channel completed, do_transfer False.
        self.do_transfer = [False] * 8
        self.completed = [False] * 8
        # Optional bsnes-style dummy read of the table byte each line
        # (off by default; see NOTES.md choice C9).
        self.dummy_table_read = dummy_table_read
        self.clocks = 0                  # the time of the last work
        self.clock = 0                   # the time of the write in progress

    START_CLOCKS = 18
    SLOT = 8

    # -- helpers ----------------------------------------------------------
    @staticmethod
    def _bit(enabled, n):
        return (enabled >> n) & 1 == 1

    def _active(self, enabled, n):
        return self._bit(enabled, n) and not self.completed[n]

    def _is_last_active(self, enabled, n):
        """True if no higher-numbered channel is still active."""
        for m in range(n + 1, 8):
            if self._active(enabled, m):
                return False
        return True

    def _slot(self):
        self.clocks += self.SLOT

    def _table_read(self, read, n):
        c = self.ch[n]
        a = c['a2a'] & 0xFFFF
        v = read(((c['a1b'] & 0xFF) << 16) | a) & 0xFF
        c['a2a'] = (a + 1) & 0xFFFF          # wraps inside the bank
        return v

    def _reload(self, enabled, read, n):
        """Called when the line counter's low 7 bits are 0: fetch next entry."""
        c = self.ch[n]
        cnt = self._table_read(read, n)
        c['ntrl'] = cnt
        self.completed[n] = (cnt == 0)
        self.do_transfer[n] = not self.completed[n]
        if c['dmap'] & 0x40:                  # indirect: 16-bit pointer
            self._slot()
            lo = self._table_read(read, n)
            if self.completed[n] and self._is_last_active(enabled, n):
                # Last active channel terminating in indirect mode:
                # only one pointer byte is read; it lands in the HIGH
                # byte and the low byte is $00 (NOTES.md choice C5).
                c['das'] = (lo << 8) & 0xFF00
                return
            self._slot()
            hi = self._table_read(read, n)
            c['das'] = ((hi << 8) | lo) & 0xFFFF

    # -- interface --------------------------------------------------------
    def frame_start(self, enabled, read):
        """HDMA init near V=0 H~6. enabled = $420C at that moment."""
        enabled &= 0xFF
        self.clocks = self.START_CLOCKS if enabled else 0
        for n in range(8):
            self.completed[n] = False
            self.do_transfer[n] = False
        if enabled == 0:
            # No init happens; flags stay cleared (fullsnes "case 1").
            return
        for n in range(8):
            # do_transfer is set for every channel, enabled or not
            # (bsnes behaviour; explains fullsnes "case 2").
            self.do_transfer[n] = True
            if not self._bit(enabled, n):
                continue
            c = self.ch[n]
            c['a2a'] = c['a1t'] & 0xFFFF
            c['ntrl'] = 0
            self._slot()
            self._reload(enabled, read, n)

    def line(self, enabled, read, write):
        """Per-line HDMA (dot ~278). enabled = $420C at that moment."""
        enabled &= 0xFF
        self.clocks = self.START_CLOCKS if any(self._active(enabled, n) for n in range(8)) else 0
        # Pass 1: transfers, channel 0 .. 7.
        for n in range(8):
            if not self._active(enabled, n) or not self.do_transfer[n]:
                continue
            c = self.ch[n]
            mode = c['dmap'] & 7
            b_to_a = bool(c['dmap'] & 0x80)
            indirect = bool(c['dmap'] & 0x40)
            for i in range(UNIT_LEN[mode]):
                if indirect:
                    a16 = c['das'] & 0xFFFF
                    abus = ((c['dasb'] & 0xFF) << 16) | a16
                    c['das'] = (a16 + 1) & 0xFFFF
                else:
                    a16 = c['a2a'] & 0xFFFF
                    abus = ((c['a1b'] & 0xFF) << 16) | a16
                    c['a2a'] = (a16 + 1) & 0xFFFF
                bbus = b_address(c['bbad'] & 0xFF, mode, i)
                self._slot()
                self.clock = self.clocks
                if b_to_a:
                    write(abus, read(bbus) & 0xFF)
                else:
                    write(bbus, read(abus) & 0xFF)
        # Pass 2: counters and reloads, channel 0 .. 7.
        for n in range(8):
            if not self._active(enabled, n):
                continue
            c = self.ch[n]
            self._slot()
            cnt = (c['ntrl'] - 1) & 0xFF
            c['ntrl'] = cnt
            self.do_transfer[n] = bool(cnt & 0x80)
            if cnt & 0x7F == 0:
                self._reload(enabled, read, n)
            elif self.dummy_table_read:
                read(((c['a1b'] & 0xFF) << 16) | (c['a2a'] & 0xFFFF))
