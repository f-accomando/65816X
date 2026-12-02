#!/usr/bin/env python3
"""host_load.py - load a ROM into the board through its USB serial port (the host port,
rtl/host_port.v), check it, and start it.

Use: host_load.py <serial port> <rom file>
     host_load.py <serial port> --info
The serial port is a name such as /dev/ttyUSB0. The program uses the serial port of Linux and no
other package; on Windows, give the port to WSL first. It was never tried on a board.

The ROM is a LoROM, HiROM, or ExHiROM file (.sfc, .smc, .bin) of up to 8 MB, or the .hex of sim/asm.py."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import rom_load

BAUD = 1000000
BLOCK = 256
SMALL = 0x8000                          # 32 KB, the size 0 of the command 'M'
LARGEST = SMALL << 8                    # 8 MB


class HostError(Exception):
    pass


def image_of(path):
    """(the bytes for the memory, the size+mapper code of 'M', notes). Raise rom_load.RomError."""
    with open(path, 'rb') as f:
        data = f.read()
    if path.lower().endswith('.hex'):
        data = bytes(int(word, 16) for word in data.split())
    if len(data) % 1024 == 512:
        data = data[512:]
    if len(data) <= rom_load.SIZE:
        image, notes = rom_load.convert(data)
        mapper = 0
    else:
        if len(data) > LARGEST:
            raise rom_load.RomError("the file has %d bytes; the host port loads up to 8 MB" % len(data))
        size = rom_load.SIZE
        while size < len(data):
            size *= 2
        image = data + bytes(size - len(data))
        mapper, info = rom_load.detect_mapper(image)
        if info is None:
            for base in (0x7FC0, 0xFFC0, 0x40FFC0):
                if len(image) >= base + 0x40:
                    cand = rom_load.header(image, base)
                    if cand and (cand['map'] & 0x0F) not in (0, 1, 5):
                        raise rom_load.RomError("the header gives the map $%02X; supported: LoROM, HiROM, ExHiROM" % cand['map'])
            reset_off = 0x7FFC
        else:
            reset_off = {0: 0x7FFC, 1: 0xFFFC, 2: 0x40FFFC}[mapper]
        if (image[reset_off] | (image[reset_off + 1] << 8)) < 0x8000:
            raise rom_load.RomError("the reset vector must point into the ROM ($8000-$FFFF)")
        map_name = ('LoROM', 'HiROM', 'ExHiROM')[mapper]
        notes = ["%s, %d KB; the memory repeats it above this size" % (map_name, size // 1024)]
    code = 0
    while (SMALL << code) < len(image):
        code += 1
    return image, code | (mapper << 4), notes


def block_head(command, place, count):
    return bytes((ord(command), (place >> 16) & 255, (place >> 8) & 255, place & 255, count - 1))


def blocks(image):
    for place in range(0, len(image), BLOCK):
        yield place, image[place:place + BLOCK]


def ask(port, data, count=1):
    """Send a command, return its answer of count bytes."""
    port.send(data)
    answer = port.read(count)
    if len(answer) != count:
        raise HostError("no answer from the board (%d of %d bytes)" % (len(answer), count))
    return answer


def expect_done(port, data):
    answer = ask(port, data)
    if answer != b'K':
        raise HostError("the board answered %r to the command %r" % (answer, data[:1]))


def info(port):
    """The state of the board."""
    answer = ask(port, b'I', 3)
    if answer[0] != ord('K') or answer[2] != 1:
        raise HostError("not the host port of this design: %r" % (answer,))
    status = answer[1]
    return {'test over': bool(status & 1), 'test passed': bool(status & 2), '64 MB': bool(status & 4),
            'running': bool(status & 8)}


def load(port, image, code, report=lambda text: None):
    """Stop the system, write the image, read it back, and start the system."""
    state = info(port)
    if not state['test over'] or not state['test passed']:
        raise HostError("the memory test of the board did not pass: %r" % state)
    expect_done(port, b'S')
    expect_done(port, bytes((ord('M'), code)))
    for place, part in blocks(image):
        expect_done(port, block_head('W', place, len(part)) + part)
    report("wrote %d KB" % (len(image) // 1024))
    for place, part in blocks(image):
        back = ask(port, block_head('R', place, len(part)), len(part))
        if back != part:
            raise HostError("the memory gives other bytes at $%06X" % place)
    report("read back: equal")
    expect_done(port, b'G')


class Serial:
    """A serial port of Linux at 1,000,000 baud, 8 bits, no parity."""
    def __init__(self, path, wait=1.0):
        import termios, tty
        self.fd = os.open(path, os.O_RDWR | os.O_NOCTTY)
        tty.setraw(self.fd)
        mode = termios.tcgetattr(self.fd)
        mode[4] = mode[5] = termios.B1000000
        mode[2] |= termios.CLOCAL | termios.CREAD
        mode[6][termios.VMIN] = 0
        mode[6][termios.VTIME] = int(wait * 10)
        termios.tcsetattr(self.fd, termios.TCSAFLUSH, mode)

    def send(self, data):
        while data:
            data = data[os.write(self.fd, data):]

    def read(self, count):
        out = b''
        while len(out) < count:
            part = os.read(self.fd, count - len(out))
            if not part:
                break
            out += part
        return out


def main(argv):
    if len(argv) != 3:
        raise SystemExit(__doc__)
    try:
        if argv[2] == '--info':
            for name, value in info(Serial(argv[1])).items():
                print('%-12s %s' % (name, 'yes' if value else 'no'))
            return 0
        image, code, notes = image_of(argv[2])
        for note in notes:
            print(note)
        load(Serial(argv[1]), image, code, print)
        print("the system runs")
        return 0
    except (HostError, rom_load.RomError, OSError) as error:
        print("error: %s" % error)
        return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv))
