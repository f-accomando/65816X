#!/usr/bin/env python3
"""snes_run.py - run a small LoROM on the full system in Icarus Verilog, and draw one picture.

Use: snes_run.py <rom file> [--frames N] [--png file]

The system has no sound processor and no controller
reads. A program that waits for one of them does not go on: see docs/ARCHITECTURE.md."""
import argparse, os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ppu_cmp, rom_load, run_tests

ROOT = run_tests.ROOT
BENCH = 'tb_snes_run'


def compile_bench(sources, work):
    os.makedirs(work, exist_ok=True)
    vvp = os.path.join(work, BENCH + '.vvp')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-I', os.path.join(ROOT, 'tb'),
                    '-s', BENCH, '-o', vvp] + run_tests.defines(sources) + sources
                   + [os.path.join(ROOT, 'tb', BENCH + '.v')], check=True)
    return vvp


def run(rom_path, work, frames=3, sources=None, quiet=False, speed=False):
    """Run one ROM. Return (lines of the picture, notes), or (None, notes) if the bench fails."""
    sources = sources or [os.path.join(ROOT, p) for p in run_tests.RTL]
    vvp = compile_bench(sources, work)
    notes = rom_load.load(rom_path, os.path.join(work, 'rom.hex'))
    out = os.path.join(work, 'frame.out')
    if os.path.exists(out):
        os.remove(out)
    # relative names: the cartridge reads rom.hex from the working folder
    extra = ['+speed=speed.txt'] if speed else []      # the lengths of the processor cycles
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', os.path.abspath(vvp), '+frames=%d' % frames,
                           '+out=frame.out'] + extra, cwd=work, capture_output=True, text=True, timeout=3600)
    if not quiet:
        sys.stdout.write(done.stdout)
    if done.returncode != 0 or not os.path.exists(out):
        return None, notes
    return ppu_cmp.read_dump(out), notes


def main():
    p = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    p.add_argument('rom')
    p.add_argument('--frames', type=int, default=3, help='picture to keep (default 3)')
    p.add_argument('--png', help='picture file (default build/run/<name>.png)')
    args = p.parse_args()
    if args.frames < 1:
        p.error('--frames must be 1 or more')
    work = os.path.join(ROOT, 'build', 'run')
    try:
        picture, notes = run(os.path.abspath(args.rom), work, args.frames)
    except (OSError, rom_load.RomError) as error:
        raise SystemExit("ERROR: %s" % error)
    for note in notes:
        print(note)
    if picture is None:
        raise SystemExit("ERROR: the run did not give a picture")
    name = os.path.splitext(os.path.basename(args.rom))[0]
    png = args.png or os.path.join(work, name + '.png')
    ppu_cmp.picture(picture, png)
    if all(v.split(':')[1] == '0' or set(v.split(':')[0]) == {'0'} for line in picture for v in line):
        print("the picture is black: the program may keep the screen off, or wait for a missing part")
    print("picture:", os.path.relpath(png, ROOT))


if __name__ == '__main__':
    main()
