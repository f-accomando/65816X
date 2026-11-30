#!/usr/bin/env python3
"""snes_speed.py - the length of a processor cycle of the SNES, in master clocks. Written from the
facts of docs/design/snes-timing.md, section 1, without looking at the Verilog.

Use: snes_speed.py <log> [--regions]
Each line of the log: "<address> <vda> <vpa> <memsel> <clocks>", the address in hexadecimal. The
program fails if a cycle has another length, or if the log is empty. With --regions it also fails
if one region, one kind of cycle, or one value of MEMSEL never appears."""
import sys

# (name, first bank, last bank, first address, last address, clocks, clocks with MEMSEL 1)
# The banks $00-$3F and $80-$BF are the "system" banks.
SYSTEM = [
    ('work RAM mirror', 0x0000, 0x1FFF, 8),
    ('video and sound ports', 0x2000, 0x3FFF, 6),
    ('serial controller ports', 0x4000, 0x41FF, 12),
    ('processor registers', 0x4200, 0x5FFF, 6),
    ('expansion', 0x6000, 0x7FFF, 8),
]
IO_CLOCKS = 6                           # a cycle without a memory access


def region(address):
    """(name of the region, True if MEMSEL gives it 6 clocks)."""
    bank = address >> 16
    low = address & 0xFFFF
    upper = bank >= 0x80
    if bank & 0x40:                                    # $40-$7F and $C0-$FF
        return ('upper banks $C0-$FF', True) if upper else ('banks $40-$7F', False)
    for name, first, last, _ in SYSTEM:
        if first <= low <= last:
            return name, False
    return ('ROM of banks $80-$BF', True) if upper else ('ROM of banks $00-$3F', False)


def length(address, vda, vpa, memsel):
    """Master clocks of one cycle. vda = vpa = 0 is a cycle without a memory access."""
    if not vda and not vpa:
        return IO_CLOCKS
    name, fast = region(address)
    for other, _, _, clocks in SYSTEM:
        if name == other:
            return clocks
    return 6 if fast and memsel else 8


ALL_REGIONS = [entry[0] for entry in SYSTEM] + [
    'ROM of banks $00-$3F', 'ROM of banks $80-$BF', 'banks $40-$7F', 'upper banks $C0-$FF']


def problem(path):
    """None if each cycle of the log has its length, or a text about the first wrong one."""
    total = 0
    with open(path) as log:
        for number, line in enumerate(log, 1):
            fields = line.split()
            try:
                address = int(fields[0], 16)
                vda, vpa, memsel, clocks = (int(value) for value in fields[1:5])
            except (ValueError, IndexError):
                return "line %d of the cycle log is not readable: %s" % (number, line.strip())
            total += 1
            if clocks != length(address, vda, vpa, memsel):
                return "line %d of the cycle log: $%06X took %d clocks, %d expected" % (
                    number, address, clocks, length(address, vda, vpa, memsel))
    return None if total else "the cycle log is empty"


def main(argv):
    if len(argv) not in (2, 3) or (len(argv) == 3 and argv[2] != '--regions'):
        raise SystemExit(__doc__)
    total = bad = 0
    seen = set()
    with open(argv[1]) as log:
        for number, line in enumerate(log, 1):
            fields = line.split()
            address = int(fields[0], 16)
            vda, vpa, memsel, clocks = (int(value) for value in fields[1:5])
            want = length(address, vda, vpa, memsel)
            total += 1
            if clocks != want:
                bad += 1
                if bad <= 10:
                    print("line %d: $%06X vda %d vpa %d memsel %d: %d clocks, %d expected"
                          % (number, address, vda, vpa, memsel, clocks, want))
            if vda or vpa:
                seen.add((region(address)[0], vda, vpa, memsel))
            else:
                seen.add(('no access', 0, 0, memsel))
    print("%d cycles, %d with a wrong length" % (total, bad))
    missing = []
    if len(argv) == 3:
        wanted = [(name, vda, vpa, memsel) for name in ALL_REGIONS
                  for vda, vpa in ((0, 1), (1, 0), (1, 1)) for memsel in (0, 1)]
        wanted += [('no access', 0, 0, memsel) for memsel in (0, 1)]
        missing = [item for item in wanted if item not in seen]
        for item in missing[:10]:
            print("never seen: %s, vda %d, vpa %d, memsel %d" % item)
        print("%d kinds of cycle never seen" % len(missing))
    return 1 if bad or missing or total == 0 else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
