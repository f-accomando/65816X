#!/usr/bin/env python3
"""pnr_report.py - the summary of a run of nextpnr-ecp5 (make pnr): the resources of the device and
the highest frequency of the system clock, from the log, and the slowest path. It fails if the log
gives no frequency, or a frequency below the floor. The floor is below the 25 MHz of the board: the
design does not reach that clock yet (docs/progress/system.md). The floor finds a design that gets
slower.

Use: pnr_report.py <log of nextpnr> [lowest frequency in MHz]"""
import re, sys

BOARD_CLOCK = 25.0
FLOOR = 19.0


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


def slowest_path(text, most=90):
    """The lines of the last report of the slowest path between two registers of a clock."""
    lines = text.splitlines()
    starts = [i for i, line in enumerate(lines)
              if "Critical path report for clock" in line and 'cross-domain' not in line]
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
        raise SystemExit("use: pnr_report.py <log of nextpnr> [lowest frequency in MHz]")
    lowest = float(sys.argv[2]) if len(sys.argv) == 3 else FLOOR
    with open(sys.argv[1], errors='replace') as f:
        text = f.read()
    resources, clocks = read(text)
    for line in slowest_path(text):
        print(line)
    for line in resources:
        print(line)
    for name, value in clocks.items():
        print('clock %s: highest frequency %.2f MHz' % (name, value))
    if not clocks:
        print('FAIL: the log gives no frequency')
        return 1
    worst = min(clocks.values())
    if worst < lowest:
        print('FAIL: %.2f MHz is below the floor, %.2f MHz' % (worst, lowest))
        return 1
    if worst < BOARD_CLOCK:
        print('NOTE: %.2f MHz is below the clock of the board, %.2f MHz' % (worst, BOARD_CLOCK))
    print('place and route: PASS')
    return 0


if __name__ == '__main__':
    sys.exit(main())
