#!/usr/bin/env python3
"""gen_boot_rom.py - assemble tests/boot.asm into rtl/boot_rom.v, the boot ROM of 4 KB.

Use: gen_boot_rom.py              write rtl/boot_rom.v
     gen_boot_rom.py --check      fail if rtl/boot_rom.v is not up to date
The program of the ROM is in the Verilog file, so that no tool needs a file next to it."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm

ROOT = os.path.dirname(HERE)
SOURCE = os.path.join(ROOT, 'tests', 'boot.asm')
TARGET = os.path.join(ROOT, 'rtl', 'boot_rom.v')
BASE, SIZE = 0xF000, 4096
LEAVE = 64                      # the bytes that the program copies to the WRAM


def module(source):
    """The text of boot_rom.v for the text of the program."""
    image, labels = asm.assemble(source)
    if any(image[:BASE - 0x8000]):
        raise SystemExit('the boot program must stay at $F000 or above')
    end = labels['leave'] + LEAVE
    if end > 0xFFE0 or any(image[end - 0x8000:0xFFE0 - 0x8000]):
        raise SystemExit('the last instructions of the boot program have more than %d bytes' % LEAVE)
    data = image[BASE - 0x8000:BASE - 0x8000 + SIZE]
    lines = ['// boot_rom.v - made by sim/gen_boot_rom.py from tests/boot.asm: do not change it by hand.',
             '// The boot ROM of 4 KB: block memory with a registered read.',
             'module boot_rom (',
             '  input clk,',
             '  input [11:0] addr,',
             '  output reg [7:0] data',
             ');',
             '  reg [7:0] mem [0:4095];',
             '  initial begin']
    for start in range(0, SIZE, 8):
        lines.append('    ' + ' '.join("mem[%4d] = 8'h%02x;" % (a, data[a]) for a in range(start, start + 8)))
    lines += ['  end',
              '  always @(posedge clk) data <= mem[addr];',
              'endmodule', '']
    return '\n'.join(lines)


def main(argv):
    with open(SOURCE, encoding='utf-8') as f:
        text = module(f.read())
    if argv == ['--check']:
        with open(TARGET, encoding='utf-8') as f:
            same = f.read().replace('\r\n', '\n') == text
        print('rtl/boot_rom.v: %s' % ('up to date' if same else 'NOT up to date: run sim/gen_boot_rom.py'))
        return 0 if same else 1
    if argv:
        print(__doc__)
        return 2
    with open(TARGET, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)
    print('wrote rtl/boot_rom.v')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
