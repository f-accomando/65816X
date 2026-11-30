#!/usr/bin/env python3
"""demo_check.py - the check of "make demo": the ROM loader, and the demo ROM on the full system.
The picture of the system must equal the picture that demo_rom.py computes. The picture is in
build/demo/demo.png."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import demo_rom, ppu_cmp, rom_load, run_tests, snes_run, snes_speed

WORK = os.path.join(run_tests.ROOT, 'build', 'demo')


def refused(data):
    try:
        rom_load.convert(data)
    except rom_load.RomError:
        return True
    return False


def loader_problems():
    """The list of the loader rules that do not hold."""
    rom = demo_rom.build()
    half = rom[:0x8000]
    other_map = bytearray(rom)
    other_map[0x7FD5] = 0x21
    cases = [
        ("a 64 KB file keeps its bytes", rom_load.convert(rom)[0] == rom),
        ("a copier header is removed", rom_load.convert(bytes(512) + rom)[0] == rom),
        ("a 32 KB file appears in both banks", rom_load.convert(half)[0] == half + half),
        ("a file between 32 and 64 KB is filled with zeros",
         rom_load.convert(rom[:0x9000])[0] == rom[:0x9000] + bytes(0x7000)),
        ("an empty file is refused", refused(b'')),
        ("a file over 64 KB is refused", refused(rom + bytes(0x8000))),
        ("a HiROM header is refused", refused(bytes(other_map))),
        ("a file without a reset vector is refused", refused(bytes(0x8000))),
    ]
    os.makedirs(WORK, exist_ok=True)
    as_hex, again = os.path.join(WORK, 'loader.hex'), os.path.join(WORK, 'loader_again.hex')
    rom_load.write_hex(as_hex, rom)
    rom_load.load(as_hex, again)
    with open(as_hex) as a, open(again) as b:
        cases.append(("a .hex file gives the same bytes", a.read() == b.read()))
    return [text for text, good in cases if not good]


def picture_problem(sources=None, work=WORK, quiet=False):
    """None if the system shows the demo picture, or a text about the difference."""
    os.makedirs(work, exist_ok=True)
    path = os.path.join(work, 'demo.sfc')
    with open(path, 'wb') as f:
        f.write(demo_rom.build())
    picture, notes = snes_run.run(path, work, frames=1, sources=sources, quiet=quiet, speed=True)
    if picture is None:
        return "the run did not give a picture"
    wrong = snes_speed.problem(os.path.join(work, 'speed.txt'), bool(run_tests.defines(sources or [])))
    if wrong:
        return wrong
    ppu_cmp.picture(picture, os.path.join(work, 'demo.png'))
    want = demo_rom.expected()
    if len(picture) != len(want):
        return "%d lines, expected %d" % (len(picture), len(want))
    wrong, first = 0, None
    for y, (line, colours) in enumerate(zip(picture, want)):
        for x, colour in enumerate(colours):
            text = '%s:f' % format(colour, '015b')
            for half in (0, 1):
                got = line[2 * x + half].rsplit(':', 2)[0]
                if got != text:
                    wrong += 1
                    first = first or (x, y, got, text)
    if wrong:
        return "%d values differ; first at x=%d y=%d: %s, expected %s" % ((wrong,) + first)
    return None


def main():
    problems = loader_problems()
    for text in problems:
        print("FAIL loader: " + text)
    if not problems:
        print("ROM loader: PASS")
    text = picture_problem(run_tests.sdram_sources())               # with the SDRAM
    if text:
        print("FAIL picture: " + text)
    else:
        print("demo ROM on the full system: PASS (picture in build/demo/demo.png)")
    return 1 if problems or text else 0


if __name__ == '__main__':
    sys.exit(main())
