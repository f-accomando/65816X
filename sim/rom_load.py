#!/usr/bin/env python3
"""rom_load.py - turn a small LoROM file (.sfc, .smc, .bin, or the .hex of sim/asm.py) into
rom.hex, the file that rtl/cart_rom.v reads.

Use: rom_load.py <rom file> <rom.hex>

The cartridge of the design holds 64 KB: two banks of 32 KB. File offset 0 is $00:8000 and file
offset $8000 is $01:8000. A file of 32 KB or less appears in both banks, as on a cartridge that
does not connect the next address line. A copier header of 512 bytes is removed. Larger files and
other maps (HiROM) are refused."""
import sys

BANK = 0x8000
SIZE = 2 * BANK


class RomError(Exception):
    pass


def header(rom, base=0x7FC0):
    """The text and the bytes of the internal header at base, or None if there is no title."""
    title = rom[base:base + 21]
    if len(title) < 21 or not all(32 <= b < 127 for b in title):
        return None
    return {'title': title.decode('ascii').rstrip(), 'map': rom[base + 0x15], 'chips': rom[base + 0x16],
            'sram': rom[base + 0x18], 'reset': rom[base + 0x3C] | (rom[base + 0x3D] << 8)}


def detect_mapper(rom):
    """Return (mapper, header_info) for LoROM (0), HiROM (1), or ExHiROM (2)."""
    if len(rom) > 0x40FFFF:
        info = header(rom, 0x40FFC0)
        if info and (info['map'] & 0x0F) == 5:
            return 2, info
    if len(rom) >= 0x10000:
        info = header(rom, 0xFFC0)
        if info and (info['map'] & 0x0F) == 1:
            return 1, info
    if len(rom) >= 0x8000:
        info = header(rom, 0x7FC0)
        if info and (info['map'] & 0x0F) == 0:
            return 0, info
    return 0, None


def convert(data):
    """The 64 KB image of a ROM file, and the notes for the user. Raise RomError if it cannot run."""
    notes = []
    if len(data) % 1024 == 512:
        data = data[512:]
        notes.append("removed a copier header of 512 bytes")
    if not data:
        raise RomError("the file is empty")
    if len(data) > SIZE:
        raise RomError("the file has %d bytes; the cartridge of the design holds %d (64 KB)"
                       % (len(data), SIZE))
    if len(data) <= BANK:
        image = data + bytes(BANK - len(data))
        image += image
    else:
        image = data + bytes(SIZE - len(data))
    info = header(image)
    if info:
        notes.append("title: " + info['title'])
        if info['map'] & 0x0F:
            raise RomError("the header gives the map $%02X; the design has only LoROM" % info['map'])
        if info['chips'] > 2:
            notes.append("the header names an extra chip ($%02X): the design has none" % info['chips'])
    else:
        notes.append("no internal header")
    reset = image[0x7FFC] | (image[0x7FFD] << 8)
    if reset < 0x8000:
        raise RomError("the reset vector is $%04X; it must point into the ROM ($8000-$FFFF)" % reset)
    notes.append("reset vector $%04X" % reset)
    return image, notes


def write_hex(path, image):
    with open(path, 'w', newline='\n') as f:
        f.write(''.join('%02x\n' % b for b in image))


def load(rom_path, hex_path):
    """Convert one file. Return the notes."""
    with open(rom_path, 'rb') as f:
        data = f.read()
    if rom_path.lower().endswith('.hex'):
        try:
            data = bytes(int(word, 16) for word in data.split())
        except ValueError:
            raise RomError("the .hex file must hold one byte in hexadecimal in each word")
    image, notes = convert(data)
    write_hex(hex_path, image)
    return notes


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit("use: rom_load.py <rom file> <rom.hex>")
    try:
        for note in load(sys.argv[1], sys.argv[2]):
            print(note)
    except (OSError, RomError) as error:
        raise SystemExit("ERROR: %s" % error)
