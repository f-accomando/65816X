#!/usr/bin/env python3
"""host_load_test.py - the program of the computer (sim/host_load.py) against a board written here
from the protocol of rtl/host_port.v: the bytes land in the memory, the size code is right, and a
board that fails gives an error."""
import os, random, sys, tempfile
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import host_load, rom_load


class Board:
    """The commands of the host port, on a memory of bytes. fault: a way in which it goes wrong."""
    def __init__(self, fault=None):
        self.memory, self.running, self.size, self.fault = bytearray(host_load.LARGEST), False, 1, fault
        self.waiting, self.answers = bytearray(), bytearray()

    def send(self, data):
        self.waiting += data
        while self.step():
            pass

    def step(self):
        w = self.waiting
        if not w:
            return False
        command = chr(w[0])
        if command == 'I':
            status = 3 | (8 if self.running else 0)
            if self.fault == 'test failed':
                status = 1
            self.answers += bytes((ord('K'), status, 1))
            del w[:1]
        elif command in 'SG':
            self.running = command == 'G'
            self.answers += b'K'
            del w[:1]
        elif command == 'M':
            if len(w) < 2:
                return False
            self.size = w[1]
            self.answers += b'K'
            del w[:2]
        elif command in 'WR':
            if len(w) < 5:
                return False
            place, count = int.from_bytes(w[1:4], 'big'), w[4] + 1
            if command == 'W':
                if len(w) < 5 + count:
                    return False
                if self.running:
                    self.answers += b'E'
                else:
                    self.memory[place:place + count] = w[5:5 + count]
                    if self.fault == 'bad memory' and place == 0x100:
                        self.memory[place] ^= 1
                    self.answers += b'K'
                del w[:5 + count]
            else:
                self.answers += self.memory[place:place + count]
                del w[:5]
        else:
            self.answers += b'?'
            del w[:1]
        return True

    def read(self, count):
        if self.fault == 'silent':
            return b''
        out, self.answers = bytes(self.answers[:count]), self.answers[count:]
        return out


def rom(size, seed):
    data = bytearray(random.Random(seed).randbytes(size))
    data[0x7FFC:0x7FFE] = b'\x00\x80'
    if size >= 0x8000:
        data[0x7FC0:0x7FD5] = b'\x00' * 21                # no header
    return bytes(data)


def main():
    problems = []

    def check(good, text):
        if not good:
            problems.append(text)

    with tempfile.TemporaryDirectory() as folder:
        for size, code, length in ((0x8000, 1, 0x10000), (0x10000, 1, 0x10000), (0x30000, 3, 0x40000),
                                   (0x400000, 7, 0x400000)):
            path = os.path.join(folder, 'rom%d.sfc' % size)
            with open(path, 'wb') as f:
                f.write(rom(size, size))
            image, got, _ = host_load.image_of(path)
            check(got == code and len(image) == length, "%d bytes: size code %d, %d bytes" % (size, got, len(image)))
            if size <= 0x30000:
                board = Board()
                board.running = True
                host_load.load(board, image, got)
                check(bytes(board.memory[:length]) == image, "%d bytes: the memory differs" % size)
                check(board.size == code and board.running, "%d bytes: size or start" % size)
        too_big = os.path.join(folder, 'big.sfc')
        with open(too_big, 'wb') as f:
            f.write(rom(0x800000 + 1024, 1))
        try:
            host_load.image_of(too_big)
            check(False, "a file over 8 MB was taken")
        except rom_load.RomError:
            pass
        # HiROM (1 MB -> code 0x15) and ExHiROM (6 MB -> padded to 8 MB, code 0x28)
        for name, sz, hoff, mb, exp_code in (('hi.sfc', 0x100000, 0xFFC0, 0x21, 0x15),
                                             ('ex.sfc', 0x600000, 0x40FFC0, 0x25, 0x28)):
            p = os.path.join(folder, name)
            d = bytearray(sz)
            d[hoff:hoff + 21] = b'TEST MAPPER          '
            d[hoff + 0x15] = mb
            d[hoff + 0x3C:hoff + 0x3E] = b'\x00\x80'
            with open(p, 'wb') as f:
                f.write(d)
            _, got, _ = host_load.image_of(p)
            check(got == exp_code, "%s: code $%02X, want $%02X" % (name, got, exp_code))
        image = rom(0x10000, 5)
        for fault in ('test failed', 'bad memory', 'silent'):
            try:
                host_load.load(Board(fault), image, 1)
                check(False, "no error for a board with: " + fault)
            except host_load.HostError:
                pass
    for text in problems:
        print("FAIL: " + text)
    print("host program test: %s" % ('FAIL' if problems else 'PASS'))
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
