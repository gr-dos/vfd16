# Memory

## VFD.COM, measured (M3)

`VFD.COM` stays resident in **3,040 bytes** of conventional memory,
serving up to two drives. GR-DOS's `MEM /PROGRAM` shows `VFD  000BE0
Program`, and the CI test checks that line against the size VFD
reports. It allocates no EMS, XMS or upper memory, frees its
environment and closes its standard handles before going resident. It
keeps one handle and one SFT entry (`FILES=`) for each mounted image.
`VFD UNLOAD` frees all of it.

| Part | Bytes |
|---|---:|
| PSP (kept by DOS's terminate-and-stay-resident call; it owns the images' handles) | 256 |
| Device header, request pointer, saved stack, INT 2Fh vector, IO.SYS's driver, read state, request header and entry points for the host driver | 80 |
| Per drive (× 2): 64 extents × 6 | 768 |
| Per drive: the image's full path | 256 |
| Per drive: BPB, host DPB pointer, image handle, flags | 88 |
| Per drive: what attaching replaced, for UNLOAD: CDS entry, old DPB, chain link, NUMIO, order | 200 |
| Per drive: its DPB | 80 |
| Code: INT 2Fh, strategy, interrupt (with GET DEVICE PARAMETERS), image read, host read | 782 |
| Driver stack | 512 |
| Jump to the transient part, alignment, rounding to a paragraph | 18 |
| **Total** | **3,040** |

M1's prototype took 2,112 bytes and M2's one-drive VFD 2,160; M3 adds
the second drive (696 bytes a drive) and the generic IOCTL CHKDSK
needs. UNLOAD's code is in the transient part.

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
| Driver: media check, BPB, read, write, host calls | 900 | M3's 773 with per-unit dispatch, plus write |
| Insertion: directory re-check and FAT walk through the host driver (D4, D5) | 400 | code; moved from the transient part |
| Sector buffer for that walk | 512 | a FAT12 entry spanning two sectors is read in two steps |
| Per drive: 64 extents, BPB, flags, name | 2 × 450 | the inserted image only; the rest are not resolved |
| Catalog: 64 × (8.3 name 11, size/format 1, first cluster 2, directory sector 4, index 1, flags 1 = 20) | 1,280 | `/N:` to change; 16 images would be 320 |
| Catalog directory path | 80 | |
| Keyboard (INT 9, INT 16h), INT 28h/timer hooks, safety checks | 350 | |
| Chooser: drawing, navigation, mode and cursor state | 1,200 | |
| Screen save under the popup (40 × 20 cells × 2) | 1,600 | smaller with a smaller window; the program can't be asked to redraw, so it must be saved |
| Restore information (CDS, DPB link, NUMIO, vectors) | 2 × 100 + 32 | |
| Stack | 512 | |
| **Total** | **≈ 8.2 KB** | likely 6–9 KB depending on catalog and window size |

Outside VFD: **SHARE** is required (D9), and takes 6,304 bytes on
GR-DOS. Each mounted image holds one SFT entry
(`FILES=`). A hybrid INT 13h hook, if "Direct BIOS access" finds it is
needed, would add roughly 500 bytes.

So about 2 KB to show feasibility, and 6 to 9 KB for the MVP. That is
smaller than a typical DOS disk cache, and on a 640 KB nanite it leaves
installers their memory. The big items can be traded away: the catalog
size, the popup size, and the PSP. None of it needs EMS or XMS.

The issue asks for no whole-image buffers in conventional memory, and
the design keeps none. Image data goes straight between the host driver
and DOS's transfer buffer.
