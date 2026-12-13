# Memory

## VFD.COM, measured (M4)

`VFD.COM` stays resident in **5,984 bytes** of conventional memory,
serving up to two drives. GR-DOS's `MEM /PROGRAM` shows `VFD  001760
Program`, and the CI test checks that line against the size VFD
reports. It allocates no EMS, XMS or upper memory, frees its
environment and closes its standard handles before going resident. It
keeps one handle and one SFT entry (`FILES=`) for each mounted image.
`VFD UNLOAD` frees all of it.

| Part | Bytes |
|---|---:|
| PSP (kept by DOS's terminate-and-stay-resident call; it owns the images' handles) | 256 |
| Device header, request pointer, saved stack, INT 2Fh, 21h and 13h vectors, InDOS pointer, busy flags, IO.SYS's driver, read state, request header and entry points for the host driver; the checks' work variables and FAT-sector bitmap; the caller's extended error at a safe point; the pending insertion's full name (128) | 338 |
| Per drive (× 2): 64 extents × 6 | 768 |
| Per drive: the image's full path | 256 |
| Per drive: BPB, host DPB pointer, image handles (and one DOS would not close), flags, pending insertion, reason refused | 96 |
| Per drive: what attaching replaced, for UNLOAD: CDS entry, old DPB, chain link, NUMIO, order | 200 |
| Per drive: its DPB | 80 |
| Code: INT 2Fh (with the insertion call), INT 13h, the INT 21h safe point and insertion, strategy, interrupt (with GET DEVICE PARAMETERS), image read, host read | 1,436 |
| Code: the checks MOUNT and insertion share (SFT, BPB, FAT chain and copies, spot check) | 1,306 |
| The standard formats, as BPBs | 210 |
| Sector buffer (FAT, boot sector, spot check) | 512 |
| Stack (the driver's, and the safe point's: they never run at once) | 512 |
| Jump to the transient part, alignment, rounding to a paragraph | 14 |
| **Total** | **5,984** |

M1's prototype took 2,112 bytes, M2's one-drive VFD 2,160, and M3's
two-drive VFD 3,040. M4 adds 2,944: the checks, moved from the
transient part so that the safe point can run them, the safe point
itself, and a sector buffer. The checks use one 512-byte buffer: the
first FAT is cached there, and the other copies are compared by
checksum, sector by sector, afterwards. UNLOAD's code is in the
transient part.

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
| Insertion: the safe point, and MOUNT's checks moved from the transient part (D4, D12) | 1,800 | measured in M4: 1,306 of checks, about 650 of safe point and insertion, 210 of format table |
| Sector buffer for the checks | 512 | measured |
| Per drive: 64 extents, BPB, flags, name | 2 × 450 | the inserted image only; the rest are not resolved |
| Catalog: 64 × (8.3 name 11, size/format 1) | 768 | `/N:` to change; an insertion needs only the name (M4) |
| Catalog directory path | 80 | |
| Keyboard (INT 9, INT 16h), INT 28h/timer hooks, safety checks | 350 | |
| Chooser: drawing, navigation, mode and cursor state | 1,200 | |
| Screen save under the popup (40 × 20 cells × 2) | 1,600 | smaller with a smaller window; the program can't be asked to redraw, so it must be saved |
| Restore information (CDS, DPB link, NUMIO, vectors) | 2 × 100 + 32 | |
| Stack | 512 | |
| **Total** | **≈ 9.1 KB** | likely 7–10 KB depending on catalog and window size (M4 revised this up from 8.2 KB: the insertion checks cost more than estimated, the catalog less) |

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
