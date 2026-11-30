#!/usr/bin/env python3
"""boot_run.py - the start from an SD card (tb/tb_boot.v): the card model holds an image with the
demo ROM (sim/card_image.py). The boot ROM of the board top must load it and show its picture, which
must equal the picture that sim/demo_rom.py computes (build/boot/picture.png). Then a start without
a card must show red, and a start with an image that is not one must show yellow."""
import os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import card_image, demo_rom, host_load, ppu_cmp, run_tests, video_run

ROOT = run_tests.ROOT
BENCH = 'tb_boot'
# name: (the size code of the ROM on the card, the options of the bench). 'short' has the first
# 32 KB of the demo ROM and keeps no picture: the fault runner uses it.
MODES = {'card': (1, []), 'short': (0, ['+frames=0']),
         'no card': (1, ['+absent=1', '+want=001f']), 'no image': (1, ['+spoil=1', '+want=03ff'])}


def card(work, code):
    """Write the image of the card for the bench: the demo ROM, cut to the size of the code."""
    data = demo_rom.build()
    if code == 1:
        path = os.path.join(work, 'demo.sfc')
        with open(path, 'wb') as f:
            f.write(data)
        rom, made, _ = host_load.image_of(path)
        assert made == code, made
    else:
        rom = data[:0x8000]
    with open(os.path.join(work, 'card%d.hex' % code), 'w', newline='\n') as f:
        f.write(''.join('%02x\n' % b for b in card_image.build(rom, code)))


def compare(work):
    """None if the picture of the bench is right, or a text about the difference."""
    picture = ppu_cmp.read_dump(os.path.join(work, 'frame.out'))
    ppu_cmp.picture(picture, os.path.join(work, 'picture.png'))
    want = demo_rom.expected()
    if len(picture) != len(want):
        return "%d lines, expected %d" % (len(picture), len(want))
    for y, (line, colours) in enumerate(zip(picture, want)):
        for x, colour in enumerate(colours):
            text = '%s:f' % format(colour, '015b')
            for half in (0, 1):
                got = line[2 * x + half].rsplit(':', 2)[0]
                if got != text:
                    return "x=%d y=%d: %s, expected %s" % (x, y, got, text)
    return None


def problem(files=None, work=None, quiet=False, modes=('card', 'no card', 'no image')):
    """None if each start is right, or a text about the first one that is not."""
    files = files or video_run.sources()
    work = work or os.path.join(ROOT, 'build', 'boot')
    os.makedirs(work, exist_ok=True)
    vvp = video_run.compile_bench(files + [os.path.join(ROOT, 'tb', 'sd_model.v')], work, BENCH)
    for name in modes:
        code, options = MODES[name]
        card(work, code)
        out = os.path.join(work, 'frame.out')
        if os.path.exists(out):
            os.remove(out)
        done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', os.path.abspath(vvp), '+card=card%d.hex' % code,
                               '+size=%d' % code, '+out=frame.out'] + options, cwd=work, capture_output=True,
                              text=True, timeout=3600)
        if not quiet:
            sys.stdout.write(done.stdout)
        if done.returncode != 0 or 'FAIL' in done.stdout:
            return '%s: the simulation failed: %s' % (name, done.stdout.strip()[-300:])
        if name == 'card':
            if not os.path.exists(out):
                return '%s: no picture' % name
            text = compare(work)
            if text:
                return '%s: %s' % (name, text)
    return None


def main():
    text = problem()
    if text:
        print("FAIL: " + text)
        return 1
    print("start from an SD card: PASS, 3 starts (picture in build/boot/picture.png)")
    return 0


if __name__ == '__main__':
    sys.exit(main())
