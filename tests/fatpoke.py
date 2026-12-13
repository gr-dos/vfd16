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
    sums    in the second FAT only, two words of the chain's entries in
            one sector are changed: the copies differ, but the sector's
            rotate-and-add checksum (VFD's former comparison) is the same

Every damage but copy and sums is made in every copy of the FAT.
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
        elif damage == "sums":
            collide(fats[1], fat12, chain, get)
            edits = []
        else:
            sys.exit("unknown damage " + damage)
        for fat in targets:
            for n, v in edits:
                put(fat, n, v)
        f.seek(offset + reserved * bps)
        for fat in fats:
            f.write(fat)


def sum0(sector):
    total = 0
    for (w,) in struct.iter_unpack("<H", sector):
        total = (((total << 1) | (total >> 15)) & 0xFFFF)
        total = (total + w) & 0xFFFF
    return total


def collide(fat, fat12, chain, get):
    """Change one aligned word of the chain's entries, and another in the
    same sector so that the sector's sum0 is what it was: the checksum
    can be run backwards (s = rol(s) + w undoes as s = ror(s - w))."""
    before = bytes(fat)
    inchain = set(chain[3:-1])

    def entries(at):
        if fat12:
            return {n for b in (at, at + 1) for n in (b * 2 // 3, (b - 1) * 2 // 3)}
        return {at // 2}

    words = []
    for c in chain[3:]:
        at = c * 2 if not fat12 else c * 3 // 2
        at += at & 1
        if entries(at) <= inchain and at not in words:
            words.append(at)
    for x in words:
        ys = [y for y in words if y // 512 == x // 512 and y >= x + 8]
        if ys:
            y = ys[0]
            break
    else:
        sys.exit("collide: no place found")
    sec = x // 512 * 512
    w = list(struct.unpack_from("<256H", fat, sec))
    target = sum0(before[sec:sec + 512])
    i, j = (x - sec) // 2, (y - sec) // 2
    w[i] ^= 0x0101                      # the first change
    t = 0                               # forward to just before j
    for k in range(j):
        t = (((t << 1) | (t >> 15)) & 0xFFFF) + w[k] & 0xFFFF
    u = target                          # back from the end to j
    for k in range(255, j, -1):
        u = (u - w[k]) & 0xFFFF
        u = ((u >> 1) | (u << 15)) & 0xFFFF
    w[j] = (u - (((t << 1) | (t >> 15)) & 0xFFFF)) & 0xFFFF
    struct.pack_into("<256H", fat, sec, *w)
    assert sum0(bytes(fat[sec:sec + 512])) == target
    assert any(get(before, n) != get(fat, n) for n in chain)


main()
