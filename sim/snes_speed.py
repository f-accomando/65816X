#!/usr/bin/env python3
"""snes_speed.py - the length of a processor cycle of the SNES, in master clocks. Written from the
facts of docs/design/snes-timing.md, section 1, without looking at the Verilog.

Use: snes_speed.py <log> [--regions] [--sdram]
Each line of the log: "<address> <vda> <vpa> <memsel> <fast> <pulses> <clocks> <end> [<read>]", the
address in hexadecimal. "pulses" counts the master clocks of the cycle, "clocks" the clocks of the
circuit, "end" is 1 if the last clock holds a master clock, and "read" is 1 for a read. In
accelerated mode (fast = 1) a cycle takes 3 clocks, except an access to the video and I/O chips,
which keeps its master clocks, and a read of the cartridge that misses the read buffer, which takes
7 clocks: the request goes out one clock after the strobe (docs/design/memory.md, section 2.5). A
read that the buffer holds takes 3 clocks. A line without "read" is no read of a cartridge. With
the SDRAM (--sdram), a refresh can make a miss wait: up to 2 clocks more.
The program fails if a cycle has another length, or if the log is empty. With --regions it also
fails if one region, one kind of cycle, one value of MEMSEL, or one speed of the accelerated mode
never appears."""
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
QUICK_CLOCKS = 3                        # clocks of the circuit in accelerated mode
MISS_CLOCKS = 7                         # the same for a read of the cartridge that misses the buffer
REFRESH_CLOCKS = 2                      # what a refresh of the SDRAM can add to a miss
WINDOWS = ((0x2100, 0x21FF), (0x4000, 0x43FF))   # of the system banks: the video and I/O chips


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


def keeps_time(address, vda, vpa):
    """True for an access that keeps its length in accelerated mode."""
    if not (vda or vpa) or (address >> 16) & 0x40:
        return False
    low = address & 0xFFFF
    return any(first <= low <= last for first, last in WINDOWS)


def cartridge(address):
    """True for an address of the ROM: offset $8000-$FFFF of each bank but $7E and $7F."""
    return address & 0x8000 != 0 and (address >> 16) not in (0x7E, 0x7F)


def check_line(line, sdram=False):
    """(None or a text about a wrong length, the kind of the cycle for the coverage)."""
    fields = line.split()
    address = int(fields[0], 16)
    vda, vpa, memsel, fast, pulses, clocks, end = (int(value) for value in fields[1:8])
    read = len(fields) > 8 and int(fields[8]) == 1
    enh = len(fields) > 9 and int(fields[9]) == 1
    if fast and not keeps_time(address, vda, vpa):
        right = clocks == QUICK_CLOCKS
        want = "%d clocks" % QUICK_CLOCKS
        if read and cartridge(address):
            slack = REFRESH_CLOCKS if sdram else 0
            if enh:
                right = QUICK_CLOCKS <= clocks <= MISS_CLOCKS + slack + 6
                want = "%d..%d clocks" % (QUICK_CLOCKS, MISS_CLOCKS + slack + 6)
            else:
                right = right or MISS_CLOCKS <= clocks <= MISS_CLOCKS + slack
                want = "%d clocks, or %d" % (QUICK_CLOCKS, MISS_CLOCKS)
        kind = ('quick',)
    else:
        right = pulses == length(address, vda, vpa, memsel) and end == 1
        want = "%d master clocks" % length(address, vda, vpa, memsel)
        if fast:
            kind = ('window', address & 0xFF00 > 0x3000)
        elif vda or vpa:
            kind = (region(address)[0], vda, vpa, memsel)
        else:
            kind = ('no access', 0, 0, memsel)
    if right:
        return None, kind
    return "$%06X (vda %d, vpa %d, memsel %d, fast %d) took %d master clocks in %d clocks, end %d: %s expected" % (
        address, vda, vpa, memsel, fast, pulses, clocks, end, want), kind


def problem(path, sdram=False):
    """None if each cycle of the log has its length, or a text about the first wrong one."""
    total = 0
    with open(path) as log:
        for number, line in enumerate(log, 1):
            try:
                wrong, _ = check_line(line, sdram)
            except (ValueError, IndexError):
                return "line %d of the cycle log is not readable: %s" % (number, line.strip())
            total += 1
            if wrong:
                return "line %d of the cycle log: %s" % (number, wrong)
    return None if total else "the cycle log is empty"


def main(argv):
    sdram = '--sdram' in argv[2:]
    argv = [word for word in argv if word != '--sdram']
    if len(argv) not in (2, 3) or (len(argv) == 3 and argv[2] != '--regions'):
        raise SystemExit(__doc__)
    total = bad = 0
    seen = set()
    with open(argv[1]) as log:
        for number, line in enumerate(log, 1):
            wrong, kind = check_line(line, sdram)
            total += 1
            seen.add(kind)
            if wrong:
                bad += 1
                if bad <= 10:
                    print("line %d: %s" % (number, wrong))
    print("%d cycles, %d with a wrong length" % (total, bad))
    missing = []
    if len(argv) == 3:
        wanted = [(name, vda, vpa, memsel) for name in ALL_REGIONS
                  for vda, vpa in ((0, 1), (1, 0), (1, 1)) for memsel in (0, 1)]
        wanted += [('no access', 0, 0, memsel) for memsel in (0, 1)]
        wanted += [('quick',), ('window', False), ('window', True)]
        missing = [item for item in wanted if item not in seen]
        for item in missing[:10]:
            print("never seen: %s" % (item,))
        print("%d kinds of cycle never seen" % len(missing))
    return 1 if bad or missing or total == 0 else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
