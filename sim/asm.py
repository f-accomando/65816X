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
IMM8 = {'REP': 0xC2, 'SEP': 0xE2, 'WDM': 0x42}
IMMM = {'LDA': 0xA9, 'ADC': 0x69, 'SBC': 0xE9, 'CMP': 0xC9, 'AND': 0x29, 'ORA': 0x09, 'EOR': 0x49,
        'BIT': 0x89}
IMMX = {'LDX': 0xA2, 'LDY': 0xA0, 'CPX': 0xE0, 'CPY': 0xC0}
ABS = {'LDA': 0xAD, 'STA': 0x8D, 'ADC': 0x6D, 'SBC': 0xED, 'CMP': 0xCD, 'LDX': 0xAE, 'LDY': 0xAC,
       'STX': 0x8E, 'STY': 0x8C, 'STZ': 0x9C, 'BIT': 0x2C, 'AND': 0x2D, 'ORA': 0x0D, 'EOR': 0x4D,
       'INC': 0xEE, 'DEC': 0xCE, 'ASL': 0x0E, 'LSR': 0x4E, 'ROL': 0x2E, 'ROR': 0x6E, 'CPX': 0xEC,
       'CPY': 0xCC}
ABSX = {'LDA': 0xBD, 'STA': 0x9D, 'ADC': 0x7D, 'SBC': 0xFD, 'CMP': 0xDD, 'AND': 0x3D, 'ORA': 0x1D,
        'EOR': 0x5D, 'STZ': 0x9E, 'LDY': 0xBC, 'INC': 0xFE, 'DEC': 0xDE, 'ASL': 0x1E, 'ROL': 0x3E}
ABSY = {'LDA': 0xB9, 'STA': 0x99, 'LDX': 0xBE}
LONG = {'LDA': 0xAF, 'STA': 0x8F, 'ADC': 0x6F, 'SBC': 0xEF, 'CMP': 0xCF}
LONGX = {'LDA': 0xBF, 'STA': 0x9F}
BR = {'BRA': 0x80, 'BNE': 0xD0, 'BEQ': 0xF0, 'BCC': 0x90, 'BCS': 0xB0, 'BPL': 0x10, 'BMI': 0x30,
      'BVC': 0x50, 'BVS': 0x70}
JMPS = {'JMP': 0x4C, 'JSR': 0x20, 'JML': 0x5C, 'JSL': 0x22}
LONG_JUMPS = (0x5C, 0x22)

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
            elif mn in ('MVN', 'MVP'):                 # "MVN source,destination": two banks
                src_bank, dst_bank = opd.split(',')
                items.append((pc, 'bytes', ['$%02X' % (0x54 if mn == 'MVN' else 0x44), dst_bank,
                                            src_bank]))
                pc += 3
            elif mn == 'JSR' and opd.startswith('('):  # JSR (table,X)
                if not opd.upper().endswith(',X)'):
                    raise AsmError("mode not supported: " + line)
                items.append((pc, 'abs', 0xFC, opd[1:-3]))
                pc += 3
            elif mn in ACC and opd.upper() == 'A':
                items.append((pc, 'raw', [ACC[mn]]))
                pc += 1
            elif mn in IMM8:
                items.append((pc, 'imm8', IMM8[mn], opd.lstrip('#')))
                if mn in ('REP', 'SEP'):
                    v = _num(opd.lstrip('#'))[0]
                    if v & 0x20:
                        m8 = (mn == 'SEP')
                    if v & 0x10:
                        x8 = (mn == 'SEP')
                pc += 2
            elif mn in JMPS:
                items.append((pc, 'jmp', JMPS[mn], opd))
                pc += 4 if JMPS[mn] in LONG_JUMPS else 3
            elif mn in BR:
                items.append((pc, 'br', BR[mn], opd))
                pc += 2
            elif opd.startswith('#'):
                tab = IMMM if mn in IMMM else IMMX
                if mn not in tab:
                    raise AsmError("immediato non valido per " + mn)
                wide = not (m8 if tab is IMMM else x8)
                items.append((pc, 'imm', tab[mn], opd[1:], wide))
                pc += 3 if wide else 2
            elif opd.upper().endswith(',X'):
                a = opd[:-2]
                if mn in LONGX and _num(a)[1] > 4:
                    items.append((pc, 'long', LONGX[mn], a))
                    pc += 4
                else:
                    items.append((pc, 'abs', ABSX[mn], a))
                    pc += 3
            elif opd.upper().endswith(',Y'):
                items.append((pc, 'abs', ABSY[mn], opd[:-2]))
                pc += 3
            else:
                digits = _num(opd)[1]
                if mn in LONG and digits > 4:
                    items.append((pc, 'long', LONG[mn], opd))
                    pc += 4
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
