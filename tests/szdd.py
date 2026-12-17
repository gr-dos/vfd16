#!/usr/bin/env python3
"""szdd.py - expand a file compressed by Microsoft's COMPRESS (SZDD)

A test helper for tests/otherdos.sh, never part of VFD: MS-DOS 5.00's
setup disks keep most of their files compressed (SHARE.EX_, MEM.EX_,
SYS.CO_), as EXPAND.EXE expands them.

    szdd.py IN OUT

The format: "SZDD" 88h F0h 27h 33h, a mode byte ('A'), the last letter
of the name the file had, its length (32 bits), then LZSS data: a flags
byte for each eight items, bit 0 first, 1 a literal byte, 0 a 12-bit
position and 4-bit length (+3) in a 4096-byte window of spaces whose
first position is 4096 - 16.
"""

import sys


def expand(data):
    if data[:8] != b"SZDD\x88\xf0\x27\x33":
        raise ValueError("not an SZDD file")
    size = int.from_bytes(data[10:14], "little")
    window = bytearray(b" " * 4096)
    pos = 4096 - 16
    out = bytearray()
    i = 14
    while i < len(data) and len(out) < size:
        flags = data[i]
        i += 1
        for bit in range(8):
            if i >= len(data) or len(out) >= size:
                break
            if flags & (1 << bit):
                c = data[i]
                i += 1
                out.append(c)
                window[pos] = c
                pos = (pos + 1) & 4095
            else:
                if i + 1 >= len(data):
                    break
                lo, hi = data[i], data[i + 1]
                i += 2
                at = lo | ((hi & 0xF0) << 4)
                for k in range((hi & 0x0F) + 3):
                    c = window[(at + k) & 4095]
                    out.append(c)
                    window[pos] = c
                    pos = (pos + 1) & 4095
    if len(out) != size:
        raise ValueError("ended at %d of %d bytes" % (len(out), size))
    return bytes(out)


def main():
    src, dst = sys.argv[1:3]
    with open(src, "rb") as f:
        data = expand(f.read())
    with open(dst, "wb") as f:
        f.write(data)


if __name__ == "__main__":
    main()
