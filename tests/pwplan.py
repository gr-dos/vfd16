#!/usr/bin/env python3
"""pwplan.py - where an image's sectors are on the host, for PWRITE

A test helper for tests/grdos.sh, never part of VFD.

    pwplan.py DISK OFFSET IMAGE MODE [FROM]

DISK holds the volume at byte OFFSET (its first sector the disk's
sector OFFSET / 512, a track's first: 63 sectors a track); IMAGE is a
file on it, by path (RW/W1.IMG).  MODE:

    range   prints "FIRST COUNT": the volume's sectors IMAGE is in, if
            they are one run (else fails)
    one     prints "SECTOR COUNT LBA DONE" for PWRITE: 16 of IMAGE's
            sectors from SECTOR (at least FROM) that are one run on the
            disk, so one request to the host driver, with LBA the disk
            sector of the tenth, the bad one: DONE = 9 are written
    cross   the same for 32 sectors starting in one run and going on in
            the next (two requests), the bad one the fifth of the
            second: DONE takes in the first run's sectors and 4
    host    as one, but SECTOR the volume's sector (for PWRITE on the
            host drive itself)
    read    prints "S1 V1 S2 A V2" for reads that DRVSTUB fails: 16 of
            IMAGE's sectors from S1 (at least FROM) in one run, V1 the
            volume's sector of S1 (where the one request to the host
            starts); 32 from S2 starting in one run and going on, after
            A of them (8 at least left), in the next, V2 the volume's
            sector of S2 + A (where the second request starts)

    pwplan.py apply FILE SECTOR COUNT

writes PWRITE's data for COUNT sectors (sector i filled with the byte
i + 1) into FILE (an image) from SECTOR on: what PWRITE leaves there,
if COUNT of its sectors were written.
"""

import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from xlink import Volume  # noqa: E402

def main():
    if sys.argv[1] == "apply":
        name, first, count = sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
        with open(name, "r+b") as f:
            for i in range(count):
                f.seek((first + i) * 512)
                f.write(bytes([i + 1]) * 512)
        return
    disk, offset, image, mode = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
    start = int(sys.argv[5]) if len(sys.argv) > 5 else 0
    with open(disk, "rb") as f:
        v = Volume(f, offset)
        f.seek(v.entry(image) + 26)
        first = struct.unpack("<H", f.read(2))[0]
        f.seek(v.entry(image) + 28)
        size = struct.unpack("<I", f.read(4))[0]
        secs = [v.datasec + (c - 2) * v.spc + i for c in v.chain(first) for i in range(v.spc)]
        secs = secs[:size // v.bps]
    base = offset // 512
    if mode == "range":
        if secs != list(range(secs[0], secs[0] + len(secs))):
            sys.exit("pwplan.py: not one run")
        print(secs[0], len(secs))
        return
    if mode == "read":
        s1 = next(s for s in range(start, len(secs) - 16)
                  if secs[s + 15] == secs[s] + 15)
        for s2 in range(start, len(secs) - 32):
            w = secs[s2:s2 + 32]
            br = [i for i in range(1, 32) if w[i] != w[i - 1] + 1]
            if len(br) == 1 and br[0] <= 24:
                print(s1, secs[s1], s2, br[0], w[br[0]])
                return
        sys.exit("pwplan.py: no such sectors")
    n = 32 if mode == "cross" else 16
    for s in range(start, len(secs) - n):
        lba = [base + x for x in secs[s:s + n]]
        breaks = [i for i in range(1, n) if lba[i] != lba[i - 1] + 1]
        if mode in ("one", "host") and not breaks:
            bad = 9
        elif mode == "cross" and len(breaks) == 1 and breaks[0] + 5 < n:
            bad = breaks[0] + 4
        else:
            continue
        print(secs[s] if mode == "host" else s, n, lba[bad], bad)
        return
    sys.exit("pwplan.py: no such sectors")


if __name__ == "__main__":
    main()
