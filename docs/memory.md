# Memory

## VFD.COM, measured (M7)

`VFD.COM` stays resident in **12,064 bytes** of conventional memory,
serving up to two drives, with the chooser. GR-DOS's `MEM /PROGRAM` shows `VFD  002F20
Program`, and the CI test checks that line against the size VFD
reports. It allocates no EMS, XMS or upper memory, frees its
environment and closes its standard handles before going resident. It
keeps one handle and one SFT entry (`FILES=`) for each mounted image.
`VFD UNLOAD` frees all of it.

| Part | Bytes |
|---|---:|
| PSP (kept by DOS's terminate-and-stay-resident call; it owns the images' handles) | 256 |
| Device header, request pointer, saved stack, INT 2Fh, 21h, 13h, 9, 16h and 15h vectors, InDOS pointer, busy flags, IO.SYS's driver, read state, request header and entry points for the host driver; the checks' work variables; the caller's extended error at a safe point; the pending insertion's full name (128); the count of insertions; up to three handles DOS would not close, kept until it does | 328 |
| Per drive (× 2): 64 extents × 6 | 768 |
| Per drive: the image's full path | 256 |
| Per drive: BPB, host DPB pointer, image handle, flags, pending insertion, reason refused | 96 |
| Per drive: what attaching replaced, for UNLOAD: CDS entry, old DPB, chain link, NUMIO, order | 200 |
| Per drive: its DPB | 80 |
| Code: INT 2Fh (insert, cancel, query), INT 13h, the INT 21h safe point and insertion (with the SHARE check and the handles kept), strategy, interrupt (with GET DEVICE PARAMETERS), image read, host read | 1,656 |
| Code: the hotkey (INT 15h, INT 9), INT 16h, the chooser (drawing, keys, the screen saved and put back, the bounds it checks; M6: the hotkey's modifiers, the keyboard's state kept) | 1,763 |
| Code: the checks MOUNT and insertion share (SFT, BPB, FAT chain and copies, spot check) | 1,198 |
| The standard formats, as BPBs | 210 |
| Sector buffers: the first FAT and the boot sector; the other FATs and the spot check | 1,024 |
| The catalog: 64 images × 12 (name, format); the directory (68); the chooser's state, the path it builds (82), a line, the format names; M6: the hotkey's modifiers, 32 keys typed ahead, the toggles | 1,099 |
| The screen under the chooser (40 × 17 cells × 2) | 1,360 |
| The chooser's stack (interrupts nest on it while it waits for a key) | 512 |
| Stack (the driver's, and the safe point's: M7, the driver nested below the safe point when its AH=0Dh writes a `--rw` drive's dirty buffers, 256 more) | 768 |
| M7, writes: the driver's write path and the check of the host drive's driver before each write; at an insertion, the check for files open to write, DOS's buffers written, the date stamp; the scan of open files (moved from the transient part, 97), the date stamp (58), the open's mode and the read-only check; per drive, two flags; the host request's command, the scan's filter; where the safe point's stack ends, for the driver nested under it | 480 |
| Jump to the transient part, alignment, rounding to a paragraph | 10 |
| **Total** | **12,064** |

M1's prototype took 2,112 bytes, M2's one-drive VFD 2,160, and M3's
two-drive VFD 3,040, M4's 6,576, M5's 10,944, M6's 11,328. M7 adds 736 for writes: 480 of code and state, and 256 of stack (above). M6 added 384: the configurable hotkey and the keyboard state the chooser keeps (32 keys typed ahead, the BIOS's buffer checked before it is touched). M5 added 4,368 for the chooser:
its code, the catalog, the screen it covers and a stack of its own. M4
added 3,536: the checks, moved from the
transient part so that the safe point can run them, the safe point
itself, and two sector buffers. The FAT copies are compared exactly,
entry by entry, for every cluster of the image's chain: the first
FAT's sector is cached in one buffer, the other copy's in the second
(a checksum of each sector, which would have saved that buffer, can
miss a difference, and a FAT copy that differs is what D4 exists to
catch). The spot check compares its two reads of a sector exactly, in
the same two buffers. UNLOAD's code is in the transient part.

**SHARE**, which VFD requires (design.md, D9), takes **6,304 bytes**
(`SHARE  0018A0  Program`) on GR-DOS 0.08 with its default lock table.

The transient part (command parsing, FAT walk, verification, 8 KB of
compare buffers) is freed when the program goes resident.

## Estimate for the MVP

For two drives (A: and B:), a catalog of up to 64 images, writes, and
the text-mode chooser:

| Part | Bytes | Notes |
|---|---:|---|
| PSP | 256 | kept: it owns the images' open handles (design.md, D9) |
| Driver: media check, BPB, read, write, host calls | 900 | M3's 782 with per-unit dispatch, plus write |
| Insertion: the safe point, and MOUNT's checks moved from the transient part (D4, D12) | 1,850 | measured in M4: 1,198 of checks, about 450 of safe point, insertion and SHARE check, 210 of format table |
| Sector buffers for the checks | 1,024 | measured: exact FAT-copy and spot-check compares |
| Per drive: 64 extents, BPB, flags, name | 2 × 450 | the inserted image only; the rest are not resolved |
| Catalog: 64 × (8.3 name 11, format 1) | 768 | measured (M5); an insertion needs only the name (M4) |
| Catalog directory path, the path built from it, the chooser's state, the keys typed ahead it keeps | 331 | measured (M6) |
| Keyboard (INT 15h/INT 9, INT 16h), chooser: drawing, navigation, mode and cursor, the hotkey's modifiers, keeping the keyboard's state | 1,763 | measured (M6) |
| Screen save under the popup (40 × 17 cells × 2) | 1,360 | measured (M5); the program can't be asked to redraw, so it must be saved |
| Restore information (CDS, DPB link, NUMIO, vectors) | 2 × 100 + 44 | |
| Stacks: the driver's and safe point's, and the chooser's | 1,024 | measured (M5): the chooser waits for keys with interrupts nesting on its stack, while the driver may be called |
| **Total** | **≈ 11 KB** | M7 measures 12,064 with writes, M6 11,328 with everything but writes; M4 had revised the estimate from 8.2 KB to 9.6 KB (the checks cost more), and M5 to 11 KB (a stack of the chooser's own, and the saved screen kept whole) |

Outside VFD: **SHARE** is required (D9), and takes 6,304 bytes on
GR-DOS. Each mounted image holds one SFT entry
(`FILES=`). A hybrid INT 13h hook, if "Direct BIOS access" finds it is
needed, would add roughly 500 bytes.

So about 2 KB to show feasibility, and 7 to 10 KB for the MVP. That is
smaller than a typical DOS disk cache, and on a 640 KB nanite it leaves
installers their memory. The big items can be traded away: the catalog
size, the popup size, and the PSP. None of it needs EMS or XMS.

The issue asks for no whole-image buffers in conventional memory, and
the design keeps none. Image data goes straight between the host driver
and DOS's transfer buffer.
