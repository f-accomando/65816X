#!/usr/bin/env python3
"""card_image.py - the image of an SD card that the boot ROM starts (tests/boot.asm).

Use: card_image.py <rom file> <image file>
Sector 0 holds "65816X", the version 1, and the size code; the ROM starts at sector 1. The image
goes to the card from its first sector: this erases what the card holds. The ROM is a LoROM file
(.sfc, .smc, .bin) of up to 4 MB, or the .hex of sim/asm.py. It was never tried on a real card."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import host_load, rom_load

SECTOR = 512
MAGIC = b'65816X'
VERSION = 1


def build(rom, code):
    """The bytes of the card: rom has 32 KB << (code & 0x0F) bytes."""
    size_code = code & 0x0F
    if len(rom) != 0x8000 << size_code:
        raise ValueError('the ROM has %d bytes; the size code %d needs %d' % (len(rom), size_code, 0x8000 << size_code))
    head = MAGIC + bytes((VERSION, code))
    return head + bytes(SECTOR - len(head)) + bytes(rom)


def main(argv):
    if len(argv) != 2:
        print(__doc__)
        return 2
    try:
        rom, code, notes = host_load.image_of(argv[0])
    except (OSError, rom_load.RomError) as e:
        print('error: %s' % e)
        return 1
    data = build(rom, code)
    with open(argv[1], 'wb') as f:
        f.write(data)
    for note in notes:
        print(note)
    print('wrote %s: %d sectors' % (argv[1], len(data) // SECTOR))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
