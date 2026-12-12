# vfd16 design decision record (M1)

Status: **proposed** at the end of M1, for review before M2 commits to
the production architecture. Everything marked *verified* was shown by
`VFD.COM` on GR-DOS (MS-DOS 4.00) in QEMU with no floppy hardware
(`make test`). The rest is analysis, with the milestone that will
verify it.

## Summary of decisions

| # | Decision | Basis |
|---|---|---|
| D1 | A **resident program installed from the command line** that contains its own **block device driver**, and wires that driver into DOS by building a DPB and editing the CDS and the DPB chain. It is not a CONFIG.SYS `DEVICE=` driver, an INT 13h emulation or a redirector. | Verified |
| D2 | **Actual A:/B:** by replacing a *phantom* floppy drive (A:/B: on IO.SYS's driver with no such drive in the BIOS), automatically. A letter with no drive is added. Replacing any other drive (a real floppy) only with an explicit option, which is not in the prototype. | Verified for phantom A:, phantom B:, new D: |
| D3 | **Backing file read through the host drive's own block device driver**, using sector extents computed at the prompt. No INT 21h, INT 25h/26h or INT 13h from inside a DOS request. | Verified (read) |
| D4 | Extents are **validated** before use. At MOUNT the whole image is read through DOS and through the extents and compared. At each later insertion (chooser) the directory entry and the FAT chain are re-checked through the host driver. | Verified at MOUNT; re-check is M4 |
| D5 | **The chooser does no disk I/O.** It only records the image chosen. The switch happens at DOS's next media check, inside a DOS-serialized driver call, where using the host driver is known to be safe. | Analysis (M4 to M6) |
| D6 | **Media change** by answering "changed" to the next media check and returning the new image's BPB. Different geometries work. | Verified (1.44M, 360K, 720K) |
| D7 | **Writes** (M7): fixed-size, in-place sector writes to the validated extents through the host driver, synchronous, with no allocation. A swap is refused while DOS has dirty buffers for the drive. | Analysis |
| D8 | Minimum: **8088/8086, DOS 3.10+** (CDS, INT 2Fh AX=12xxh, TRUENAME). DOS 2.x is out of scope. | Prototype needs 3.10; tested on 4.00 only |

## Context and constraints

From issue #1, the parts that drive the architecture:

- Run an unmodified multi-disk text-mode installer, and change the
  "inserted" image from a resident chooser **without leaving the
  foreground program**. Silpheed's installer needs **writable** media.
- Prefer **actual A:/B:**, especially on floppy-less nanite, where DOS
  may already show a non-working A:.
- Images stay on the fixed disk or CF, with no whole-image buffers. No
  EMS/XMS, 386 or floppy hardware required. 8088 and DOS 2.0+ "where
  feasible".
- **No unsafe DOS re-entrancy**: no DOS calls from the keyboard
  interrupt or from inside nested disk requests. Never use stale
  extents. Never corrupt the host filesystem.

## Architectures compared

### A. CONFIG.SYS block device driver (`DEVICE=VFD.SYS`)

DOS gives a `DEVICE=` block driver the **next free letters** (C:, D:,
...), never A:. Getting A: needs the same CDS/DPB surgery as D1. Init
runs before DOS can safely open files (DOS 2 to 4 allow only a few INT
21h functions during driver init), so the image can't be found then. It
also can't be installed or reconfigured without a reboot. It does have
one advantage: it is present for the whole session, CONFIG.SYS
included. **Rejected as the primary form.** It may come back later as a
thin `.SYS` loader for the same resident code.

### B. INT 13h interception before DOS starts

Make the BIOS appear to have a floppy drive 0 (equipment word, INT 13h
AH=08h/15h/16h with a change line), served from image sectors, so
IO.SYS builds a genuine A:. The benefit is that **direct BIOS callers**
(copy-protected installers, DISKCOPY, FORMAT) see the disk too. The
costs:

- it must run before DOS, from a boot-sector or ROM hook, with no
  filesystem, so the image's sectors must be located with nothing but
  BIOS calls and a configuration recorded in advance (a stale-extent
  hazard);
- a directory-based chooser has no DOS to enumerate with;
- IO.SYS keeps its own BDS geometry and change-line state, which must
  be fooled consistently;
- it is BIOS-specific, and a hook alone does not make a DOS drive: IO.SYS
  must find the drive at its init.

**Rejected for the MVP.** A *hybrid*, an INT 13h hook on the virtual
drive's unit added to D1 for direct BIOS callers, stays open in case an
M8 installer is found to use INT 13h directly. Listed under open
questions.

### C. Network redirector (INT 2Fh AH=11h)

Gives a drive letter at the file level. VFD would have to implement the
whole FAT filesystem on top of the image itself (open, read, write,
find, directory updates), with redirector semantics that differ between
DOS versions. The drive also looks like a network drive: no INT 25h/26h,
and some installers check. **Rejected**: far more code, and a worse fit
for "a floppy".

### D. Resident block driver wired in at the prompt (chosen, D1)

`VFD MOUNT` (an ordinary program) builds a DPB from the image's BPB
(INT 21h AH=53h), puts it in DOS's DPB chain, points the drive's CDS
entry at it, hooks INT 2Fh for its own installation check, and
terminates and stays resident. DOS then calls VFD's strategy and
interrupt routines like any block driver: media check, build BPB,
read, write. This is SHSUFDRV's approach to drive letters (see
[license-audit.md](license-audit.md)), extended to replace phantom
drives. It has none of SHSUFDRV's DOS-within-DOS file access.

What has to be set up, *verified* on MS-DOS 4.00:

1. **CDS entry**: `X:\`, flags `in use`, `curdir_devptr` = our DPB,
   `curdir_ID` = FFFFh, `curdir_end` = 2. The entry is 51h bytes on DOS
   3.x and 58h on 4.0+.
2. **DPB in the chain.** DOS looks drives up *by number* in the DPB
   chain, not only through the CDS: FindNext rebuilds a CDS with
   `InitCDS`, which calls `FIND_DPB` (`DOS/ISEARCH.ASM`,
   `DOS/MACRO.ASM`). With the CDS alone, FindFirst worked and **FindNext
   read the phantom drive**. DIR listed one file, or failed with
   "General failure reading drive A". So VFD's DPB **replaces** the
   phantom's DPB in the chain, or is appended for a new letter.
3. **NUMIO** (list of lists +20h, the number of block drives):
   `InitCDS` treats drives at or above it as free. It is raised to cover
   a new letter. *Verified with D:.*
4. `dpb_first_access` = FFh, so DOS's first access does a media check
   and build BPB and rebuilds the DPB itself (`$SETDPB`).
5. The device header has attribute 2000h (block device; the driver
   supplies the media byte, so BUILD BPB gets no FAT read). It is not in
   the device chain, because DOS reaches block drivers through DPBs.

Everything replaced (the CDS entry, the old DPB and the link to it,
NUMIO) is kept in the resident part for an unload to put back. Unload is
M3 work.

## Drive assignment (A:/B:)

*Verified* on GR-DOS 0.08 under QEMU/SeaBIOS with no floppy drives
(INT 11h = 4226h, bit 0 clear; INT 13h AH=08h/15h for drive 0 fail):

- IO.SYS still creates A: and B:, on its own driver (units 0 and 1),
  and **marks them in use**. Any access fails with "General failure
  reading drive A". The MS-DOS 4.00 source intends to blank these CDS
  entries on a floppy-less machine (`SYSINIT1.ASM`, `Fake_Floppy_Drv`,
  for "Invalid drive specification"), but on this boot they are in use.
  Why is not established (open question Q1). VFD handles both cases.
- **Phantom rule** (`phantom` in `vfd.asm`): the drive is A: or B:; DOS
  has a DPB for it whose unit equals the drive number and whose driver
  is IO.SYS's (the same driver as the first DPB's); and the BIOS
  equipment word reports fewer floppy drives than that number. Such a
  drive is replaced without asking. This covers phantom A: with no
  floppy, and phantom B: (the single-drive alias) beside a real A:. The
  latter is how "B: alongside physical A:" works.
- A letter with no CDS in use and no DPB is added (D: was *verified*).
  It must be below LASTDRIVE.
- **Anything else DOS uses is refused**: real floppies, hard disks,
  SUBST/JOIN, network. Replacing a real drive needs an explicit option
  and a restore path (M3).
- **Direct BIOS callers** of a replaced A: still reach the BIOS (no
  drive) unless the hybrid INT 13h hook is added. **No accidental
  changes to unrelated drives**: only the one CDS entry, one chain link
  and NUMIO change. The test checks C: with `fsck.fat` and checks the
  images' cluster maps.

## Backing-file access

### Options

| Option | Verdict |
|---|---|
| DOS within DOS: swap the SDA and call INT 21h read/write from the driver (SHSUFDRV) | **Rejected.** It depends on the DOS version, is unsafe whenever DOS is inside a critical section, and needs special cases (DR-DOS). Its author reports host corruption with writes. Not usable from keyboard context at all. |
| INT 25h/26h from the driver | **Rejected.** It re-enters the DOS kernel while DOS is servicing the request that called us. |
| INT 13h directly | **Rejected as primary.** It duplicates IO.SYS's partition, CHS/LBA and DMA handling, misses hosts served by a DOS driver rather than the BIOS, and conflicts with disk managers. |
| **Call the host drive's block device driver** with VFD's own request header | **Chosen.** It is the same path DOS uses. IO.SYS handles CHS/LBA, DMA boundaries and 32-bit sectors (DOS 4 "huge" requests are used when the host sets attribute bit 1). It works for any local FAT block device. *Verified*: every sector DOS read from A:, and the whole-image check at MOUNT, went this way. |

**Why it is safe.** DOS calls block drivers one at a time and never
re-entrantly. VFD's driver is entered only from DOS (strategy and
interrupt), and while VFD is serving a request DOS is not inside the
host driver. VFD switches to its own 512-byte stack before calling it.
The keyboard path never calls it (D5).

### Locating the image (extents)

At `VFD MOUNT`, running at the prompt where DOS calls are safe:

1. `TRUENAME` the path. Flush DOS's dirty buffers (INT 21h AH=0Dh) so
   the FAT and directory on disk are current.
2. Open the image. Find its SFT entry (INT 2Fh AX=1220h, then 1216h).
   Refuse devices and network files. Take the host drive, its DPB, the
   first cluster and the size from the SFT.
3. Check the size against the standard formats (160K to 2.88M). Use
   the boot sector's BPB if it matches the size, else the standard BPB
   for the size.
4. Follow the cluster chain in the host's FAT (FAT12 or FAT16, read
   through the host driver), merging contiguous clusters into extents of
   (host sector, count). Refuse a broken chain, a chain shorter than the
   size, or more than 64 extents (*verified*: a 720K image in 7 extents
   works).
5. **Verify**: read the whole image through DOS and through the
   extents, and compare. Mount nothing if they differ.

**Filesystem constraints** (documented, and checked where possible): a
local FAT12/FAT16 host with 512-byte sectors, through a DOS block
driver. The image is not to be moved, resized, defragmented or written
through DOS on the host while it is mounted. Images are fixed-size and
never extended. A compressed host (DoubleSpace, Stacker) is in
principle served correctly because its driver presents logical
sectors; this is untested.

### Directory catalog (chooser, M5)

`VFD MOUNT A: C:\IMAGES\KQ4` (directory form) **pre-scans the directory
at the prompt** with FindFirst/FindNext, which the issue accepts if
documented. It keeps, per eligible image: the 8.3 name, size or format,
first cluster, and the directory entry's location (sector and index).
Extents are not kept for every image (see memory.md). A `VFD REFRESH`
(or a re-mount) rescans. Images added on the host afterwards do not
appear until then.

When an image is chosen (D5), at the next media check the driver, in
DOS-serialized context:

1. re-reads the image's directory entry through the host driver, and
   checks that the name, size and first cluster are as cataloged;
2. walks its FAT chain through the host driver, rebuilding the extents
   (the same code as MOUNT);
3. on any mismatch, leaves the drive **empty** (not ready) and records
   the reason for the chooser or STATUS to show, rather than serving
   stale extents.

The remaining hazard is DOS holding a newer FAT or directory sector in
a dirty buffer, if the host was written through DOS since the last
flush. That violates the constraint above, and the M4 tests try it.

## Media change

*Verified*:

- MOUNT of another image (or EJECT) sets `changed`. The next media check
  answers "changed" (FFh). MS-DOS 4 frees the drive's clean buffers,
  calls BUILD BPB and rebuilds the DPB from the new BPB (`DOS/FAT.ASM`).
  1.44M → 360K → 720K → 1.44M all listed and copied correctly, with no
  stale FAT or directory data.
- With no image, media check says "changed" and BUILD BPB and READ
  return "not ready".
- **Dirty buffers**: if DOS holds dirty buffers for the drive when told
  "changed", MS-DOS 4 raises *invalid disk change* (`Disk_Chng_Err`).
  Read-only media do not normally get dirty buffers. After a refused
  write (create, with INT 24h answered Fail), DOS reported error 5, the
  drive stayed usable, and a following image change worked. In that
  test the program and VFD MOUNT had both called INT 21h AH=0Dh, which
  flushes, ignoring errors, and so drops the unwritable buffer.

The protocol from M4 on:

- A swap takes effect only between requests, at a media check. A
  multi-sector request is never split across images.
- **Open handles**: DOS does not track them across a media change. A
  file left open on the old disk reads the new disk's clusters, as with
  a real floppy. Installers close their files before asking for the
  next disk. VFD will not pretend otherwise. Option for M4: set device
  attribute bit 11 and return the volume label from media check, so DOS
  3+ can say "invalid disk change, insert volume X" for open files.
- **Failed insertion** (missing, replaced or invalid image) leaves the
  drive empty, never half-switched.
- **Read errors** from the host driver are passed up with the host's
  error code, so DOS's critical error handler shows them for the virtual
  drive.

## Writable media (M7)

Not enabled in M1. The design to verify in M7:

- `--rw` mounts only. Refuse if the image file is read-only. Otherwise
  the drive reports write protect (*verified*).
- **Writes**: WRITE (8) and WRITE+VERIFY (9) map image sectors to the
  validated extents and call the host driver's WRITE. Synchronous: the
  request completes when the host driver returns. Never allocate or
  extend, and never write outside the extents. Bounds are checked per
  request, as for reads.
- **Host coherence**: DOS's buffers for the *host* drive may hold
  sectors of the image file only if the image was accessed through DOS
  on the host, which is unsupported while mounted. MOUNT flushes first.
  Write-behind caches below the host driver (SMARTDRV and the like) see
  VFD's writes like any other. Flush them at swap, eject and unload
  where they have an interface for it.
- **The virtual drive's dirty buffers** at swap time: the chooser
  **refuses** (or defers with a message) to switch a writable drive
  while DOS has dirty buffers for it, since switching would raise
  invalid disk change or put the old disk's data on the new one. M7 must
  decide how to detect this without calling DOS (inspecting DOS's buffer
  list is version-specific). The fallback is to require the program to
  be at a prompt or idle (InDOS = 0), then flush at the next safe point.
- **Durability**: a write is on the host when the host driver returns
  (modulo the host's own caches). No power-loss atomicity is claimed. A
  torn multi-sector write can leave the image like a floppy pulled
  mid-write. Use working copies of valuable images.
- **Partial writes, media failures**: return the host's error with the
  count done. Further writes are not retried automatically.

## Chooser and hotkey (M5, M6)

- INT 9 hook: on the configured make code with modifiers, consume it and
  set *pending*. Nothing else happens in IRQ context. All other keys pass
  through.
- The chooser opens at a safe point: from the INT 16h hook when the
  foreground polls the keyboard (as an installer waiting for "insert
  disk 2" does), or from INT 28h or the timer when InDOS = 0. Never
  while VFD's driver or INT 13h is busy (tracked with busy flags). It
  reads keys through the original INT 16h.
- Text modes only: check the mode in the BIOS data area. In graphics
  modes, decline harmlessly (perhaps a beep) without touching video
  memory.
- It saves and restores the popup's screen area, the cursor shape and
  position, the active page and the keyboard flags. It uses the
  resident catalog only and does no disk I/O (D5).
- **Default hotkey**: Ctrl+Alt+F12 needs a 101/102-key keyboard, and an
  83-key XT keyboard has no F11/F12. Recommendation for M6: default to
  Ctrl+Alt+F12 when the BIOS reports an enhanced keyboard (BDA 0496h
  bit 4), and to Ctrl+Alt+F10 otherwise, with the key and modifiers
  configurable. M6 decides after testing on XT and V20 hardware.

## Minimum CPU and DOS

- CPU: 8086/8088. `cpu 8086` in NASM rejects anything newer. Nothing
  needs EMS, XMS or a 386.
- DOS: **3.10+**. It needs the CDS (DOS 3.0's list of lists differs), the
  SFT lookup through INT 2Fh AX=1220h/1216h, and TRUENAME (AH=60h). The
  DPB and CDS layouts differ between 3.x and 4.0+, and the code handles
  both (`cdssize`, `drvoff`). DOS 2.x has no CDS, so drive letters would
  need a different mechanism. Out of scope unless asked for.
- Tested on MS-DOS 4.00 (GR-DOS) only. MS-DOS 3.30 and 5.00 are in the
  test plan "as feasible": they are not freely redistributable, so CI
  cannot fetch them.

## Blockers and risks

No blocker was found for the MVP architecture. The risks, each with the
milestone that settles it:

| Risk | Milestone |
|---|---|
| The DOS 3.3/5.0 layouts (DPB, CDS, list of lists) are untested. | M2/M3: run the GR-DOS test steps on those DOSes outside CI. |
| How to detect DOS's dirty buffers for the virtual drive without calling DOS, for writable swaps. | M7 |
| Installers that use INT 13h directly on A: (copy protection, Silpheed?) would need the hybrid INT 13h hook. | M8 investigation, early |
| Nanite's BIOS and DOS: is A: a phantom by the rule above (equipment word, IO.SYS unit)? | M3, on hardware |
| Q1: why GR-DOS marks the floppy-less A: in use when MS-DOS 4.00's source intends to blank it. VFD handles both; matters only for documentation. | M3 |
| The 64-extent cap per image, against real fragmentation on CF. | M2: measure; the error says to copy the image |

## Open questions

- Q1: the CDS state of floppy-less A:/B: on GR-DOS (above).
- Q2: does anything (MEM, CHKDSK, FORMAT, DISKCOPY) need the device
  header in the device chain? Adding it is cheap; decide in M3.
- Q3: should MOUNT keep the image open, for SHARE-based protection
  against host-side writes, at the cost of a file handle per drive? M2.
