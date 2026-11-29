#!/usr/bin/env python3
"""pnr_report.py - the summary of a run of nextpnr-ecp5 (make pnr): the resources of the device and
the highest frequency of the system clock, from the log. It fails if the log gives no frequency, or
a frequency below the clock of the board.

Use: pnr_report.py <log of nextpnr> [lowest frequency in MHz]"""
import re, sys

BOARD_CLOCK = 25.0


def read(text):
    """(lines of the resources, {clock: highest frequency in MHz}). The last value of a clock counts:
    nextpnr prints an estimate after placement, and the result after routing."""
    resources = []
    for line in text.splitlines():
        found = re.search(r'(TRELLIS_COMB|TRELLIS_FF|DP16KD|MULT18X18D|TRELLIS_RAMW):\s+(\d+)/\s*(\d+)\s+(\d+)%', line)
        if found:
            resources.append('%-14s %6s of %6s (%s%%)' % found.groups())
    clocks = {}
    for name, value in re.findall(r"Max frequency for clock\s+'([^']+)':\s+([0-9.]+) MHz", text):
        clocks[name] = float(value)
    return resources, clocks


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit("use: pnr_report.py <log of nextpnr> [lowest frequency in MHz]")
    lowest = float(sys.argv[2]) if len(sys.argv) == 3 else BOARD_CLOCK
    with open(sys.argv[1], errors='replace') as f:
        resources, clocks = read(f.read())
    for line in resources:
        print(line)
    for name, value in clocks.items():
        print('clock %s: highest frequency %.2f MHz' % (name, value))
    if not clocks:
        print('FAIL: the log gives no frequency')
        return 1
    worst = min(clocks.values())
    if worst < lowest:
        print('FAIL: %.2f MHz is below the clock of the board, %.2f MHz' % (worst, lowest))
        return 1
    print('place and route: PASS')
    return 0


if __name__ == '__main__':
    sys.exit(main())
