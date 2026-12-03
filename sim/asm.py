#!/usr/bin/env python3
"""asm.py - mini assembler per il sottoinsieme 65816X (LoROM, banco 0, 64 KB)."""
import re

IMPL = {'NOP': 0xEA, 'CLC': 0x18, 'SEC': 0x38, 'SEI': 0x78, 'CLI': 0x58, 'XCE': 0xFB,
        'INX': 0xE8, 'DEX': 0xCA, 'INY': 0xC8, 'DEY': 0x88, 'TAX': 0xAA, 'TXA': 0x8A,
        'TAY': 0xA8, 'TYA': 0x98, 'PHA': 0x48, 'PLA': 0x68, 'RTS': 0x60,
        'PHP': 0x08, 'PLP': 0x28,
        'PHX': 0xDA, 'PLX': 0xFA, 'PHY': 0x5A, 'PLY': 0x7A, 'RTI': 0x40, 'WAI': 0xCB, 'STP': 0xDB,
        'RTL': 0x6B, 'TXS': 0x9A, 'TSX': 0xBA, 'TXY': 0x9B, 'TYX': 0xBB, 'TCD': 0x5B, 'TDC': 0x7B,
        'TCS': 0x1B, 'TSC': 0x3B, 'PHB': 0x8B, 'PLB': 0xAB, 'PHK': 0x4B, 'PHD': 0x0B, 'PLD': 0x2B,
        'XBA': 0xEB, 'SED': 0xF8, 'CLD': 0xD8, 'CLV': 0xB8}
ACC = {'INC': 0x1A, 'DEC': 0x3A, 'ASL': 0x0A, 'LSR': 0x4A, 'ROL': 0x2A, 'ROR': 0x6A}   # INC A, ...
IMM8 = {'REP': 0xC2, 'SEP': 0xE2, 'WDM': 0x42, 'COP': 0x02}
IMMM = {'LDA': 0xA9, 'ADC': 0x69, 'SBC': 0xE9, 'CMP': 0xC9, 'AND': 0x29, 'ORA': 0x09, 'EOR': 0x49,
        'BIT': 0x89}
IMMX = {'LDX': 0xA2, 'LDY': 0xA0, 'CPX': 0xE0, 'CPY': 0xC0}
DP = {'TSB': 0x04, 'ORA': 0x05, 'ASL': 0x06, 'TRB': 0x14, 'BIT': 0x24, 'AND': 0x25, 'ROL': 0x26,
      'EOR': 0x45, 'LSR': 0x46, 'STZ': 0x64, 'ADC': 0x65, 'ROR': 0x66, 'STY': 0x84, 'STA': 0x85,
      'STX': 0x86, 'LDY': 0xA4, 'LDA': 0xA5, 'LDX': 0xA6, 'CPY': 0xC4, 'CMP': 0xC5, 'DEC': 0xC6,
      'CPX': 0xE4, 'SBC': 0xE5, 'INC': 0xE6}
DPX = {'ORA': 0x15, 'ASL': 0x16, 'BIT': 0x34, 'AND': 0x35, 'ROL': 0x36, 'EOR': 0x55, 'LSR': 0x56,
       'STZ': 0x74, 'ADC': 0x75, 'ROR': 0x76, 'STY': 0x94, 'STA': 0x95, 'LDY': 0xB4, 'LDA': 0xB5,
       'CMP': 0xD5, 'DEC': 0xD6, 'SBC': 0xF5, 'INC': 0xF6}
DPY = {'STX': 0x96, 'LDX': 0xB6}
IND = {'ORA': 0x12, 'AND': 0x32, 'EOR': 0x52, 'ADC': 0x72, 'STA': 0x92, 'LDA': 0xB2, 'CMP': 0xD2,
       'SBC': 0xF2, 'PEI': 0xD4}
INDX = {'ORA': 0x01, 'AND': 0x21, 'EOR': 0x41, 'ADC': 0x61, 'STA': 0x81, 'LDA': 0xA1, 'CMP': 0xC1,
        'SBC': 0xE1}
INDY = {'ORA': 0x11, 'AND': 0x31, 'EOR': 0x51, 'ADC': 0x71, 'STA': 0x91, 'LDA': 0xB1, 'CMP': 0xD1,
        'SBC': 0xF1}
INDL = {'ORA': 0x07, 'AND': 0x27, 'EOR': 0x47, 'ADC': 0x67, 'STA': 0x87, 'LDA': 0xA7, 'CMP': 0xC7,
        'SBC': 0xE7}
INDLY = {'ORA': 0x17, 'AND': 0x37, 'EOR': 0x57, 'ADC': 0x77, 'STA': 0x97, 'LDA': 0xB7, 'CMP': 0xD7,
         'SBC': 0xF7}
SR = {'ORA': 0x03, 'AND': 0x23, 'EOR': 0x43, 'ADC': 0x63, 'STA': 0x83, 'LDA': 0xA3, 'CMP': 0xC3,
      'SBC': 0xE3}
SRY = {'ORA': 0x13, 'AND': 0x33, 'EOR': 0x53, 'ADC': 0x73, 'STA': 0x93, 'LDA': 0xB3, 'CMP': 0xD3,
       'SBC': 0xF3}
ABS = {'TSB': 0x0C, 'ORA': 0x0D, 'ASL': 0x0E, 'TRB': 0x1C, 'BIT': 0x2C, 'AND': 0x2D, 'ROL': 0x2E,
       'EOR': 0x4D, 'LSR': 0x4E, 'ADC': 0x6D, 'ROR': 0x6E, 'STY': 0x8C, 'STA': 0x8D, 'STX': 0x8E,
       'STZ': 0x9C, 'LDY': 0xAC, 'LDA': 0xAD, 'LDX': 0xAE, 'CPY': 0xCC, 'CMP': 0xCD, 'DEC': 0xCE,
       'CPX': 0xEC, 'SBC': 0xED, 'INC': 0xEE, 'PEA': 0xF4}
ABSX = {'ORA': 0x1D, 'ASL': 0x1E, 'BIT': 0x3C, 'AND': 0x3D, 'ROL': 0x3E, 'EOR': 0x5D, 'LSR': 0x5E,
        'ADC': 0x7D, 'ROR': 0x7E, 'STA': 0x9D, 'STZ': 0x9E, 'LDY': 0xBC, 'LDA': 0xBD, 'CMP': 0xDD,
        'DEC': 0xDE, 'SBC': 0xFD, 'INC': 0xFE}
ABSY = {'ORA': 0x19, 'AND': 0x39, 'EOR': 0x59, 'ADC': 0x79, 'STA': 0x99, 'LDA': 0xB9, 'LDX': 0xBE,
        'CMP': 0xD9, 'SBC': 0xF9}
LONG = {'ORA': 0x0F, 'AND': 0x2F, 'EOR': 0x4F, 'ADC': 0x6F, 'STA': 0x8F, 'LDA': 0xAF, 'CMP': 0xCF,
        'SBC': 0xEF}
LONGX = {'ORA': 0x1F, 'AND': 0x3F, 'EOR': 0x5F, 'ADC': 0x7F, 'STA': 0x9F, 'LDA': 0xBF, 'CMP': 0xDF,
         'SBC': 0xFF}
BR = {'BRA': 0x80, 'BNE': 0xD0, 'BEQ': 0xF0, 'BCC': 0x90, 'BCS': 0xB0, 'BPL': 0x10, 'BMI': 0x30,
      'BVC': 0x50, 'BVS': 0x70}
BRL = {'BRL': 0x82, 'PER': 0x62}
JMPS = {'JMP': 0x4C, 'JSR': 0x20, 'JML': 0x5C, 'JSL': 0x22}
LONG_JUMPS = (0x5C, 0x22)


def _is_dp(val, digits):
    return (1 <= digits <= 2) or (digits == 0 and 0 <= val <= 0xFF)

class AsmError(Exception):
    pass

def _num(tok, labels=None):
    """The value of an operand and its count of hexadecimal digits (4 for a label). The forms
    "base+n" and "base-n" add a number; "<v" and ">v" take the low and the high byte."""
    tok = tok.strip()
    if tok[:1] in ('<', '>'):
        v = _num(tok[1:], labels)[0]
        return (v >> 8 if tok[0] == '>' else v) & 0xFF, 2
    m = re.fullmatch(r'(.+?)\s*([+-])\s*(\d+|\$[0-9A-Fa-f]+)', tok)
    if m:
        v, digits = _num(m.group(1), labels)
        n = _num(m.group(3))[0]
        return v + (n if m.group(2) == '+' else -n), digits
    if tok.startswith('$'):
        return int(tok[1:], 16), len(tok) - 1
    if re.fullmatch(r'\d+', tok):
        return int(tok), 0
    if labels is not None:
        if tok not in labels:
            raise AsmError("simbolo non definito: " + tok)
        return labels[tok], 4
    return 0, 4

def assemble(src):
    items = []          # (addr, kind, data...)
    labels = {}
    pc = 0x8000
    m8, x8 = True, True
    for ln, raw in enumerate(src.splitlines(), 1):
        line = raw.split(';')[0].strip()
        while True:
            mm = re.match(r'^([A-Za-z_]\w*):\s*(.*)$', line)
            if not mm:
                break
            labels[mm.group(1)] = pc
            line = mm.group(2)
        if not line:
            continue
        constant = re.match(r'^([A-Za-z_]\w*)\s*=\s*(\S+)$', line)
        if constant:
            labels[constant.group(1)] = _num(constant.group(2), labels)[0]
            continue
        parts = line.split(None, 1)
        mn = parts[0].upper() if not parts[0].startswith('.') else parts[0].lower()
        opd = parts[1].strip() if len(parts) > 1 else ''
        try:
            if mn == '.org':
                pc = _num(opd)[0]
            elif mn == '.byte':
                vals = [v.strip() for v in opd.split(',')]
                items.append((pc, 'bytes', vals))
                pc += len(vals)
            elif mn == '.word':
                vals = [v.strip() for v in opd.split(',')]
                items.append((pc, 'words', vals))
                pc += 2 * len(vals)
            elif mn in IMPL:
                items.append((pc, 'raw', [IMPL[mn]]))
                pc += 1
            elif mn == 'BRK':
                if opd:
                    items.append((pc, 'imm8', 0x00, opd.lstrip('#')))
                    pc += 2
                else:
                    items.append((pc, 'raw', [0x00]))
                    pc += 1
            elif mn in ('MVN', 'MVP'):                 # "MVN source,destination": two banks
                src_bank, dst_bank = opd.split(',')
                items.append((pc, 'bytes', ['$%02X' % (0x54 if mn == 'MVN' else 0x44), dst_bank,
                                            src_bank]))
                pc += 3
            elif mn in ACC and opd.upper() in ('A', ''):
                items.append((pc, 'raw', [ACC[mn]]))
                pc += 1
            elif mn in IMM8:
                items.append((pc, 'imm8', IMM8[mn], opd.lstrip('#') if opd else '0'))
                if mn in ('REP', 'SEP'):
                    v = _num(opd.lstrip('#'))[0]
                    if v & 0x20:
                        m8 = (mn == 'SEP')
                    if v & 0x10:
                        x8 = (mn == 'SEP')
                pc += 2
            elif mn in ('JMP', 'JSR') and opd.startswith('('):
                if opd.upper().endswith(',X)'):
                    op = 0xFC if mn == 'JSR' else 0x7C
                    items.append((pc, 'abs', op, opd[1:-3].strip()))
                elif mn == 'JMP' and opd.endswith(')'):
                    items.append((pc, 'abs', 0x6C, opd[1:-1].strip()))
                else:
                    raise AsmError("mode not supported: " + line)
                pc += 3
            elif mn in ('JMP', 'JML') and opd.startswith('[') and opd.endswith(']'):
                items.append((pc, 'abs', 0xDC, opd[1:-1].strip()))
                pc += 3
            elif mn in JMPS:
                items.append((pc, 'jmp', JMPS[mn], opd))
                pc += 4 if JMPS[mn] in LONG_JUMPS else 3
            elif mn in BR:
                items.append((pc, 'br', BR[mn], opd))
                pc += 2
            elif mn in BRL:
                items.append((pc, 'brl', BRL[mn], opd))
                pc += 3
            elif opd.startswith('#'):
                if mn == 'PEA':
                    items.append((pc, 'abs', 0xF4, opd[1:].strip()))
                    pc += 3
                else:
                    tab = IMMM if mn in IMMM else IMMX
                    if mn not in tab:
                        raise AsmError("immediato non valido per " + mn)
                    wide = not (m8 if tab is IMMM else x8)
                    items.append((pc, 'imm', tab[mn], opd[1:], wide))
                    pc += 3 if wide else 2
            elif re.fullmatch(r'\((.+),\s*[Ss]\),\s*[Yy]', opd):
                inner = re.fullmatch(r'\((.+),\s*[Ss]\),\s*[Yy]', opd).group(1).strip()
                items.append((pc, 'imm8', SRY[mn], inner))
                pc += 2
            elif re.fullmatch(r'\[(.+)\],\s*[Yy]', opd):
                inner = re.fullmatch(r'\[(.+)\],\s*[Yy]', opd).group(1).strip()
                items.append((pc, 'imm8', INDLY[mn], inner))
                pc += 2
            elif re.fullmatch(r'\[(.+)\]', opd):
                inner = re.fullmatch(r'\[(.+)\]', opd).group(1).strip()
                items.append((pc, 'imm8', INDL[mn], inner))
                pc += 2
            elif re.fullmatch(r'\((.+),\s*[Xx]\)', opd):
                inner = re.fullmatch(r'\((.+),\s*[Xx]\)', opd).group(1).strip()
                items.append((pc, 'imm8', INDX[mn], inner))
                pc += 2
            elif re.fullmatch(r'\((.+)\),\s*[Yy]', opd):
                inner = re.fullmatch(r'\((.+)\),\s*[Yy]', opd).group(1).strip()
                items.append((pc, 'imm8', INDY[mn], inner))
                pc += 2
            elif re.fullmatch(r'\((.+)\)', opd):
                inner = re.fullmatch(r'\((.+)\)', opd).group(1).strip()
                items.append((pc, 'imm8', IND[mn], inner))
                pc += 2
            elif opd.upper().endswith(',S'):
                items.append((pc, 'imm8', SR[mn], opd[:-2].strip()))
                pc += 2
            elif opd.upper().endswith(',X'):
                a = opd[:-2].strip()
                val, digits = _num(a)
                if mn in LONGX and digits > 4:
                    items.append((pc, 'long', LONGX[mn], a))
                    pc += 4
                elif mn in DPX and _is_dp(val, digits):
                    items.append((pc, 'imm8', DPX[mn], a))
                    pc += 2
                else:
                    items.append((pc, 'abs', ABSX[mn], a))
                    pc += 3
            elif opd.upper().endswith(',Y'):
                a = opd[:-2].strip()
                val, digits = _num(a)
                if mn in DPY and _is_dp(val, digits):
                    items.append((pc, 'imm8', DPY[mn], a))
                    pc += 2
                else:
                    items.append((pc, 'abs', ABSY[mn], a))
                    pc += 3
            else:
                val, digits = _num(opd)
                if mn in LONG and digits > 4:
                    items.append((pc, 'long', LONG[mn], opd))
                    pc += 4
                elif mn in DP and _is_dp(val, digits):
                    items.append((pc, 'imm8', DP[mn], opd))
                    pc += 2
                elif mn in ABS:
                    items.append((pc, 'abs', ABS[mn], opd))
                    pc += 3
                else:
                    raise AsmError("istruzione non supportata: " + line)
        except KeyError:
            raise AsmError("riga %d: modo non supportato: %s" % (ln, raw.strip()))
    image = bytearray(0x10000)
    used = set()

    def put(addr, bs):
        for i, b in enumerate(bs):
            off = addr + i - 0x8000
            if not 0 <= off < 0x8000:
                raise AsmError("indirizzo fuori ROM: %04X" % (addr + i))
            if off in used:
                raise AsmError("due blocchi sullo stesso indirizzo: %04X" % (addr + i))
            used.add(off)
            image[off] = b & 0xFF

    for it in items:
        addr, kind = it[0], it[1]
        if kind == 'raw':
            put(addr, it[2])
        elif kind == 'imm8':
            put(addr, [it[2], _num(it[3], labels)[0]])
        elif kind == 'imm':
            v = _num(it[3], labels)[0]
            put(addr, [it[2], v & 0xFF] + ([(v >> 8) & 0xFF] if it[4] else []))
        elif kind == 'abs':
            v = _num(it[3], labels)[0]
            put(addr, [it[2], v & 0xFF, (v >> 8) & 0xFF])
        elif kind == 'long':
            v = _num(it[3], labels)[0]
            put(addr, [it[2], v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF])
        elif kind == 'jmp':
            v = _num(it[3], labels)[0]
            if it[2] in LONG_JUMPS:
                put(addr, [it[2], v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF])      # the bank
            else:
                put(addr, [it[2], v & 0xFF, (v >> 8) & 0xFF])
        elif kind == 'br':
            t = _num(it[3], labels)[0]
            d = t - (addr + 2)
            if not -128 <= d <= 127:
                raise AsmError("salto troppo lungo a %s" % it[3])
            put(addr, [it[2], d & 0xFF])
        elif kind == 'brl':
            t = _num(it[3], labels)[0]
            d = t - (addr + 3)
            if not -32768 <= d <= 32767:
                raise AsmError("salto troppo lungo a %s" % it[3])
            put(addr, [it[2], d & 0xFF, (d >> 8) & 0xFF])
        elif kind == 'bytes':
            put(addr, [_num(v, labels)[0] for v in it[2]])
        elif kind == 'words':
            bs = []
            for v in it[2]:
                n = _num(v, labels)[0]
                bs += [n & 0xFF, (n >> 8) & 0xFF]
            put(addr, bs)
    return bytes(image), labels

if __name__ == '__main__':
    import sys
    img, lab = assemble(open(sys.argv[1]).read())
    open(sys.argv[2], 'w').write('\n'.join('%02x' % b for b in img) + '\n')
    print("ROM scritta in", sys.argv[2], "- simboli:", ", ".join("%s=%04X" % kv for kv in sorted(lab.items())))
