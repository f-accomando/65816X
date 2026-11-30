"""Hand-computed examples for hdma_ref.py. Run: python hdma_ref_test.py"""
import unittest

from hdma_ref import Hdma, hdma_lines, TIMING


def blank():
    return [dict(dmap=0, bbad=0, a1t=0, a1b=0, das=0, dasb=0, a2a=0, ntrl=0)
            for _ in range(8)]


class Bus:
    def __init__(self):
        self.mem = {}
        self.log = []          # ('r'|'w', addr, value)

    def load(self, addr, data):
        for i, b in enumerate(data):
            self.mem[(addr & 0xFF0000) | ((addr + i) & 0xFFFF)] = b

    def read(self, a):
        v = self.mem.get(a, 0xEE)
        self.log.append(('r', a, v))
        return v

    def write(self, a, v):
        self.mem[a] = v
        self.log.append(('w', a, v))

    def writes(self):
        return [(a, v) for k, a, v in self.log if k == 'w']

    def clear(self):
        self.log = []


def run_line(h, bus, en):
    h.line(en, bus.read, bus.write)


class Patterns(unittest.TestCase):
    def test_all_modes_direct(self):
        expect = {
            0: [0x10],
            1: [0x10, 0x11],
            2: [0x10, 0x10],
            3: [0x10, 0x10, 0x11, 0x11],
            4: [0x10, 0x11, 0x12, 0x13],
            5: [0x10, 0x11, 0x10, 0x11],
            6: [0x10, 0x10],
            7: [0x10, 0x10, 0x11, 0x11],
        }
        for mode, regs in expect.items():
            ch = blank()
            ch[0].update(dmap=mode, bbad=0x10, a1t=0x1000, a1b=0x7E)
            bus = Bus()
            bus.load(0x7E1000, [0x01, 0xA0, 0xA1, 0xA2, 0xA3, 0x00])
            h = Hdma(ch)
            h.frame_start(1, bus.read)
            bus.clear()
            run_line(h, bus, 1)
            w = bus.writes()
            self.assertEqual([a for a, _ in w], [0x2100 | r for r in regs], mode)
            self.assertEqual([v for _, v in w], [0xA0 + i for i in range(len(regs))])

    def test_bbad_wraps_inside_21xx(self):
        ch = blank()
        ch[0].update(dmap=1, bbad=0xFF, a1t=0x0000, a1b=0x00)
        bus = Bus()
        bus.load(0x000000, [0x01, 0x0F, 0x80, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.writes(), [(0x21FF, 0x0F), (0x2100, 0x80)])


class InitAndCounter(unittest.TestCase):
    def test_init_direct_reads_only_count(self):
        ch = blank()
        ch[2].update(dmap=0, bbad=0x0D, a1t=0x8000, a1b=0x01, a2a=0x1234, ntrl=0x55)
        bus = Bus()
        bus.load(0x018000, [0x05, 0x99])
        h = Hdma(ch)
        h.frame_start(0x04, bus.read)
        self.assertEqual(bus.log, [('r', 0x018000, 0x05)])
        self.assertEqual(ch[2]['a2a'], 0x8001)
        self.assertEqual(ch[2]['ntrl'], 0x05)
        self.assertTrue(h.do_transfer[2])

    def test_init_indirect_reads_pointer(self):
        ch = blank()
        ch[0].update(dmap=0x40, a1t=0x2000, a1b=0x7E, dasb=0x7F)
        bus = Bus()
        bus.load(0x7E2000, [0x02, 0x34, 0x12, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        self.assertEqual([a for _, a, _ in bus.log], [0x7E2000, 0x7E2001, 0x7E2002])
        self.assertEqual(ch[0]['das'], 0x1234)
        self.assertEqual(ch[0]['a2a'], 0x2003)

    def test_non_repeat_count_3(self):
        # $03: one unit on line 0, nothing on lines 1-2, next entry on line 3.
        ch = blank()
        ch[0].update(dmap=0, bbad=0x26, a1t=0x0100, a1b=0x00)
        bus = Bus()
        bus.load(0x000100, [0x03, 0x11, 0x01, 0x22, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        got = []
        for v in range(6):
            bus.clear()
            run_line(h, bus, 1)
            got.append(bus.writes())
        self.assertEqual(got[0], [(0x2126, 0x11)])
        self.assertEqual(got[1], [])
        self.assertEqual(got[2], [])
        self.assertEqual(got[3], [(0x2126, 0x22)])
        self.assertEqual(got[4], [])          # $00 terminated after line 3
        self.assertTrue(h.completed[0])

    def test_repeat_count_83(self):
        ch = blank()
        ch[0].update(dmap=0, bbad=0x21, a1t=0x0100)
        bus = Bus()
        bus.load(0x000100, [0x83, 0x01, 0x02, 0x03, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        vals = []
        for _ in range(4):
            bus.clear()
            run_line(h, bus, 1)
            vals.append([v for _, v in bus.writes()])
        self.assertEqual(vals, [[1], [2], [3], []])

    def test_count_80_is_128_lines_non_repeat(self):
        ch = blank()
        ch[0].update(dmap=0, bbad=0x00, a1t=0x0100)
        bus = Bus()
        bus.load(0x000100, [0x80, 0xAA, 0x81, 0xBB, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        lines_with_writes = []
        for v in range(200):
            bus.clear()
            run_line(h, bus, 1)
            if bus.writes():
                lines_with_writes.append((v, bus.writes()[0][1]))
        self.assertEqual(lines_with_writes, [(0, 0xAA), (128, 0xBB)])

    def test_count_81_is_one_line_repeat(self):
        ch = blank()
        ch[0].update(dmap=0, a1t=0x0100)
        bus = Bus()
        bus.load(0x000100, [0x81, 0x01, 0x81, 0x02, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        out = []
        for _ in range(3):
            bus.clear()
            run_line(h, bus, 1)
            out.append([v for _, v in bus.writes()])
        self.assertEqual(out, [[1], [2], []])

    def test_count_00_at_init_terminates(self):
        ch = blank()
        ch[0].update(dmap=0, a1t=0x0100)
        bus = Bus()
        bus.load(0x000100, [0x00, 0x55])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        self.assertTrue(h.completed[0])
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.log, [])


class Indirect(unittest.TestCase):
    def test_indirect_repeat_reads_forward(self):
        ch = blank()
        ch[0].update(dmap=0x42, bbad=0x22, a1t=0x0100, dasb=0x7E)
        bus = Bus()
        bus.load(0x000100, [0x82, 0x00, 0x30, 0x00, 0x5C])
        bus.load(0x7E3000, [1, 2, 3, 4])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.writes(), [(0x2122, 1), (0x2122, 2)])
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.writes(), [(0x2122, 3), (0x2122, 4)])
        # after line 2 the $00 entry ends the only channel: one pointer
        # byte ($5C) is read into the high byte of DAS.
        self.assertEqual(ch[0]['das'], 0x5C00)

    def test_last_active_terminate_reads_one_pointer_byte(self):
        ch = blank()
        ch[0].update(dmap=0x40, bbad=0x00, a1t=0x0100, dasb=0x00)
        bus = Bus()
        bus.load(0x000100, [0x01, 0x00, 0x30, 0x00, 0xAB, 0xCD])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        reads = [a for k, a, _ in bus.log if k == 'r']
        # transfer read $3000, then count $0103, one pointer byte $0104
        self.assertEqual(reads, [0x003000, 0x000103, 0x000104])
        self.assertEqual(ch[0]['das'], 0xAB00)
        self.assertEqual(ch[0]['a2a'], 0x0105)
        self.assertTrue(h.completed[0])

    def test_not_last_active_reads_two_pointer_bytes(self):
        ch = blank()
        ch[0].update(dmap=0x40, a1t=0x0100)
        ch[1].update(dmap=0x00, a1t=0x0200)
        bus = Bus()
        bus.load(0x000100, [0x01, 0x00, 0x30, 0x00, 0xAB, 0xCD])
        bus.load(0x000200, [0x10, 0x77])
        h = Hdma(ch)
        h.frame_start(3, bus.read)
        run_line(h, bus, 3)
        self.assertEqual(ch[0]['das'], 0xCDAB)
        self.assertEqual(ch[0]['a2a'], 0x0106)

    def test_quirk_also_at_init(self):
        ch = blank()
        ch[7].update(dmap=0x40, a1t=0x0100)
        bus = Bus()
        bus.load(0x000100, [0x00, 0x12, 0x34])
        h = Hdma(ch)
        h.frame_start(0x80, bus.read)
        self.assertEqual(len(bus.log), 2)
        self.assertEqual(ch[7]['das'], 0x1200)


class DirectionAndWrap(unittest.TestCase):
    def test_b_to_a_direct(self):
        ch = blank()
        ch[0].update(dmap=0x81, bbad=0x34, a1t=0x0100, a1b=0x7E)
        bus = Bus()
        bus.load(0x7E0100, [0x01, 0x00, 0x00, 0x00])
        bus.mem[0x2134] = 0x5A
        bus.mem[0x2135] = 0xA5
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.log[:4], [('r', 0x2134, 0x5A), ('w', 0x7E0101, 0x5A),
                                       ('r', 0x2135, 0xA5), ('w', 0x7E0102, 0xA5)])

    def test_b_to_a_indirect(self):
        ch = blank()
        ch[0].update(dmap=0xC0, bbad=0x80, a1t=0x0100, dasb=0x7F)
        bus = Bus()
        bus.load(0x000100, [0x01, 0x00, 0x40, 0x00])
        bus.mem[0x2180] = 0x42
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.log[:2], [('r', 0x2180, 0x42), ('w', 0x7F4000, 0x42)])

    def test_table_address_wraps_in_bank(self):
        ch = blank()
        ch[0].update(dmap=1, bbad=0x0D, a1t=0xFFFE, a1b=0x05)
        bus = Bus()
        bus.load(0x05FFFE, [0x01, 0x11, 0x22, 0x00])   # 0x22 at $05:0000
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        reads = [a for k, a, _ in bus.log if k == 'r']
        self.assertEqual(reads, [0x05FFFF, 0x050000, 0x050001])
        self.assertEqual(ch[0]['a2a'], 0x0002)

    def test_indirect_address_wraps_in_bank(self):
        ch = blank()
        ch[0].update(dmap=0x41, a1t=0x0100, dasb=0x7E)
        bus = Bus()
        bus.load(0x000100, [0x01, 0xFF, 0xFF, 0x00, 0, 0])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        reads = [a for k, a, _ in bus.log if k == 'r']
        self.assertEqual(reads[:2], [0x7EFFFF, 0x7E0000])


class MidFrame(unittest.TestCase):
    def test_disable_freezes_and_resume(self):
        ch = blank()
        ch[0].update(dmap=0, a1t=0x0100)
        bus = Bus()
        bus.load(0x000100, [0x83, 1, 2, 3, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        run_line(h, bus, 1)               # writes 1
        bus.clear()
        run_line(h, bus, 0)               # disabled: nothing at all
        run_line(h, bus, 0)
        self.assertEqual(bus.log, [])
        self.assertEqual(ch[0]['ntrl'], 0x82)
        run_line(h, bus, 1)
        self.assertEqual([v for _, v in bus.writes()], [2])

    def test_enable_when_420c_was_zero_at_init(self):
        # fullsnes case 1: do_transfer stays 0, so first line only counts.
        ch = blank()
        ch[0].update(dmap=0, bbad=0x00, a1b=0x00, a2a=0x0300, ntrl=0x01)
        bus = Bus()
        bus.load(0x000300, [0x81, 0x77, 0x00])
        h = Hdma(ch)
        h.frame_start(0, bus.read)
        self.assertEqual(bus.log, [])
        bus.clear()
        run_line(h, bus, 1)
        # no transfer; counter 1->0 -> reload $81 from $0300
        self.assertEqual(bus.log, [('r', 0x000300, 0x81)])
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.writes(), [(0x2100, 0x77)])

    def test_enable_when_other_channel_ran_init(self):
        # fullsnes case 2: do_transfer = 1 for all channels at init.
        ch = blank()
        ch[0].update(dmap=0, a1t=0x0100)
        ch[1].update(dmap=0, bbad=0x05, a2a=0x0300, ntrl=0x01)
        bus = Bus()
        bus.load(0x000100, [0x7F, 0xAA])
        bus.load(0x000300, [0x81, 0x77, 0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        run_line(h, bus, 1)
        bus.clear()
        run_line(h, bus, 3)               # ch1 enabled mid-frame
        # ch1 transfers $81 at once (the byte meant as a count), then reads
        # its "count" from $0301.
        self.assertEqual(bus.log, [('r', 0x000300, 0x81), ('w', 0x2105, 0x81),
                                   ('r', 0x000301, 0x77)])

    def test_terminated_channel_not_restarted_until_next_frame(self):
        ch = blank()
        ch[0].update(dmap=0, a1t=0x0100)
        bus = Bus()
        bus.load(0x000100, [0x00])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        ch[0]['ntrl'] = 0x05
        run_line(h, bus, 0)
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.log, [])
        bus.load(0x000100, [0x01, 0x99])
        h.frame_start(1, bus.read)
        bus.clear()
        run_line(h, bus, 1)
        self.assertEqual(bus.writes(), [(0x2100, 0x99)])


class OrderAndLines(unittest.TestCase):
    def test_transfers_before_reloads(self):
        ch = blank()
        ch[0].update(dmap=0, bbad=0x01, a1t=0x0100)
        ch[1].update(dmap=0, bbad=0x02, a1t=0x0200)
        bus = Bus()
        bus.load(0x000100, [0x01, 0x10, 0x00])
        bus.load(0x000200, [0x01, 0x20, 0x00])
        h = Hdma(ch)
        h.frame_start(3, bus.read)
        bus.clear()
        run_line(h, bus, 3)
        self.assertEqual(bus.log, [('r', 0x0101, 0x10), ('w', 0x2101, 0x10),
                                   ('r', 0x0201, 0x20), ('w', 0x2102, 0x20),
                                   ('r', 0x0102, 0x00), ('r', 0x0202, 0x00)])

    def test_lines(self):
        self.assertEqual(len(hdma_lines(False)), 225)
        self.assertEqual(hdma_lines(False)[-1], 224)
        self.assertEqual(len(hdma_lines(True)), 240)
        self.assertEqual(TIMING['line_master_clock'], 1104)


class Times(unittest.TestCase):
    """Master clocks, computed by hand: 18 for a work, 8 for a slot."""

    def test_start_of_a_frame(self):
        ch = blank()
        ch[0].update(dmap=0x00, a1t=0x1000)
        ch[1].update(dmap=0x40, a1t=0x1100)
        ch[2].update(dmap=0x00, a1t=0x1200)
        bus = Bus()
        bus.load(0x001000, [1])
        bus.load(0x001100, [1, 0x00, 0x20])
        bus.load(0x001200, [1])
        h = Hdma(ch)
        h.frame_start(0, bus.read)
        self.assertEqual(h.clocks, 0)
        h.frame_start(1, bus.read)
        self.assertEqual(h.clocks, 18 + 8)               # one direct channel
        h.frame_start(3, bus.read)
        self.assertEqual(h.clocks, 18 + 8 + 24)          # and one indirect channel

    def test_a_line(self):
        ch = blank()
        ch[0].update(dmap=0x01, bbad=0x0D, a1t=0x1000)   # two bytes, direct
        ch[1].update(dmap=0x00, bbad=0x32, a1t=0x1100)   # one byte, direct
        bus = Bus()
        bus.load(0x001000, [3, 0x11, 0x22, 0])
        bus.load(0x001100, [2, 0x33, 0x44])
        h = Hdma(ch)
        h.frame_start(3, bus.read)
        clocks = []
        h.line(3, bus.read, lambda a, d: clocks.append(h.clock))
        self.assertEqual(clocks, [26, 34, 42])           # each byte at the end of its slot
        self.assertEqual(h.clocks, 18 + 3 * 8 + 2 * 8)
        h.line(3, bus.read, lambda a, d: None)           # no transfer: the entries count down
        self.assertEqual(h.clocks, 18 + 2 * 8)
        h.line(0, bus.read, lambda a, d: None)
        self.assertEqual(h.clocks, 0)

    def test_a_new_address(self):
        ch = blank()
        ch[0].update(dmap=0x40, bbad=0x32, a1t=0x1000)
        ch[1].update(dmap=0x00, bbad=0x32, a1t=0x1100)
        bus = Bus()
        bus.load(0x001000, [1, 0x00, 0x20, 1, 0x01, 0x20, 0])
        bus.load(0x001100, [0x80 | 9] + [0] * 16)
        h = Hdma(ch)
        h.frame_start(3, bus.read)
        h.line(3, bus.read, lambda a, d: None)
        self.assertEqual(h.clocks, 18 + 2 * 8 + 2 * 8 + 16)   # a new entry and its address
        h.line(3, bus.read, lambda a, d: None)
        self.assertEqual(h.clocks, 18 + 2 * 8 + 2 * 8 + 16)   # an end entry, channel 1 still active
        ch = blank()
        ch[0].update(dmap=0x40, bbad=0x32, a1t=0x1000)
        bus = Bus()
        bus.load(0x001000, [1, 0x00, 0x20, 0, 0x34])
        h = Hdma(ch)
        h.frame_start(1, bus.read)
        h.line(1, bus.read, lambda a, d: None)
        self.assertEqual(h.clocks, 18 + 8 + 8 + 8)       # the last channel reads one byte at its end


if __name__ == '__main__':
    unittest.main(verbosity=1)
