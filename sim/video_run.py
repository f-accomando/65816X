#!/usr/bin/env python3
"""video_run.py - the video output (rtl/video/, rtl/board/) in Icarus Verilog.

The picture (tb/tb_video.v): behind the video timing of the SNES, 6 frames of the SNES in each mode;
each pixel, the sync signals, the lock to the frames, and the flags. The modes "late" and "lost"
make the source write too late or too fast, and need the flag that tells it.
The DVI signals: the code of one lane against sim/tmds_ref.py (tb/tb_tmds.v); each colour at each
brightness (tb/tb_dvi.v); the clocks and the pins (tb/tb_phy.v); and a part of a picture on the pins
of the board top, with the full system (tb/tb_board.v, needs rom.hex).

Option: names of modes."""
import os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_tests, tmds_ref

ROOT = run_tests.ROOT
# the mode: its bench and the options of the bench
MODES = {
    'ntsc': ('tb_video', []),
    'interlace': ('tb_video', ['+interlace=1']),
    'overscan': ('tb_video', ['+overscan=1']),
    'pal': ('tb_video', ['+pal=1']),
    'pal-tall': ('tb_video', ['+pal=1', '+overscan=1', '+interlace=1']),
    'late': ('tb_video', ['+flag=1']),
    'lost': ('tb_video', ['+flag=2']),
    'tmds': ('tb_tmds', []),
    'dvi': ('tb_dvi', []),
    'phy': ('tb_phy', []),
    'board': ('tb_board', []),
}


def sources():
    """The RTL of the system and of the board, whose memory is the SDRAM."""
    with open(os.path.join(ROOT, 'rtl', 'board.f')) as f:
        board = [line.strip() for line in f if line.strip() and not line.startswith('#')]
    system = [path for path in run_tests.sdram_sources() if not path.endswith('sdram_model.v')]
    return system + [os.path.join(ROOT, path) for path in board]


def vectors():
    """The vectors of tb/tb_tmds.v."""
    work = os.path.join(ROOT, 'build', 'video')
    os.makedirs(work, exist_ok=True)
    with open(os.path.join(work, 'tmds.hex'), 'w') as f:
        f.write(''.join('%07x\n' % word for word in tmds_ref.stream(tmds_ref.COUNT)[0]))


def compile_bench(files, work, bench):
    os.makedirs(work, exist_ok=True)
    vvp = os.path.join(work, bench + '.vvp')
    extra = [os.path.join(ROOT, 'tb', name) for name in ('ecp5_models.v', 'sdram_model.v', bench + '.v')]
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-I', 'tb', '-s', bench, '-o', vvp] + files
                   + extra,
                   check=True, cwd=ROOT)
    return vvp


def run_mode(vvp, mode):
    """(True if the mode passes, the last lines of the bench)."""
    try:
        done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', vvp] + MODES[mode][1], capture_output=True,
                              text=True, timeout=1800, cwd=ROOT)
    except subprocess.TimeoutExpired:
        return False, 'no end in 1800 s'
    lines = [line for line in done.stdout.splitlines() if not line.startswith('tb/')]
    return done.returncode == 0, '\n'.join(lines[-8:])


def run(files=None, work=None, modes=tuple(MODES), report=print, stop=False):
    """The number of modes that fail. stop: one mode at a time, and end at the first one that fails."""
    files = files or sources()
    work = work or os.path.join(ROOT, 'build', 'video')
    built = {}

    def vvp(mode):
        bench = MODES[mode][0]
        if bench not in built:
            built[bench] = compile_bench(files, work, bench)
        return built[bench]

    if stop:
        return 0 if all(run_mode(vvp(mode), mode)[0] for mode in modes) else 1
    if 'tmds' in modes:
        vectors()
    benches = [vvp(mode) for mode in modes]
    bad = 0
    with ThreadPoolExecutor(max_workers=run_tests.jobs()) as pool:
        for mode, (good, text) in zip(modes, pool.map(run_mode, benches, modes)):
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
