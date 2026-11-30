#!/usr/bin/env python3
"""load_run.py - the demo ROM from the computer to the picture (tb/tb_load.v): the commands of
sim/host_load.py go over the serial line to the board top, and the picture of the system must equal
the picture that sim/demo_rom.py computes. Blocks of zeros are not sent: the bench clears that
part of the chip, so that the run is short. The picture is in build/load/picture.png."""
import os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import demo_rom, host_load, ppu_cmp, run_tests, video_run

ROOT = run_tests.ROOT
BENCH = 'tb_load'


def stream(work):
    """Write the bytes for the bench. Return (path, number of answers 'K')."""
    path = os.path.join(work, 'demo.sfc')
    with open(path, 'wb') as f:
        f.write(demo_rom.build())
    image, code, _ = host_load.image_of(path)
    data = bytearray(b'S' + bytes((ord('M'), code)))
    answers = 2
    for place, part in host_load.blocks(image):
        if any(part):
            data += host_load.block_head('W', place, len(part)) + part
            answers += 1
    data += b'G'
    send = os.path.join(work, 'send.hex')
    with open(send, 'w', newline='\n') as f:
        f.write(''.join('%02x\n' % b for b in data))
    return send, answers + 1


def problem(files=None, work=None, quiet=False):
    """None if the picture is right, or a text about the difference."""
    files = files or video_run.sources()
    work = work or os.path.join(ROOT, 'build', 'load')
    os.makedirs(work, exist_ok=True)
    vvp = video_run.compile_bench(files, work, BENCH)
    send, answers = stream(work)
    out = os.path.join(work, 'frame.out')
    if os.path.exists(out):
        os.remove(out)
    # tb_load reads rom.hex only through board_sdram.vh, which does not load it here
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', os.path.abspath(vvp), '+send=send.hex',
                           '+answers=%d' % answers, '+frames=1', '+out=frame.out'], cwd=work,
                          capture_output=True, text=True, timeout=3600)
    if not quiet:
        sys.stdout.write(done.stdout)
    if done.returncode != 0 or not os.path.exists(out):
        return 'the simulation failed: ' + done.stdout.strip()[-300:]
    picture = ppu_cmp.read_dump(out)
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


def main():
    text = problem()
    if text:
        print("FAIL: " + text)
        return 1
    print("demo ROM over the serial line: PASS (picture in build/load/picture.png)")
    return 0


if __name__ == '__main__':
    sys.exit(main())
