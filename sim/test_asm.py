#!/usr/bin/env python3
"""test_asm.py - checks all addressing modes and instructions of sim/asm.py."""
import asm


def check_bytes(src, expected):
    img, _ = asm.assemble(src)
    got = list(img[:len(expected)])
    assert got == expected, "expected %s, got %s\n%s" % (
        ['%02X' % b for b in expected],
        ['%02X' % b for b in got],
        src,
    )


def main():
    # Direct page, indexed, and bit/zero instructions
    check_bytes(
        ".org $8000\n"
        "LDA $10\nSTA $20,X\nLDX $30,Y\nSTZ $40\nTSB $50\nTRB $60\n",
        [0xA5, 0x10, 0x95, 0x20, 0xB6, 0x30, 0x64, 0x40, 0x04, 0x50, 0x14, 0x60],
    )
    # Indirect, indexed indirect, indirect long, stack relative
    check_bytes(
        ".org $8000\n"
        "LDA ($10)\nSTA ($20,X)\nADC ($30),Y\nLDA [$40]\nSTA [$50],Y\n"
        "LDA $04,S\nSTA ($06,S),Y\n",
        [0xB2, 0x10, 0x81, 0x20, 0x71, 0x30, 0xA7, 0x40, 0x97, 0x50,
         0xA3, 0x04, 0x93, 0x06],
    )
    # Long, absolute, and stack/jump extensions
    check_bytes(
        ".org $8000\n"
        "ORA $012345\nEOR $023456,X\nCMP $1234,Y\n"
        "PEA #$1234\nPEI ($10)\nCOP #$42\nBRK #$99\n"
        "JMP ($1000)\nJMP ($2000,X)\nJML [$3000]\nJSR ($4000,X)\n",
        [0x0F, 0x45, 0x23, 0x01, 0x5F, 0x56, 0x34, 0x02, 0xD9, 0x34, 0x12,
         0xF4, 0x34, 0x12, 0xD4, 0x10, 0x02, 0x42, 0x00, 0x99,
         0x6C, 0x00, 0x10, 0x7C, 0x00, 0x20, 0xDC, 0x00, 0x30, 0xFC, 0x00, 0x40],
    )
    # BRL and PER 16-bit relative branches
    check_bytes(
        ".org $8000\n"
        "start: PER end\n"
        "       BRL start\n"
        "end:   NOP\n",
        [0x62, 0x03, 0x00, 0x82, 0xFA, 0xFF, 0xEA],
    )
    # 16-bit immediate after REP #$30 and back to 8-bit after SEP #$30
    check_bytes(
        ".org $8000\n"
        "REP #$30\nLDA #$1234\nLDX #$5678\nSEP #$30\nLDA #$12\n",
        [0xC2, 0x30, 0xA9, 0x34, 0x12, 0xA2, 0x78, 0x56, 0xE2, 0x30, 0xA9, 0x12],
    )
    print("asm: PASS")


if __name__ == '__main__':
    main()
