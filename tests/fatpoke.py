#!/usr/bin/env python3
"""fatpoke.py - damage a file's cluster chain on a FAT12/FAT16 volume

A test helper for tests/grdos.sh, never part of VFD.

    fatpoke.py DISK OFFSET FIRST-CLUSTER DAMAGE

DISK holds the volume at byte OFFSET; the file's chain starts at
FIRST-CLUSTER.  DAMAGE is one of:

    free    the last cluster's entry is 0 (free)
    one     the last cluster's entry is 1 (reserved)
    rsvd    the last cluster's entry is FFF0h (FF0h on FAT12: reserved)
    bad     the last cluster's entry is FFF7h (bad cluster)
    loop    the last cluster's entry is the first cluster
    cycle   the third cluster's entry is the second cluster
    short   the eleventh cluster's entry ends the chain
    long    the last cluster's entry is a free cluster, which ends it
    copy    in the second FAT only, the first cluster's entry skips ahead

Every damage but copy is made in every copy of the FAT.
"""

import struct
import sys


def main():
    disk, offset, first, damage = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
    with open(disk, "r+b") as f:
        f.seek(offset)
        boot = f.read(512)
        bps, spc, reserved, nfats, roots, total, _media, fatsecs = struct.unpack_from(
            "<HBHBHHBH", boot, 11)
        if total == 0:
            total = struct.unpack_from("<I", boot, 32)[0]
        data = reserved + nfats * fatsecs + roots * 32 // bps
        clusters = (total - data) // spc
        fat12 = clusters < 4085
        f.seek(offset + reserved * bps)
        fats = [bytearray(f.read(fatsecs * bps)) for _ in range(nfats)]

        def get(fat, n):
            if fat12:
                v = struct.unpack_from("<H", fat, n + n // 2)[0]
                v = v >> 4 if n & 1 else v & 0xFFF
                return v | 0xF000 if v >= 0xFF0 else v
            return struct.unpack_from("<H", fat, 2 * n)[0]

        def put(fat, n, v):
            if fat12:
                v &= 0xFFF
                at = n + n // 2
                old = struct.unpack_from("<H", fat, at)[0]
                if n & 1:
                    new = (old & 0x000F) | (v << 4)
                else:
                    new = (old & 0xF000) | v
                struct.pack_into("<H", fat, at, new)
            else:
                struct.pack_into("<H", fat, 2 * n, v)

        chain = [first]
        while get(fats[0], chain[-1]) < 0xFFF8:
            chain.append(get(fats[0], chain[-1]))
        last = chain[-1]
        targets = fats
        if damage == "free":
            edits = [(last, 0)]
        elif damage == "one":
            edits = [(last, 1)]
        elif damage == "rsvd":
            edits = [(last, 0xFFF0)]
        elif damage == "bad":
            edits = [(last, 0xFFF7)]
        elif damage == "loop":
            edits = [(last, first)]
        elif damage == "cycle":
            edits = [(chain[2], chain[1])]
        elif damage == "short":
            edits = [(chain[10], 0xFFFF)]
        elif damage == "long":
            spare = max(n for n in range(2, clusters + 2) if get(fats[0], n) == 0)
            edits = [(last, spare), (spare, 0xFFFF)]
        elif damage == "copy":
            edits = [(first, chain[5])]
            targets = fats[1:2]
        else:
            sys.exit("unknown damage " + damage)
        for fat in targets:
            for n, v in edits:
                put(fat, n, v)
        f.seek(offset + reserved * bps)
        for fat in fats:
            f.write(fat)


main()
