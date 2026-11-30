#!/usr/bin/env python3
"""pnr_report.py - the summary of a run of nextpnr-ecp5 (make pnr): the resources of the device, the
highest frequency of each clock, from the log, and the slowest path of the clock with the least
margin. It fails if a clock does not reach its frequency: the bit clock of the video output its
125 MHz, and each other clock the floor, the 25 MHz of the board
(docs/design/snes-timing.md, step S9). It fails also if the log gives no frequency, or no clock of
125 MHz: then the tool did not take the frequencies from the PLL.

Use: pnr_report.py <log of nextpnr> [floor in MHz]"""
import re, sys

BOARD_CLOCK = 25.0
FLOOR = 25.0
BIT_CLOCK = 125.0               # of the DVI signals (rtl/board/pll_video.v)


def read(text):
    """(lines of the resources, {clock: (highest frequency, frequency that the tool asked or None)}).
    The last value of a clock counts: nextpnr prints an estimate after placement, and the result
    after routing."""
    resources = []
    for line in text.splitlines():
        found = re.search(r'(TRELLIS_COMB|TRELLIS_FF|DP16KD|MULT18X18D|TRELLIS_RAMW):\s+(\d+)/\s*(\d+)\s+(\d+)%', line)
        if found:
            resources.append('%-14s %6s of %6s (%s%%)' % found.groups())
    clocks = {}
    pattern = r"Max frequency for clock\s+'([^']+)':\s+([0-9.]+) MHz(?:\s+\((?:PASS|FAIL) at ([0-9.]+) MHz\))?"
    for name, value, asked in re.findall(pattern, text):
        clocks[name] = (float(value), float(asked) if asked else None)
    return resources, clocks


def need(asked, floor):
    """The frequency that a clock must reach."""
    return asked if asked and asked > BOARD_CLOCK else floor


def slowest_path(text, clock, most=90):
    """The lines of the last report of the slowest path between two registers of the clock."""
    lines = text.splitlines()
    starts = [i for i, line in enumerate(lines)
              if "Critical path report for clock" in line and 'cross-domain' not in line and clock in line]
    if not starts:
        return []
    out = []
    for line in lines[starts[-1]:]:
        if out and ('Critical path report' in line or 'Max frequency' in line or 'Max delay' in line):
            break
        out.append(line)
    return out if len(out) <= most else out[:most // 2] + ['   ... %d lines ...' % (len(out) - most)] + out[-most // 2:]


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit("use: pnr_report.py <log of nextpnr> [floor in MHz]")
    floor = float(sys.argv[2]) if len(sys.argv) == 3 else FLOOR
    with open(sys.argv[1], errors='replace') as f:
        text = f.read()
    resources, clocks = read(text)
    tightest = min(clocks, key=lambda n: clocks[n][0] / need(clocks[n][1], floor)) if clocks else ''
    for line in slowest_path(text, tightest):
        print(line)
    for line in resources:
        print(line)
    failed = False
    for name, (value, asked) in clocks.items():
        low = need(asked, floor)
        print('clock %s: highest frequency %.2f MHz, needed %.2f MHz' % (name, value, low))
        if value < low:
            print('FAIL: the clock %s is too slow' % name)
            failed = True
    if not clocks:
        print('FAIL: the log gives no frequency')
        return 1
    if not any(asked and asked >= BIT_CLOCK for _, asked in clocks.values()):
        print('FAIL: no clock of %.0f MHz in the log' % BIT_CLOCK)
        return 1
    if failed:
        return 1
    print('place and route: PASS')
    return 0


if __name__ == '__main__':
    sys.exit(main())
