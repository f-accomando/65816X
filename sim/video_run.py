#!/usr/bin/env python3
"""video_run.py - the video output (rtl/video/) behind the video timing of the SNES, in Icarus
Verilog (tb/tb_video.v). Each mode runs 6 frames of the SNES and checks each pixel, the sync
signals, the lock to the frames, and the flags. The modes "late" and "lost" make the source write
too late or too fast, and need the flag that tells it. Option: names of modes."""
import os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_tests

ROOT = run_tests.ROOT
SOURCES = ['rtl/mclk_nco.v', 'rtl/ppu/ppu_timing.v', 'rtl/video/vid_timing.v', 'rtl/video/vid_linebuf.v',
           'rtl/video/vid_top.v']
MODES = {
    'ntsc': [],
    'interlace': ['+interlace=1'],
    'overscan': ['+overscan=1'],
    'pal': ['+pal=1'],
    'pal-tall': ['+pal=1', '+overscan=1', '+interlace=1'],
    'late': ['+flag=1'],
    'lost': ['+flag=2'],
}


def compile_bench(sources, work):
    os.makedirs(work, exist_ok=True)
    vvp = os.path.join(work, 'tb_video.vvp')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', 'tb_video', '-o', vvp] + sources
                   + [os.path.join(ROOT, 'tb', 'tb_video.v')], check=True, cwd=ROOT)
    return vvp


def run_mode(vvp, mode):
    """(True if the mode passes, the last lines of the bench)."""
    try:
        done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp] + MODES[mode], capture_output=True,
                              text=True, timeout=1800, cwd=ROOT)
    except subprocess.TimeoutExpired:
        return False, 'no end in 1800 s'
    lines = [line for line in done.stdout.splitlines() if not line.startswith('tb/')]
    return done.returncode == 0, '\n'.join(lines[-8:])


def run(sources=None, work=None, modes=tuple(MODES), report=print, stop=False):
    """The number of modes that fail. stop: end at the first one."""
    sources = sources or [os.path.join(ROOT, path) for path in SOURCES]
    vvp = compile_bench(sources, work or os.path.join(ROOT, 'build', 'video'))
    if stop:
        return 0 if all(run_mode(vvp, mode)[0] for mode in modes) else 1
    bad = 0
    with ThreadPoolExecutor(max_workers=run_tests.jobs()) as pool:
        for mode, (good, text) in zip(modes, pool.map(lambda m: run_mode(vvp, m), modes)):
            bad += not good
            if report:
                report('%s %s' % ('PASS' if good else 'FAIL', mode))
                report('     ' + text.replace('\n', '\n     '))
    return bad


def main():
    modes = sys.argv[1:] or list(MODES)
    unknown = [mode for mode in modes if mode not in MODES]
    if unknown:
        raise SystemExit('unknown modes: ' + ' '.join(unknown))
    bad = run(modes=modes, report=lambda s: print(s, flush=True))
    print('video output: %d of %d modes with differences' % (bad, len(modes)))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
