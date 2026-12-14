#!/usr/bin/env python3
"""xlink.py - cross-link a file with an image on a FAT12/FAT16 volume

A test helper for tests/grdos.sh, never part of VFD.

    xlink.py DISK OFFSET MODE IMAGE OTHER

DISK holds the volume at byte OFFSET; IMAGE and OTHER are files on it,
by path (RW/XA.IMG).  MODE is one of:

    head    OTHER's directory entry starts at IMAGE's third cluster: the
            two share it and every cluster after it (OTHER's own clusters
            are left lost)
    merge   OTHER's last cluster's entry, in every copy of the FAT, is
            IMAGE's third cluster: OTHER's chain runs on into IMAGE's,
            and OTHER's size takes in two more clusters, IMAGE's

Prints the shared cluster.  Either way IMAGE's own chain and directory
entry are unchanged: only a check of the whole volume can tell.
"""

import struct
import sys


class Volume:
    def __init__(self, f, offset):
        self.f, self.offset = f, offset
        f.seek(offset)
        boot = f.read(512)
        (self.bps, self.spc, self.reserved, self.nfats, self.roots, total,
         _media, self.fatsecs) = struct.unpack_from("<HBHBHHBH", boot, 11)
        if total == 0:
            total = struct.unpack_from("<I", boot, 32)[0]
        self.rootsec = self.reserved + self.nfats * self.fatsecs
        self.datasec = self.rootsec + self.roots * 32 // self.bps
        self.fat12 = (total - self.datasec) // self.spc < 4085
        f.seek(offset + self.reserved * self.bps)
        self.fats = [bytearray(f.read(self.fatsecs * self.bps)) for _ in range(self.nfats)]

    def get(self, n):
        fat = self.fats[0]
        if self.fat12:
            v = struct.unpack_from("<H", fat, n + n // 2)[0]
            v = v >> 4 if n & 1 else v & 0xFFF
            return v | 0xF000 if v >= 0xFF0 else v
        return struct.unpack_from("<H", fat, 2 * n)[0]

    def put(self, n, v):
        for fat in self.fats:
            if self.fat12:
                v &= 0xFFF
                at = n + n // 2
                old = struct.unpack_from("<H", fat, at)[0]
                new = (old & 0x000F) | (v << 4) if n & 1 else (old & 0xF000) | v
                struct.pack_into("<H", fat, at, new)
            else:
                struct.pack_into("<H", fat, 2 * n, v)

    def chain(self, first):
        out = []
        while 2 <= first < 0xFFF0:
            out.append(first)
            first = self.get(first)
        return out

    def sector(self, n):
        return self.offset + n * self.bps

    def dir_sectors(self, first):
        if first == 0:
            return [self.rootsec + i for i in range(self.roots * 32 // self.bps)]
        return [self.datasec + (c - 2) * self.spc + i
                for c in self.chain(first) for i in range(self.spc)]

    def entry(self, path):
        """the byte offset of PATH's directory entry"""
        parts = path.upper().split("/")
        first = 0
        for k, part in enumerate(parts):
            name, _, ext = part.partition(".")
            want = name.ljust(8).encode() + ext.ljust(3).encode()
            for sec in self.dir_sectors(first):
                self.f.seek(self.sector(sec))
                data = self.f.read(self.bps)
                for i in range(0, self.bps, 32):
                    if data[i:i + 11] == want:
                        at = self.sector(sec) + i
                        first = struct.unpack_from("<H", data, i + 26)[0]
                        break
                else:
                    continue
                break
            else:
                sys.exit("xlink.py: no " + path)
        return at

    def write_fats(self):
        for i, fat in enumerate(self.fats):
            self.f.seek(self.sector(self.reserved + i * self.fatsecs))
            self.f.write(fat)


def main():
    disk, offset, mode, image, other = sys.argv[1], int(sys.argv[2]), *sys.argv[3:6]
    with open(disk, "r+b") as f:
        v = Volume(f, offset)
        f.seek(v.entry(image) + 26)
        ichain = v.chain(struct.unpack("<H", f.read(2))[0])
        shared = ichain[2]
        at = v.entry(other)
        f.seek(at + 26)
        ochain = v.chain(struct.unpack("<H", f.read(2))[0])
        if mode == "head":
            f.seek(at + 26)
            f.write(struct.pack("<H", shared))
        elif mode == "merge":
            v.put(ochain[-1], shared)
            v.write_fats()
            f.seek(at + 28)
            f.write(struct.pack("<I", (len(ochain) + 2) * v.spc * v.bps))
        else:
            sys.exit("xlink.py: MODE is head or merge")
    print(shared)


if __name__ == "__main__":
    main()
