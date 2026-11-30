#!/usr/bin/env python3
"""dma_time.py - the times of the DMA on the full system (tb/tb_dma_time.v, in Icarus Verilog).
The model comes from the facts of docs/design/snes-timing.md, section 1, without looking at the
Verilog.

A program makes transfers of 1, 2, and 255 bytes on 1, 3, and 8 channels, from each even position
of the master clocks since reset, in the slow ROM and in the fast ROM. Then it makes some in
accelerated mode, and some more at the speed of the original. It runs twice: with a master clock in
each clk, and with master clocks far from each other. The bench logs one line for each stop of the
processor: the master clocks since reset modulo 8 at its start, its length, the
cycle that waited, the bytes, the channels, and the processor cycles between the write of $420B and
the stop. Each line must equal the model, and the number of stops that of the program."""
import os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm, rom_load, run_tests, snes_speed

ROOT = run_tests.ROOT
BENCH = 'tb_dma_time'
SIZES = (1, 2, 255)
CHANNELS = (1, 3, 8)
SHIFTS = 4                      # NOPs before the write of $420B: they move its position


def model(start, address, vda, vpa, memsel, fast, bytes_moved, channels, ref_busy, ref_end):
    """Master clocks of one stop that starts "start" master clocks after a multiple of 8."""
    align = 8 - start if start else 8
    busy = align + 8 + 8 * channels + 8 * bytes_moved + ref_busy    # the DMA waits for a refresh
    if fast:                                   # the processor goes on after the last byte
        return max(busy, ref_end)
    cycle = snes_speed.length(address, vda, vpa, memsel)
    return max(busy + (cycle - busy % cycle), ref_end)


def program():
    """(the text of the program, the list of (bytes, channels) of its transfers)."""
    lines = ['        .org $8000', 'reset:  CLC', '        XCE', '        SEP #$20']
    transfers = []
    labels = 0
    for part in ('slow', 'fast ROM', 'accelerated', 'again'):
        if part == 'fast ROM':                     # go on in bank $80, in the fast ROM
            lines += ['        LDA #$01', '        STA $420D', 'JUMP']
        if part in ('accelerated', 'again'):
            lines += ['        LDA #$%02X' % (part == 'accelerated'), '        STA $5F01']
        for k in CHANNELS:
            for n in SIZES:
                if part != 'slow' and (n == 2 or k == 3):
                    continue
                if part in ('accelerated', 'again') and (n != 1 or k != 1):
                    continue
                for shift in range(SHIFTS):
                    for c in range(k):
                        base = 0x4300 + 16 * c
                        for register, value in ((0, 0x00), (1, 0x80), (2, 0x00), (3, 0xC0), (4, 0x00),
                                                (5, n & 0xFF), (6, n >> 8)):
                            lines += ['        LDA #$%02X' % value, '        STA $%04X' % (base + register)]
                    lines += ['        LDA #$%02X' % ((1 << k) - 1)]
                    lines += ['        NOP'] * shift
                    # the instruction after the write decides the cycle that waits
                    lines += ['        STA $420B', '        NOP' if shift % 2 else '        LDA $0010']
                    transfers.append((n * k, k))
                    labels += 1
    lines += ['        LDA #$A5', '        STA $0100', 'done:   BRA done', '        .org $FFFC',
              '        .word reset']
    text = '\n'.join(lines) + '\n'
    # the jump to bank $80 needs the address of the instruction after it
    probe = asm.assemble(text.replace('JUMP', 'jump:   JML $800000'))[1]
    target = 0x800000 | (probe['jump'] + 4)
    return text.replace('JUMP', '        JML $%06X' % target), transfers


def check_run(vvp, work, pattern, transfers, sdram=False):
    """The problems of one run of the bench."""
    for old in ('dma.log', 'speed.txt'):
        if os.path.exists(os.path.join(work, old)):
            os.remove(os.path.join(work, old))
    done = subprocess.run([os.environ.get('VVP', 'vvp'), '-n', os.path.abspath(vvp), '+out=dma.log',
                           '+speed=speed.txt', '+pattern=%d' % pattern], cwd=work, capture_output=True,
                          text=True, timeout=900)
    problems = []
    if done.returncode != 0:
        problems.append('the simulation failed: ' + done.stdout.strip()[-300:])
    stops = []
    if os.path.exists(os.path.join(work, 'dma.log')):
        with open(os.path.join(work, 'dma.log')) as log:
            stops = [line.split() for line in log]
    if len(stops) != len(transfers):
        problems.append('%d stops of the processor, %d transfers' % (len(stops), len(transfers)))
    phases = set()
    refreshed = 0
    for number, (fields, (bytes_want, channels_want)) in enumerate(zip(stops, transfers)):
        start, clocks = int(fields[0]), int(fields[1])
        address = int(fields[2], 16)
        vda, vpa, memsel, fast, bytes_moved, channels, before, ref_busy, ref_end = (
            int(value) for value in fields[3:12])
        want = model(start, address, vda, vpa, memsel, fast, bytes_moved, channels, ref_busy, ref_end)
        refreshed += bool(ref_busy)
        phases.add((start, fast, snes_speed.length(address, vda, vpa, memsel)))
        if (bytes_moved, channels, before) != (bytes_want, channels_want, 2) or clocks != want:
            problems.append('stop %d: from %d, speed %d, %d master clocks (%d expected), %d bytes of %d, '
                            '%d channels of %d, %d cycles after the write (2 expected)'
                            % (number, start, fast, clocks, want, bytes_moved, bytes_want, channels,
                               channels_want, before))
    if not problems:
        for position in (0, 2, 4, 6):
            if not any(p[0] == position and not p[1] for p in phases):
                problems.append('no stop from position %d' % position)
        for length in (6, 8):
            if not any(p[2] == length and not p[1] for p in phases):
                problems.append('no stop before a cycle of %d master clocks' % length)
        if not refreshed:
            problems.append('no refresh inside a transfer')
        if not any(p[1] for p in phases):
            problems.append('no stop in accelerated mode')
        wrong = snes_speed.problem(os.path.join(work, 'speed.txt'), sdram)
        if wrong:
            problems.append(wrong)
    return problems, len(stops), len(phases)


def run(sources=None, work=None, report=print):
    """The number of problems (0 if the test passes)."""
    sources = sources or [os.path.join(ROOT, p) for p in run_tests.RTL]
    work = work or os.path.join(ROOT, 'build', 'dma')
    os.makedirs(work, exist_ok=True)
    text, transfers = program()
    rom_load.write_hex(os.path.join(work, 'rom.hex'), asm.assemble(text)[0])
    vvp = os.path.join(work, BENCH + '.vvp')
    # tb/ppu_stub.v takes the place of the video part: a faster run
    files = [s for s in sources if not s.endswith('ppu_top.v')] + [os.path.join(ROOT, 'tb', 'ppu_stub.v')]
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-DPPU_STUB', '-I',
                    os.path.join(ROOT, 'tb'), '-s', BENCH, '-o', vvp] + run_tests.defines(files) + files
                   + [os.path.join(ROOT, 'tb', BENCH + '.v')], check=True, cwd=ROOT)
    total = 0
    for pattern in (0, 1):
        problems, stops, kinds = check_run(vvp, work, pattern, transfers, bool(run_tests.defines(files)))
        total += len(problems)
        if report:
            for problem in problems[:8]:
                report('     ' + problem)
            report('DMA times, mce pattern %d: %s (%d stops, %d kinds of start and cycle)'
                   % (pattern, 'FAIL' if problems else 'PASS', stops, kinds))
        if problems:
            break
    return total


if __name__ == '__main__':
    sys.exit(1 if run(run_tests.sdram_sources()) else 0)           # "make dma": with the SDRAM
