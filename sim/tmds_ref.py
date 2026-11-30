#!/usr/bin/env python3
"""tmds_ref.py - a reference for rtl/video/tmds_enc.v: the TMDS code of the DVI 1.0 specification,
written as its flow chart, with lists of bits. It checks itself: each symbol of the picture decodes
to its byte, and the counter is the ones minus the zeros that the lane sent since the blank.
It writes random vectors for tb/tb_tmds.v: one hexadecimal word for each clock with, from the top,
the counter (5 bits), the symbol (10), the picture bit, c1, c0, and the byte (8).

Use: tmds_ref.py <file of vectors> [count]"""
import random, sys

CONTROL = {(0, 0): 0b1101010100, (0, 1): 0b0010101011, (1, 0): 0b0101010100, (1, 1): 0b1010101011}
COUNT = 100000


def bits(value, n=8):
    return [(value >> i) & 1 for i in range(n)]


def number(list_of_bits):
    return sum(b << i for i, b in enumerate(list_of_bits))


def encode(byte, counter):
    """(symbol of 10 bits, new counter) for a byte of the picture."""
    d = bits(byte)
    use_xnor = sum(d) > 4 or (sum(d) == 4 and d[0] == 0)
    q_m = [d[0]]
    for i in range(1, 8):
        joined = q_m[i - 1] ^ d[i]
        q_m.append(1 - joined if use_xnor else joined)
    q_m.append(0 if use_xnor else 1)
    ones, zeros = sum(q_m[:8]), 8 - sum(q_m[:8])
    if counter == 0 or ones == zeros:
        data = q_m[:8] if q_m[8] else [1 - b for b in q_m[:8]]
        out = data + [q_m[8], 1 - q_m[8]]
        counter += (ones - zeros) if q_m[8] else (zeros - ones)
    elif (counter > 0 and ones > zeros) or (counter < 0 and zeros > ones):
        out = [1 - b for b in q_m[:8]] + [q_m[8], 1]
        counter += 2 * q_m[8] + (zeros - ones)
    else:
        out = q_m[:8] + [q_m[8], 0]
        counter += -2 * (1 - q_m[8]) + (ones - zeros)
    return number(out), counter


def decode(symbol):
    """The byte of a symbol of the picture."""
    s = bits(symbol, 10)
    q_m = [1 - b for b in s[:8]] if s[9] else s[:8]
    byte = [q_m[0]]
    for i in range(1, 8):
        joined = q_m[i] ^ q_m[i - 1]
        byte.append(joined if s[8] else 1 - joined)
    return number(byte)


def stream(count, seed=816):
    """(words of the vectors, greatest absolute value of the counter)."""
    r = random.Random(seed)
    words, counter, sent, greatest = [], 0, 0, 0
    left, picture = 0, False
    while len(words) < count:
        if left == 0:
            picture = not picture
            left = r.randint(1, 1500) if picture else r.randint(1, 20)
            # some parts of the picture repeat one byte: the counter goes far then
            repeat = r.randrange(256) if r.random() < 0.3 else None
        left -= 1
        byte = r.randrange(256) if repeat is None or not picture else repeat
        c0, c1 = r.randrange(2), r.randrange(2)
        if picture:
            symbol, counter = encode(byte, counter)
            sent += 2 * bin(symbol).count('1') - 10
            assert decode(symbol) == byte, 'symbol %x of byte %x' % (symbol, byte)
            assert counter == sent, 'counter %d, sent %d' % (counter, sent)
        else:
            symbol, counter, sent = CONTROL[(c1, c0)], 0, 0
        greatest = max(greatest, abs(counter))
        word = counter & 31
        for value, width in ((symbol, 10), (int(picture), 1), (c1, 1), (c0, 1), (byte, 8)):
            word = (word << width) | value
        words.append(word)
    return words, greatest


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit('use: tmds_ref.py <file of vectors> [count]')
    count = int(sys.argv[2]) if len(sys.argv) == 3 else COUNT
    words, greatest = stream(count)
    with open(sys.argv[1], 'w') as f:
        f.write(''.join('%07x\n' % w for w in words))
    print('tmds_ref: %d symbols, counter at most %d from 0' % (len(words), greatest))
    return 0


if __name__ == '__main__':
    sys.exit(main())
