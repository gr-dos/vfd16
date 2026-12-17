# vfd16 design decision record

Status: **accepted** at the end of M1 (PR #2, with D9 to D11,
"Protecting the image for the life of the mount", "Host coherence" and
"Direct BIOS access" added in its review), and **implemented through
M6**: safe read-only access, with the image protected for the life of
the mount, on up to two drives, A: and B: included, an unload that
leaves DOS as it was, disk changes from inside a running program, made
at a safe point (D5, D12), and the directory catalog and text-mode
chooser that make them, opened by one configurable hotkey, with the
program's screen, cursor, page and keyboard state kept. Everything marked *verified* was shown on GR-DOS (MS-DOS
4.00) by `make test`, in QEMU with no floppy hardware unless stated,
by `VFD.COM` or by the test helpers and VFDTRACE where stated; "on an
8086" means the same disk booted in DOSBox-X with `cputype=8086`. The
rest is analysis, with the milestone that will verify it.

## Summary of decisions

| # | Decision | Basis |
|---|---|---|
| D1 | A **resident program installed from the command line** that contains its own **block device driver**, and wires that driver into DOS by building a DPB and editing the CDS and the DPB chain. It is not a CONFIG.SYS `DEVICE=` driver, an INT 13h emulation or a redirector. | Verified |
| D2 | **Actual A:/B:** by replacing a *phantom* floppy drive (A:/B: on IO.SYS's driver with no such drive in the BIOS), automatically. A letter with no drive is added. A real floppy drive only with `--replace`, and not while a file is open on it; anything else never. Two drives at once. `UNLOAD` puts back exactly what was changed. | Verified (M3): phantom A: and B: together, phantom B: beside a real A:, real A: and B: with `--replace`, new D: and E:, F: past LASTDRIVE refused; UNLOAD byte-identical |
| D3 | **Backing file read through the host drive's own block device driver**, using sector extents computed at the prompt. No INT 21h, INT 25h/26h or INT 13h from inside a DOS request. | Verified (read) |
| D4 | Extents are **validated** before use. At MOUNT the whole image is read through DOS and through the extents and compared. At each later insertion (INSERT, the chooser) the image is opened afresh and every MOUNT check is made again, through DOS and the host driver, with a spot check of each extent instead of the whole compare. | Verified (M4) |
| D5 | **The chooser does no disk I/O.** It only records the image chosen (INT 2Fh AH=D6h AL=1, safe from an interrupt). The image goes in at the next safe point (D12); DOS sees "changed" at its next media check. No request is ever split across images. | Verified (M4, with INSERT and MIDSWAP; M5, with the chooser, typed at through QEMU's keyboard) |
| D6 | **Media change** by answering "changed" to the next media check and returning the new image's BPB. Different geometries work. | Verified (M4: all eight standard formats, 160K to 2.88M, three times over) |
| D7 | **Writes** (M7, `--rw`): fixed-size, in-place sector writes to the validated extents through the host driver, synchronous, with no allocation. Before a writable drive's image comes out, DOS's buffers are written to it (INT 21h AH=0Dh, where DOS may be called); else it stays in. Files open on it to write stop it unless the user says yes to that change (the chooser and MOUNT, INSERT and EJECT ask; `--force`): a floppy's change would go on, and an installer may depend on it (M8: Silpheed's holds one open while it asks for disk 2), but a write through such a file after the change would go to the next disk; VFD says when a change was made with them open. A written image's date and time are set when it comes out. | Verified (M7, M8): DOS file writes and INT 26h, persistence across swap, EJECT, MOUNT and reboot, changes with a file open to write (asked, refused, said yes to) and with DOS's buffers dirty, host write failures; Silpheed's install |
| D8 | Minimum: **8088/8086, DOS 3.10+** (CDS, INT 2Fh AX=12xxh, TRUENAME). DOS 2.x is out of scope. | Needs 3.10; tested on 4.00 only; verified on an 8086 |
| D9 | **The image stays open, owned by VFD, for the whole mount**, in a sharing mode that denies writing (read-only mounts) or all access (writable mounts), **with SHARE required and probed**. Without enforced sharing, MOUNT is refused; there is no override. | Verified (M2, read-only): with VFD holding an image, delete, FCB delete, rename, truncate, open for writing, attribute changes and COPY's open are refused; without SHARE, MOUNT is refused |
| D10 | **The BPB is checked, never repaired.** A boot-sector BPB is used only if it is self-consistent and matches the image's size. A standard BPB is synthesized only for a DOS 1 disk (160K to 360K, no BPB, FAT starting with the format's media byte). Anything else is refused. | Verified |
| D12 | **The safe point is the entry of an INT 21h call made while DOS is idle**: InDOS and the critical error flag 0, VFD's driver and INT 13h not busy, no VFD command running, no insertion already going in. There the resident copy may call DOS, as a TSR at the prompt: it opens and holds the image (D9) and checks it. Nothing is done from a keyboard interrupt or inside a disk request. The caller's flags, registers, PSP, extended error and INT 23h/24h are kept. | Verified (M4): each condition, made to hold with an insertion pending, defers it with no file opened or sector read, and it goes in exactly once when none holds; the caller's state is kept around a good insertion and a refused one (VFDX). Assumed, not shown: that these conditions are *enough* on every DOS (that no other DOS-internal state, such as a network redirector or a DOS 5+ UMB link, makes the entry of an idle INT 21h call unsafe), and the safety of AH=0Bh, 30h and the others GR-DOS's programs make there; a busy DOS that never makes an idle INT 21h call never gets the image. M5 found no need for an INT 28h safe point: a program waiting for a disk makes a DOS call as soon as it goes on (to read it), and at the prompt the image goes in at the first DOS call of the next command |
| D11 | **Writable mounts only on explicitly supported configurations** (S1 to S6 under "Host coherence": a tested DOS version, the host served by IO.SYS's own driver with nothing at or above it but DOS, D9's deny-all handle with SHARE enforced, the host buffers invalidated after the image's checks, the image's clusters its own), each with a justified guarantee and an M7 test; refused everywhere else. Nothing writes to the user's image to test coherence, and no coherence test authorizes a mount. Host integrity is a release blocker for `--rw`. | Analysis and source; verified in M7 on GR-DOS (S1 to S6 below) |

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
installer is found to use INT 13h directly. Finding that out is M2 work
(see "Direct BIOS access").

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
NUMIO) is kept in the resident part, per drive, for `UNLOAD` to put
back (below).

**Two drives** (M3). The device has two units, and the resident part a
*slot* for each: the mount state (extents, BPB, image handle, path),
what attaching changed, and the drive's DPB, whose `dpb_UNIT` is the
slot's number. The first MOUNT installs VFD with slot 0. A MOUNT on
another letter, with VFD resident, attaches that drive from the new
process: it builds the slot (DPB through INT 21h AH=53h, the saved CDS
entry, the chain position) in its own copy, opens the image in the
resident PSP, copies the slot into the resident copy and links it, all
with interrupts off. A MOUNT on a letter VFD serves changes only the
mount state, as in M2. 696 bytes a drive (memory.md).

**Generic IOCTL** (Q2). CHKDSK asks for the device parameters (INT 21h
AX=440Dh, 0860h), and without them accepts a disk only if its boot
sector says it is a RAM disk (`CHKINIT.ASM`, Check_Target_Drive), so it
said "Invalid media type". The driver answers GET DEVICE PARAMETERS
with the image's BPB, its size's device type and cylinders, and the
logical drive map calls (one letter a unit); every other generic IOCTL
(format, write track, set parameters) is refused as unknown. *Verified*:
CHKDSK A: reports the 1.44M image without errors. The device header
stays out of the device chain: nothing tested needs it there (MEM lists
VFD as a program; CHKDSK and DIR go through the DPB).

## Drive assignment (A:/B:)

*Verified* on GR-DOS 0.08 under QEMU/SeaBIOS with no floppy drives
(INT 11h = 4226h, bit 0 clear; INT 13h AH=08h/15h for drive 0 fail):

- IO.SYS still creates A: and B:, on its own driver (units 0 and 1),
  and **marks them in use**. Any access fails with "General failure
  reading drive A". The MS-DOS 4.00 source intends to blank these CDS
  entries on a floppy-less machine (`SYSINIT1.ASM`, `Fake_Floppy_Drv`,
  for "Invalid drive specification"), but sets that flag only on a
  BIOS without INT 15h AH=C0h (system configuration): GOINIT jumps past
  the INT 11h test when C0h answers, as SeaBIOS's does. So an AT-class
  BIOS gets A: and B: in use, and an old PC/XT BIOS blank ones (Q1,
  resolved from the source). VFD handles both: a blank CDS entry with a
  phantom DPB is free to take.
- **Phantom rule** (`phantom` in `vfd.asm`): the drive is A: or B:; DOS
  has a DPB for it whose unit equals the drive number and whose driver
  is IO.SYS's (the same driver as the first DPB's); and the BIOS
  equipment word reports fewer floppy drives than that number. Such a
  drive is replaced without asking. This covers phantom A: with no
  floppy, and phantom B: (the single-drive alias) beside a real A:. The
  latter is how "B: alongside physical A:" works.
- A letter with no CDS in use and no DPB is added (D: was *verified*).
  It must be below LASTDRIVE.
- **A real floppy only with `--replace`** (M3): A: or B: on IO.SYS's
  driver, IO.SYS's unit of the same number, the BIOS having it. Any
  drive replaced, phantom or real, is refused while a file is open on
  it (a phantom B: beside one real A: is the real drive's alias, and a
  file can be open through it; *verified*) (an SFT entry in use on its DPB, `FILES=`
  table walked from the list of lists). *Verified* with one and with two
  QEMU floppy drives: refused without the option, taken with it, and
  after UNLOAD the drive reads its own disk again.
- **Anything else DOS uses is refused**, `--replace` or not: hard disks,
  SUBST, JOIN (CDS flags), network. For these rules IO.SYS's driver is
  the first DPB's when VFD is installed, kept in the resident part,
  since VFD's own DPB may be first later. (`--rw`'s S2 finds it in the
  device chain instead, which no DPB can change: "Host coherence".)

**UNLOAD** (M3) checks everything it can before it changes anything. It checks first, for each drive in
the reverse of the order attached: its CDS entry and the chain link
still point at VFD's DPB, NUMIO is what VFD left (replaying the
attaches backwards), no file is open on it, and it is not the current
drive; and INT 2Fh, 21h and 13h are still VFD's, and its memory block (the MCB
before its PSP) is intact and its own. Any of these refuses with nothing
changed. Then INT 21h AH=0Dh, which on MS-DOS 4.00 flushes **and
invalidates every buffer** (`MISC.ASM` $DISK_RESET, `BUF.ASM`
FLUSHBUF), so DOS keeps no sector of a VFD drive under a letter that is
about to be a real floppy again (a floppy with a change line that says
"not changed" would otherwise be served the image's sectors). The
drives are ejected and their images closed, one by one: **if DOS fails
a close**, that image goes back in its drive, still open, and UNLOAD
stops with VFD installed and DOS's tables untouched ("cannot close the
image, so it stays in A:"); a drive ejected before it stays empty, so
UNLOAD can simply be run again. EJECT does the same. Then, latest attached
first, with interrupts off: the chain link (and a replaced DPB's next
pointer, for DPBs added later), the CDS entry and NUMIO are put back,
and a replaced DPB's `dpb_first_access` set to FFh so that DOS checks
its media again; INT 2Fh, 21h and 13h are put back and the memory freed. What can go
wrong after DOS's drives are back can't be undone, so it is reported,
with status 2, after "VFD unloaded": a critical error ignored while
closing an image ("but a disk error was ignored closing an image"), and
DOS refusing to free the memory ("but DOS did not free its memory: it
is lost until DOS restarts"). A MOUNT that changes an image likewise
reports an old image that will not close. *Verified* with
`tests/fault.asm` failing a close, raising a critical error in one, and
failing the free: VFD stays installed with its tables, or reports the
failure, and the dumps match. *Verified*:
`tests/dosdump.asm` dumps (NUMIO, LASTDRIVE, INT 2Fh, the CDS, the DPB
chain) are byte-identical before VFD and after UNLOAD, for phantoms,
real floppies and added letters; `tests/bufs.asm` finds DOS's buffers
tagged A: (the image) before UNLOAD and none after. With the disk
reset taken out, 3 are left and the test fails. (QEMU's floppy did not
then show stale data: IO.SYS reported the media changed. The reset is
for the drive that would not.)
- **Direct BIOS callers** of a replaced A: still reach the BIOS (no
  drive) unless the hybrid INT 13h hook is added. *Verified*: with A:
  mounted and no floppy hardware, a direct INT 13h read of drive 0
  fails, while INT 25h on A: reaches VFD (`tests/bios13.asm`). **No accidental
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
host driver. VFD switches to its own stack before calling it (below).
The keyboard path never calls it (D5).

**VFD's stacks** (M7 review). VFD runs on three stacks of its own,
each used by one thing only, so none depends on what DOS or a hook
keeps on another: the **driver's** (768 bytes: IO.SYS's driver, INT 13h
and whatever hooks it, and hardware interrupts run on it), the **safe
point's** (512: every INT 21h hook above VFD, DOS's saved registers
and a critical error's INT 24h run on it during the safe point's DOS
calls) and the **chooser's** (512, D5). The rules:

- The driver is **not reentrant**: a request that arrives while it
  serves one (from an interrupt handler's DOS call, INT 25h or 26h, or
  a driver call of its own) is refused, "not ready", on its caller's
  stack, and the one in progress goes on undisturbed (it keeps its own
  copy of the request's address, which the second strategy call
  overwrites). *Verified* with VFDX NEST: a read of B: made from INT 13h
  inside VFD's request gets 8102h, and the first read's sector is right.
- The safe point never runs while the driver is busy (D12). The driver
  **may run inside the safe point**: on a `--rw` drive the safe point's
  AH=0Dh writes DOS's dirty buffers for it through VFD's own driver. It
  starts on its own stack, so nothing the safe point, DOS or INT 24h
  keeps on the safe point's is in its way.
- Each stack is filled with A5h when VFD loads, and INT 2Fh AH=D6h
  AL=4 says how many bytes of each are still as filled, from the
  bottom. The tests (STACKS) require 128 at least after the heaviest
  paths: DIRTY's dirty buffer written from inside the safe point,
  WFAIL's critical errors and failed host writes, INT 26h across
  extents, the chooser. Measured on GR-DOS: the driver used 108 of its
  768 bytes, the safe point 122 of 512.

M7 first used one stack for both, with the driver nested under the safe
point's frame, below where VFD's INT 21h hook recorded the safe point's
stack ending and a fixed 128 bytes further (DOS keeps the caller's
registers there during the call, and runs INT 24h there). That worked,
but depended on DOS's internals and on what other hooks keep, and two
earlier placements had corrupted the safe point's state; the review of
M7 replaced it with these separate stacks.

### Locating the image (extents)

At `VFD MOUNT`, running at the prompt where DOS calls are safe:

1. `TRUENAME` the path. Flush DOS's dirty buffers (INT 21h AH=0Dh) so
   the FAT and directory on disk are current.
2. Open the image. Find its SFT entry (INT 2Fh AX=1220h, then 1216h).
   Refuse devices and network files. Take the host drive, its DPB, the
   first cluster and the size from the SFT. Refuse an image on **any
   VFD drive**, by the DPB's driver (VFD's device header), so under
   any letter that reaches it (SUBST, JOIN) too: reading it would call
   VFD's driver from inside itself (one request header, one stack, one
   set of read variables), and ejecting or changing the outer drive
   would pull the extents from under the inner one. *Verified*: B: from
   `A:\INNER.IMG` and from `E:\INNER.IMG` (`SUBST E: A:\`), and a change
   of A: to a file on B:, are refused, and both drives still read.
3. Check the size against the standard formats (160K to 2.88M), then
   the BPB (D10), below.
4. Follow the cluster chain in the host's FAT (FAT12 or FAT16, read
   through the host driver), merging contiguous clusters into extents of
   (host sector, count). Refuse more than 64 extents (*verified*:
   images in 1, 2, 7 and 64 extents work, and every sector read through
   INT 25h in runs of 1 to 19 sectors matches the image; 65 extents is
   refused). **The whole chain is validated**, because DOS and VFD
   would follow a damaged chain the same way and step 5 could not tell:
   every entry is classified before any range check (free 0, reserved 1
   and FFF0h to FFF6h, bad FFF7h, end FFF8h to FFFFh; FAT12's values
   widened to these), every cluster must be a data cluster of the
   volume and appear only once, the chain must end exactly after the
   clusters the size needs, and every copy of the FAT must give the
   same entry for each cluster in it (*verified* on FAT12 and FAT16
   hosts: an end replaced by free, reserved, bad, the first cluster or
   a spare cluster; a loop in the middle; an early end; and a second
   FAT that differs are each refused). M7 writes through these extents,
   so this holds from M2.
5. **Verify**: read the whole image through DOS and through the
   extents, and compare. Mount nothing if they differ. Mount nothing,
   either, if a critical error happened anywhere in MOUNT, even one
   that had to be ignored (below).
6. Keep the image open for the life of the mount (D9, below). From M7,
   for writable mounts, flush and invalidate DOS's buffers (INT 21h
   AH=0Dh) after the verify (D11, S5); an insertion does the same after
   its checks.

The host driver is looked up in the host drive's DPB at every request,
not kept from MOUNT, so a driver installed later (a cache that hooks
the DPB) is used (*implemented in M2*; D11's S2 adds the check for
writes).

**The BPB** (D10, *verified* in `make test`). A wrong BPB is never
quietly replaced, because DOS would then read the disk with a layout
its author did not write, and a writable mount would write it that way.

| Boot sector | Result |
|---|---|
| A BPB (bytes per sector = 512) that is self-consistent (sectors per cluster a power of two, reserved sectors > 0, one or two FATs, root entries a multiple of 16, a media byte F0h or F8h to FFh, FAT sectors > 0, the system area smaller than the disk, at least one and at most 4,084 data clusters, so FAT12 as every floppy is, and FATs big enough for an entry for each of them and the two reserved entries, as in fdimg16), whose total sectors equal the image's, and whose sectors per track and heads (whole words) are that format's (9 and 2 for 360K, 18 and 2 for 1.44M, ...) | Used, with hidden sectors cleared. |
| The same, but inconsistent, or with a total or geometry that contradicts the size (fixtures: a 1.44M image whose BPB says 2400 sectors; a 360K image whose FATs are 1 sector, too small for its 355 clusters; a 2.88M image of 5,710 clusters, too many for FAT12, with FATs big enough to hold them; 360K images with 0 sectors a track, 0 heads, 256 heads, 265 sectors a track, 7 sectors a track, and 18 sectors a track on 1 head) | **Refused**: "its boot sector's BPB is damaged or does not match its size". |
| No BPB (bytes per sector not 512), and the image is 160K, 180K, 320K or 360K, and the first FAT sector starts with that format's media byte and FFh FFh: a **DOS 1 disk** (fixture: a 160K disk with the BPB zeroed) | Mounted with the format's standard BPB. |
| No BPB, anything else (fixture: a 1.44M image whose bytes-per-sector field is damaged) | **Refused**: "no BPB in its boot sector, and not a DOS 1 disk". |

The geometry matters to GET DEVICE PARAMETERS (generic IOCTL, which
CHKDSK asks for): the cylinders are the image's sectors divided by
sectors per track times heads. The driver also fails that call
(general failure) rather than divide by zero or overflow, should a
slot ever hold a geometry MOUNT did not check.

A damaged bytes-per-sector field cannot be told from a missing BPB, so
such a disk is checked as a possible DOS 1 disk and refused unless it
passes that test. An override option for odd but readable disks (for
example, a 1.2M disk with a 1.44M-sized image) is not planned; the image
can be fixed on the host.

**Filesystem constraints**: a local FAT12/FAT16 host with 512-byte
sectors, through a DOS block driver; checked at MOUNT. Images are
fixed-size and never extended. A compressed host (DoubleSpace, Stacker)
is in principle served correctly because its driver presents logical
sectors; this is untested. What keeps the extents valid after MOUNT is
the next section.

### Protecting the image for the life of the mount (D9)

The extents are verified at MOUNT, but VFD uses them for as long as the
image is mounted. If the image is deleted, truncated or replaced on the
host after that, DOS may give its clusters to another file. A read-only
mount would then serve another file's data. A writable mount would
**corrupt the other file**. A rule in the documentation does not prevent
this, so from M2 VFD enforces it.

**The facts**, *verified* on GR-DOS 0.08 (MS-DOS 4.00) in `make test`.
`tests/hold.asm` keeps a file open from a resident program, as VFD
will. `tests/hostop.asm` then does one thing to it, with critical errors
answered Fail:

| The holder's mode | Operation on the held file | Without SHARE | With SHARE |
|---|---|---|---|
| deny write | delete (41h) | **deleted** | refused (error 2) |
| deny write | delete through an FCB (13h) | **deleted** | refused |
| deny write | rename (56h) | **renamed** | refused (error 5) |
| deny write | create over it (3Ch): truncate | **truncated to 0** | refused (error 5) |
| deny write | open for writing (3D01h): writes, extends | **opened** | refused (error 5) |
| deny write | set read-only (4301h) | **changed** | refused (error 5) |
| deny write | open for reading, compatibility mode (3D00h, as COPY does) | opened | refused (error 5) |
| deny all | open for reading (3D00h) | opened | refused (error 5) |
| compatibility | delete (41h) | **deleted** | refused (error 2) |

In every SHARE case the file was afterwards byte-identical to the
original, and in every no-SHARE case the change happened while the
holder's handle stayed open. So:

- **Without SHARE, an open handle protects nothing.** DOS 4 records
  sharing modes but enforces none of them; delete and truncate free
  the clusters under the open file.
- **With SHARE, an open handle protects the file** from everything
  that goes through DOS's file system: delete (handle and FCB), rename,
  truncate, extend or overwrite, attribute changes, and any open that
  could write. Reallocation of the image's clusters needs one of those
  first, so it is prevented too.

**How VFD does it** (M2, *verified* in `make test`):

1. MOUNT opens the image **denying write** (3D20h) before anything
   else, so it can't change while VFD finds its extents and verifies
   them. If VFD is not yet resident, this process becomes the resident
   copy, and the handle stays open in its PSP (DOS does not close a
   TSR's handles; VFD closes its standard handles 0 to 4 before going
   resident, so they keep nothing else open). If VFD is resident, the
   new process makes the resident copy's PSP the current one (INT 21h
   AH=50h) just long enough to open the image there, puts the new state
   in the resident copy, then closes the old image's handle the same
   way, and its own. The image is protected without a gap, and its
   handle never belongs to a process that exits. While it does this,
   Ctrl-C is ignored and critical errors are failed (or ignored, where
   DOS does not allow failing), so DOS never aborts the process while
   the resident PSP is the current one. Every critical error is
   recorded, because an ignored one can leave DOS reporting success
   with wrong data: MOUNT then refuses before it changes anything (the
   image in the drive stays, still held; the new image's handles are
   closed), and EJECT refuses if writing DOS's buffers had one. One that
   happens only while closing the old image, after the change, is
   reported with status 2 (*verified* with `tests/fault.asm` raising a
   critical error that can only be ignored, and one that can be failed,
   in MOUNT's reads). One handle per drive, from the
   resident PSP's 20-entry table, and one SFT entry each (`FILES=`).
   40 MOUNTs in a row leak nothing.
2. Mode: read-only mounts **deny write**. Writable mounts (M7) open
   read/write and **deny all** (3D12h; see "Writable media"); DOS
   refuses that open for a file with the read-only attribute
   (*verified*: "cannot open the image to write"). A deny-all image can't be
   opened a second time in the resident PSP, as step 1 does, so on a
   resident VFD MOUNT **hands its handle over**, as DOS does for a child
   at EXEC: a free entry of the resident PSP's file table gets the same
   SFT entry, its count of handles goes up by one, and its owner
   (`sf_PID`) becomes the resident PSP, so that neither DOS nor SHARE
   closes it when MOUNT exits (both close the SFT entries the exiting
   process owns: MS-DOS 4's `DOS_ABORT` and SHARE's `MFTcloseP`). MOUNT
   then closes its own handle as usual. The image is never without a
   deny-all handle; this uses DOS 4's SFT, which S1 requires.
3. **SHARE is required, and checked two ways.** SHARE must answer its
   installation check (INT 2Fh AX=1000h, AL=FFh). Then, with its handle
   open, MOUNT opens the image again **denying all** (3D10h, a
   read-only open), with its own INT 24h handler answering Fail. That
   open must be refused, and the refusal must be a **sharing violation**
   by DOS's extended error (INT 21h AH=59h, 20h); a plain "access
   denied" (5) could come from anything. Just before it, MOUNT makes a
   call that fails with a known extended error (closing handle FFFFh,
   6), so a refusal that DOS did not make (a program hooking INT 21h)
   cannot inherit an old 20h. If the open succeeds, or SHARE is not
   installed, MOUNT closes everything and **refuses**, saying to load
   SHARE; any other refusal refuses too ("cannot check that file
   sharing is enforced"). A read-only open is used, not a write open,
   so that a read-only attribute on the image can't be mistaken for
   sharing, and nothing is written. (A DOS with sharing built in and no
   SHARE to answer AX=1000h is refused: fail closed. *Verified* with
   `tests/fault.asm` faking each half: an installation check answered
   without SHARE, and an open refused with 5 without DOS, with SHARE
   loaded and without.)
4. An insertion (M4) opens and holds the new image in the same way,
   at the safe point (D12), and checks it again (D4) before the drive
   uses it; the old image's handle is closed after.
5. EJECT and UNLOAD close the handle (from the resident PSP).

**What this cannot prevent**, documented as unsupported while an image
is mounted: tools that write the host disk below DOS's file system,
such as CHKDSK /F, defragmenters, disk editors, FORMAT and SYS (INT 26h
or INT 13h); and booting another system. Before mounting, the user can
run CHKDSK without /F to check the host.

**What it costs**: the host can't open a mounted image at all, even to
COPY it (compatibility-mode opens are refused; see the table).
EJECT first. Holding programs see a sharing violation, which DOS
reports through INT 24h, so at the prompt the user gets "Sharing
violation ... Abort, Retry, Fail?". SHARE itself takes 6,304 bytes of
conventional memory on GR-DOS (memory.md), and its lock table must have
room (`/F:`).

### Directory catalog (chooser, M5)

`VFD MOUNT A: C:\IMAGES\KQ4` (directory form) **pre-scans the directory
at the prompt** with FindFirst/FindNext, which the issue accepts if
documented (M5, *verified*). It keeps, per eligible image (a file of
one of the eight standard sizes; hidden and system files and
subdirectories are not looked at), the 8.3 name and the format, sorted
by name, 64 at most (more are counted for MOUNT and STATUS to report),
in 12 bytes each, and the directory's full name. Nothing else: an
insertion opens and checks the image afresh (below), so no first
cluster or directory location is kept to go stale, and no extents but
those of the image in the drive. MOUNT puts the first image in. A `VFD
REFRESH` (or a re-mount) rescans. Images added on the host afterwards
do not appear until then. One directory is listed at a time, for the
drive it was mounted on; a MOUNT of a directory on the other drive
lists that one instead. A directory that cannot be read to its end
(gone, or FindFirst or FindNext failing with anything but "no more
files") is refused: MOUNT changes nothing, and REFRESH leaves the
resident catalog as it was, each saying "cannot list the directory
'C:\X' (DOS error N)" with status 2 (*verified*: a directory removed,
and access denied and a general failure injected at FindFirst and
part way through). An empty directory reads to its end: REFRESH lists
no images.

When an image is chosen (D5), it goes in as an **insertion** (M4,
*verified*), which is how `VFD INSERT` works today:

1. The chooser (an interrupt handler) or INSERT only records the image's
   full name, with INT 2Fh AH=D6h AL=1: one pending insertion at a
   time, the latest asked for winning; no I/O.
2. At the **safe point** (D12), the entry of the next INT 21h call made
   while DOS is idle, the resident copy takes the image in the drive
   out (the drive is empty, "changed"), flushes DOS's buffers (AH=0Dh,
   so the FAT and directory on disk are current), and opens the new
   image from its PSP, denying write (D9). It saves and restores the
   caller's PSP, extended error (AH=59h, AX=5D0Ah), INT 23h and INT 24h
   (fail), and runs on its own stack. On a `--rw` drive, the AH=0Dh
   before the image comes out writes DOS's dirty buffers for it through
   VFD's own driver, which runs on the driver's own stack ("VFD's
   stacks", above). *Verified* with DIRTY's dirty buffer.
3. It checks the image as MOUNT does (the same code, `examine`, now in
   the resident part): the SFT, local and not on a VFD drive, the size,
   the BPB (D10), the host's sector size, the whole FAT chain, and the
   FAT copies, which must agree exactly, entry by entry, for every
   cluster of the chain (no checksum: one that differs in the copies is
   refused even where a checksum would not notice). Sharing must be
   enforced, as for MOUNT (D9: SHARE installed, and a second open of
   the image refused as a sharing violation). Instead of MOUNT's
   compare of every sector, the first sector of each extent is read
   through DOS and through the extent, and the two must be the same,
   byte for byte: a swap must be quick.
4. If all is well the drive holds the new image and says "changed" at
   DOS's next media check, and the old image's handle is closed. If
   not, the drive stays **empty**, with the reason for STATUS (and the
   chooser) to show: "A: is empty: cannot open 'C:\IMAGES\GONE.IMG'".
5. Every handle VFD opens is kept until DOS closes it. One DOS will not
   close (the sharing probe's, a refused image's, the old image's, or
   the resident copy's new handle when MOUNT backs out of a replacement
   or an attachment) goes in a table of three in the resident part. The
   next insertion, MOUNT, EJECT or UNLOAD closes them all first, and
   goes on only if the table is then empty; since none adds more than
   three, no entry is ever overwritten. While one still will not close,
   each refuses (an insertion leaves the drive as it was, "DOS would
   still not close an image VFD is done with"), so none pile up; STATUS
   says "VFD still holds an image DOS would not close".

The calls (INT 2Fh AH=D6h; each returns with the caller's flags, and
the direction flag is never taken from the caller):

- AL=1 **insert**: BL = drive (0 = A:), DS:SI = the full name. AL=0
  recorded, 1 not a VFD drive, 2 name too long, 3 busy (another drive's
  pending, or one going in now). Asked again for the same drive before
  the safe point, the later image wins.
- AL=2 **cancel**: BL = drive; its pending insertion, if any, is
  dropped. EJECT, MOUNT and UNLOAD cancel through it too, so another
  drive may be asked for at once.
- AL=3 **query**: BL = drive. AH bit 0 pending, bit 1 an image in, bit
  2 an insertion going in now, bit 3 the driver busy; BH the reason the
  last insertion was refused; CX the insertions carried out.

Since the image is opened and examined at the moment it goes in,
nothing about it is cataloged but its name: an image replaced on the
host since it was chosen goes in as it is now, and one deleted is
refused. Neither can be stale. *Verified*: 24 insertions across all
eight formats, each followed by DIR and a compared COPY; a missing
image and a damaged BPB, each leaving the drive empty with the reason;
an image overwritten on the host between two insertions, read with its
new contents; a change asked for during a 90-sector INT 25h read
(`tests/midswap.asm`, from INT 13h), which returned the old disk's
sectors, the new disk going in after it; and DOS failing to close the
old image at the safe point (FAULT), which leaves the new one in and
the old handle for EJECT, MOUNT or UNLOAD to close; DOS failing every
close (a refused image's and the old one's both kept; insertion, MOUNT
and UNLOAD then refused; all closed when DOS closes again, and nothing
left open after UNLOAD); an insertion refused for each way sharing can
fail to be shown enforced; a second FAT copy differing where a
checksum of its sectors would not; and, with VFDX, each of the safe
point's conditions, cancellation, and the caller's state (D12).

Where the safe point comes in an installer's run: it waits for "insert
disk 2" in INT 16h or INT 21h AH=08h; the chooser records the image;
the installer's next DOS call (an open on A:, typically) is the safe
point, and that same call then finds the new disk. INT 25h on the
drive before any INT 21h call still reads the old disk.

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

The protocol from M4 on (*verified*):

- A swap takes effect only between requests: the image changes at a
  safe point, where no request is in progress (D12), and DOS learns at
  its next media check. A multi-sector request is never split across
  images (the MIDSWAP test).
- **Open handles**: DOS does not track them across a media change. A
  file left open on the old disk reads the new disk's clusters, as with
  a real floppy. Installers close their files before asking for the
  next disk. VFD will not pretend otherwise, and does not refuse the
  change (*verified*: with a file held open on A:, INSERT goes ahead and
  DIR shows the new disk). Device attribute bit 11 (open/close and
  volume IDs, for DOS's "invalid disk change, insert volume X") is
  **not adopted**: it would make DOS stop the swap an installer is
  waiting for when the installer, or a TSR, has left a file open, and
  read-only media gain nothing from it. For writable drives, where a
  write through an old handle would land on the new image, M7 refuses
  the change while a file is open on the drive to write ("Writable
  media"), which needs no bit 11.
- **Failed insertion** (missing, replaced or invalid image) leaves the
  drive empty, never half-switched.
- **Read errors** from the host driver are passed up with the host's
  error code, so DOS's critical error handler shows them for the virtual
  drive.

## Writable media (M7)

Implemented in M7, and *verified* in `make test` (the `rw`, `rwconf`,
`rwcache` and `rwboot` boots) except where marked:

- **`--rw` mounts only.** `VFD MOUNT d: image|directory --rw` makes the
  drive writable, for every image put in it (MOUNT, INSERT, the
  chooser). Without `--rw` writes get "write protect" (*verified*). The
  image is opened read/write denying all (3D12h): one with the
  read-only attribute, or open elsewhere, is refused ("cannot open the
  image to write"; an insertion leaves the drive empty, as any refused
  image does). STATUS and MOUNT say `read-write`; so does the chooser's
  bottom line.
- **Writes**: WRITE (8) and WRITE with verify (9) map image sectors to
  the validated extents and call the host driver with the same command
  (D3: through the DPB's driver, looked up at every request, as reads
  are). Synchronous: the request completes when the host driver
  returns. Never allocate or extend, never write outside the extents:
  the bounds are checked per request, as for reads. DOS's file writes
  (create, copy, delete, rename, directories) and INT 26h, also across
  a fragmented image's extents, land exactly where an mtools reference
  says (*verified*: the image's files compared with the reference's,
  `fsck.fat` clean, its length and clusters on the host unchanged).
- **Host coherence**: below. Every write first checks S2 again.
- **Disk changes on a writable drive** (the old question "dirty
  buffers at swap time", decided). Before a `--rw` drive's image comes
  out (an insertion at the safe point, MOUNT of another image, EJECT,
  UNLOAD), with the image still in the drive:
  1. **Files open on it to write** (an SFT entry for the drive's DPB,
     open for writing, read/write, or through an FCB) **stop it unless
     the user says yes to that change**. A floppy's change would go on,
     and installers may depend on that: M8 found that Silpheed's
     `INSTALL.EXE` keeps `RESOURCE.CFG` open for writing, written and
     its entry already stamped, while its batch file asks for disk 2,
     and closes it when it exits, with disk 2 in the drive (M7's
     refusal left it asking for disk 2 for ever). There it is
     harmless: MS-DOS 4's close (`DOS/CLOSE.ASM`, `DOS_CLOSE`) reads
     the directory entry where the file's was and updates it **only if
     the name there is the file's** (`MetaCompare`), so on another disk
     it writes nothing. But `MetaCompare` does not make every program
     safe: a write through such a handle after the change lands on the
     next disk, at the old disk's clusters, and a close updates an
     entry of the same name in the same place, which can damage the
     next image (inside it only: every write is inside the image's
     extents, so the host is safe). VFD cannot tell the two apart, so
     it asks, at the point of use, and only then:
     - **The chooser** (from memory, as DOS may be busy: `files_open`
       reads the SFTs through the list of lists kept by `check_dos`,
       no DOS call) shows "Change the disk anyway?" over the list
       before asking for the change: Y yes; N, Esc and Enter no (the
       default), back to the list. Ordinary changes are not asked.
     - **MOUNT, INSERT and EJECT** ask "Change the disk anyway (y/N)?"
       and read a line of standard input (yes only if it starts with
       y; its end, or none, is no: "vfd: files are open for writing on
       the drive", status 2, nothing changed), or take `--force`.
     - **The yes is for that change alone.** The chooser and INSERT
       ask with INT 2Fh AL=5, giving the drive's generation (AL=6;
       counted up at every change of its image) as it was when they
       asked; the
       safe point looks at the files again and goes on with files open
       only if the request carries a yes for the generation the drive
       still has; else it refuses (E_WFILES: STATUS says "kept its
       disk: files are open for writing on the drive"). A later
       request for the drive (AL=1 or 5), a cancel, or the insertion
       itself drops the yes. The safe point never asks: it may not
       wait for a key. MOUNT and EJECT make the change themselves, at
       once, right after the question.
     A change made with such files open is said: the insertion in
     STATUS and INSERT ("A: changed its disk with files open for
     writing on it", until the next insertion; INT 2Fh AL=3, AH bit
     4), MOUNT and EJECT on their output, only once the image has come
     out: a change refused (item 2) says nothing of them. UNLOAD still
     refuses with any file open. *Verified* with DIRTY (INT 2Fh): with
     its file open to write, AL=1 is refused, AL=5 for a generation
     not the drive's or replaced by AL=1 before the safe point is
     refused, AL=5 for the drive's goes on, to W2 and back to W1, and
     the yes for that change is refused once made; the close with W1
     back in gives the file its size there, W2 nothing. With HOLD
     keeping a file open to write: INSERT, MOUNT and EJECT ask, and
     no, an empty answer, or none refuse; yes and `--force` go on and
     say so; the chooser asks, Esc, N and Enter go back to the list, Y
     changes the disk, the next change asks again, and a change with
     no file open is not asked. Silpheed's install, Y answering, below.
  2. **DOS's buffers are written to it** (INT 21h AH=0Dh, at the safe
     point or the command, where DOS may be called: D12): DOS holds
     dirty buffers for the drive only for the image in it, so they go
     there, never to the next one. If DOS reports a critical error
     while writing them, the change is refused and the image stays
     (E_FLUSH). *Verified* with DIRTY: MS-DOS 4 writes its buffers at
     a close and a rename, so DIRTY leaves one dirty itself, as a
     program could: it renames its file's entry in DOS's buffer of
     W1's directory and marks it dirty, without writing it. The change
     then goes ahead, the renamed entry is in the old image (only that
     write puts it there), and the new image has nothing of it. The
     refusal, *verified* with RUNDIRTY (a file open to write, a buffer
     of the drive's dirty) while DRVSTUB makes VFD's writes fail: an
     insertion, MOUNT and EJECT are refused, the image stays, and
     neither they, STATUS nor the query say the disk changed.
  This needs no knowledge of DOS's buffer list (only the test reads it),
  so it holds for any DOS that has
  AH=0Dh and the SFT. Device attribute bit 11 (open/close) is still not
  adopted: it would make DOS refuse the swap an installer is waiting
  for ("invalid disk change") whenever a file is open on the drive.
- **Durability**: a write is on the host when the host driver returns,
  modulo the host's own caches (a write-back cache below IO.SYS, S3,
  holds it until it flushes). No power-loss atomicity is claimed. A
  torn multi-sector write can leave the image like a floppy pulled
  mid-write. Use working copies of valuable images. Persistence:
  across a swap, EJECT and MOUNT again, and a reboot (*verified*).
- **Partial writes, media failures**: the host's error is returned
  with the count of sectors done (a short count with no error is a
  write fault, 0Ah), so DOS raises its critical error for the virtual
  drive. Nothing is retried. The count is the sectors of the host
  requests that completed (a request is cut at an extent's end, and at
  64 sectors), and of the one that failed, the count the host driver
  returned for it **if it is fewer than asked**; else none of it: a
  driver that fails may leave the count it was given as it was, and one
  that says more than asked cannot be believed. So the count never says
  more sectors were written than were. *Verified* with PWRITE (calling
  VFD's driver itself, a bad host sector making the BIOS write the
  sectors before it and fail): inside one extent and in the second of
  two, the count is the first request's and what IO.SYS returns for
  the failed one, which on GR-DOS is none (PWRITE on C: itself shows it:
  IO.SYS makes one BIOS call a request, and returns 0 when it fails,
  though the BIOS wrote some), and exactly the sectors before the bad
  one are on the host. With DRVSTUB failing reads of a host request
  (reads may go through a layer, writes may not: S2), VFD returns the
  driver's count of 3 when it is fewer than asked, 0 when the driver
  leaves the count as asked or says more, and after a first request
  done its sectors and the 3. *Verified* with WFAIL, every host disk
  write failing: the critical error is on A:, the program's writes
  fail, and C: stays clean (`fsck.fat`).
- **The image's date and time**: in-place writes leave the directory
  entry alone, so VFD sets the date and time (INT 21h AX=5701h, through
  its handle) of an image that was written, when it comes out (a
  change, EJECT, UNLOAD), as DOS would for a file it wrote; an image
  only read keeps its own (*verified* both ways). **If DOS will not
  set them** (an error, or a critical error failed), the change goes
  on, since what was written is on the host and only the date is old,
  but it is not taken as done: EJECT, MOUNT and UNLOAD say "could not
  set the date and time of 'NAME' (DOS error N)" and end with status 2;
  an insertion keeps the error, and INSERT (status 2) and STATUS say
  "A: could not set the date and time of the image it last gave up (DOS
  error N)" until the next insertion. The image's handle is closed and
  the slot cleared as after a good stamp. *Verified* with FAULT making
  AX=5701h fail: EJECT says so and the image can be mounted again at
  once (its handle closed); an insertion goes on and INSERT and STATUS
  say so; the image has what was written, and its old date.

### Host coherence (D11)

**Host filesystem integrity is a release blocker for `--rw`.** VFD
writes image sectors around DOS's file system, by calling the host
driver. Every copy of those sectors that something else could hold, and
later write back or serve stale, has to be accounted for.

**Approach.** A writable mount is allowed only on an explicitly
**supported configuration**: one where every way a copy could arise is
either excluded by a check VFD makes, or covered by an argument from
how the configuration works, and where an M7 test (on scratch files)
confirms it. Everything else is refused. VFD does **not** test
coherence by writing to the user's image (a crash, power loss or failed
restore would leave it changed), and no runtime coherence test
authorizes a mount: one round trip through an unknown cache says nothing about other
sectors, other operations or later in the mount. (D9's sharing check is
different: it writes nothing, and it establishes a precondition, S4,
whose guarantee comes from SHARE's documented and tested behavior.)

**The supported configuration**, all six required, checked at every
`--rw` MOUNT and insertion:

| | Condition | Why it is needed | Checked by | Status |
|---|---|---|---|---|
| S1 | The DOS version is on VFD's tested list: at first MS-DOS 4.00 (GR-DOS) only. Others join after the M7 tests pass on them. | S5 relies on how that version's disk reset treats buffers, which differs between versions (and the handle hand-over to the resident copy, below, on DOS 4's SFT) | INT 21h AH=30h: 4.00, OEM FFh (Microsoft) or 0 (IBM), the two builds of the same source | *Verified*: FAULT making DOS say 5.00 refuses `--rw`, and not a read-only MOUNT |
| S2 | The host drive's DPB points to **IO.SYS's own block driver**, as at boot: no driver-level cache, compressor or disk manager replaces it. | VFD calls that driver itself. Anything between DOS and the driver could hold sectors VFD does not see | IO.SYS's driver is found where no DPB can change it: **DOS's chain of device drivers**, the last block device in it (CONFIG.SYS's drivers come before IO.SYS's own, which end the chain), which must be in IO.SYS's segment (70h); else `--rw` is refused. (M7 first took the first DPB's driver, which a layer installed before VFD would have replaced too.) The driver address in the host DPB is compared with it at MOUNT **and before every write**; if it has changed, writes fail with "write protect" and STATUS says why (reads go on through the DPB's driver) | *Verified* with DRVSTUB, a forwarding layer: put in every DPB on IO.SYS's driver, the first one's too, before VFD is installed, `--rw` refused; put in C:'s DPB before MOUNT, `--rw` refused; after it, writes get write protect, reads go on, STATUS says why; taken away, writes work again |
| S3 | Below that driver, only INT 13h: nothing, or a cache or disk manager that hooks INT 13h. | Coherent **by construction**: every sector VFD reads or writes is read or written by IO.SYS's own code, with the same INT 13h calls it makes for DOS; whatever hooks INT 13h sees one stream and cannot tell them apart | Follows from S2 | Argument, and *verified* with WBCACHE, a write-back INT 13h cache built for the test: VFD's and DOS's writes held in it, read back through it, MOUNT's compare through it, everything on the host after it flushes. No freely redistributable cache tested yet; named products are listed as tested only after that |
| S4 | No one else can open the image: VFD's read/write deny-all handle, SHARE enforced. | Excludes host DOS buffers dirtied by others, and others reading stale data | D9's probe (non-destructive) | *Verified*: with a `--rw` mount, opening the image to read (as COPY does) or to write, deleting and renaming it are refused |
| S5 | DOS holds **no buffer for the image's sectors** when VFD first writes: the clean ones from the image's checks are invalidated. | A clean buffer would serve stale data to a later DOS read, and is the only way DOS gets one (S4) | MOUNT calls INT 21h AH=0Dh after the verify, and an insertion (INSERT, the chooser) after its checks (the BPB and spot-check reads go through DOS), before the image is put in the drive; a critical error there refuses it. MS-DOS 4's `$DISK_RESET` calls `FlushBuf` with `FROM_DISK_RESET`, which writes every dirty buffer and then invalidates **every** buffer, clean ones too (`DOS/BUF.ASM`, "Zap") | From the MS-DOS 4.00 source; *verified* on GR-DOS with `BUFFERS=60`: an image written through VFD and ejected reads back through DOS as written; after an insertion of W1, BUFS finds no buffer of DOS's holding one of W1's sectors on C:, and W1 written then reads back; with FAULT reading the image through DOS as the safe point opens it (as an on-access scanner would, after the insertion's first reset), a read-only drive's insertion keeps that buffer and a `--rw` drive's drops it |
| S6 | **The image's clusters are its own**: no other file or directory on the host volume shares one (no cross-link). | D9's deny-all handle protects the file, not its clusters: on a cross-linked volume another file's chain can run into the image's clusters, or start in them, and VFD's writes would change that file | At MOUNT and every insertion, through the host driver, after DOS's buffers are written: (1) **every FAT entry**, every copy the same: exactly as many point into the image's clusters as its own chain has links, and none at its first; (2) **every directory**, from the root down (32 deep at most, and no more directory clusters than the volume has, else refused as not checkable): no entry in use, a file's or a directory's, starts in the image's clusters but the image's own, once. Every chain starts at a directory entry and goes on through FAT entries, so nothing else reaches them; a lost chain running into them shows in the count. "Clusters of its own", below | *Verified* (the rwxl boot) with XLINK making two cross-links on a copy of C:: a file deep in subdirectories whose entry starts in an image's third cluster, and a file whose chain runs on into another image's: `--rw` refused for both, by MOUNT and by an insertion (the drive left empty, STATUS saying why), read-only allowed; a clean image on the same volume mounted `--rw` and written; the cross-linked files unchanged |

**Clusters of its own** (S6). The scan reads the whole FAT and every
directory of the host volume at each `--rw` MOUNT and insertion, through
the host driver (as the FAT chain check does), with one directory
sector buffer and a frame a directory level in the resident part
(1,288 bytes with the code). It costs a read of the FAT (once a copy)
and of every directory: on GR-DOS's 32 MB test disk it is not
noticeable; on a large, full disk on an 8088 it can take a few
seconds, and only `--rw` pays it. A volume that fails it should be
checked with CHKDSK; read-only mounts do not need it, since they
cannot damage the host.

What the remaining places could hold, under S1 to S6:

| Where | Why it is safe in the supported configuration |
|---|---|
| DOS's buffers for the host's FAT and directory sectors | VFD never writes those, and the image's chain can't change while it is open (D9) |
| DOS's buffers for the **virtual** drive | Ordinary: DOS writes them back through VFD's WRITE. Swaps with dirty buffers are refused (above) |
| FASTOPEN, and anything else above DOS that caches names | Holds no sector data. The insertion re-check reads through the host driver |
| Write-behind in an S3 cache | Not a coherence issue (one stream); a durability one, documented |

**Refused**, with a message saying which condition failed: any of S1 to
S6 not met, the image not openable read/write deny-all (read-only
attribute, open elsewhere), a host that is not a local FAT12/FAT16 block
device with 512-byte sectors. Read-only mounts need only D9: they cannot
damage the host.

**Not supported, and not detectable**, so documented as unsupported
with `--rw`: software that patches DOS's buffer handling or keeps its
own sector cache while leaving the DPB alone (for example by patching
IO.SYS's code in place). No such product is known; if one is found it
is listed.

**A diagnostic, not an authorization** (not built in M7: left for M8,
where real caches and disk managers are evaluated on hardware). A test
helper (and possibly `VFD CHECK`) that creates a **scratch file** on the host drive,
writes and reads it through the host driver and through DOS in
patterns, and deletes it. It is used to evaluate a configuration before
adding it to the supported list, and to report problems. It never
touches an image and its result never enables `--rw`.

**Assumptions about the user**, separate from the guarantees above, and
documented: no host disk tools below DOS's file system while mounted
(D9's list); a cache with write-behind is flushed (or the machine shut
down cleanly) before power is cut, as for any write through DOS.

## Direct BIOS access (Silpheed, installers)

D1 serves DOS's requests for A:/B:. A program that calls the BIOS (INT
13h) for the floppy itself goes around VFD, and on floppy-less hardware
gets an error. *Verified*: with A: mounted and no floppy drive, a direct
INT 13h read of drive 0 fails, while INT 25h on A: is served by VFD.
Whether any target program does this decides whether D1 needs the
hybrid INT 13h hook, so it is settled early (M2), not at M8.

**Silpheed: verified** (December 2026; the procedure below, by hand,
not in CI). The media: Silpheed version 2.2 for MS-DOS (Sierra/Game
Arts, 1989), two 720K 3½" disks (image SHA-256 `b99b0ea0…` and
`1e12248b…`, not in this repository). Working copies only; the
originals were byte-identical afterwards.

- **How it installs.** `INSTALL.EXE` (Microsoft C 1987) asks for the
  graphics adapter, sound, joystick and drive type, **writes
  `RESOURCE.CFG` in the current directory, which is the floppy**, then
  runs `INSTGAME.BAT` with the target drive, the source drive (the
  current one) and the graphics choice. That batch uses `SPACE`,
  `GODIR`, `EXISTS` (small `.COM` helpers on the disk) and `COPY`. It
  asks for disk 2 with `ECHO` and `PAUSE`, in a loop that checks for
  `GDEMO.EGA` with `EXISTS`. The default saves (`*.SAV`) are copied by
  the batch file, which settles the earlier inference from the saved-game
  notes.
- **Static check.** No program or driver on either disk contains an INT
  13h, 25h, 26h or 40h instruction (`INSTALL.EXE`, `SIERRA.EXE`,
  `S.EXE`, the three `.COM` helpers, the seven sound drivers). A few
  `CD 13` bytes occur only in graphics data files.
- **Trace with a real (emulated) floppy**, VFDTRACE on, full hard-disk
  install with a swap to disk 2 through QEMU's monitor: INT 13h for the
  floppy **548 reads and 4 writes, all from IO.SYS; 0 direct**; INT 25h
  0, INT 26h 0; INT 21h file calls on A: 141. The writes changed two
  sectors of disk 1: its root directory sector and `RESOURCE.CFG`'s data
  sector (the file is opened for writing, AX=3D01h, and rewritten in
  place). Disk 2 was not written.
- **The game** (`SIERRA` from `C:\SIERRA\SILPHEED`, disk 2 left in A:)
  up to and through its copy protection: **no floppy access of any
  kind**. Its protection is a manual lookup ("type in the name of the
  enemy shown below"), not a key disk; a wrong answer exits to DOS.
- **The same install on VFD's virtual A:, no floppy hardware**: the same
  sequence of DOS calls, and no INT 13h at all. Disk 1's 38 files
  reached C: byte-identical, the image was unchanged and the host passed
  `fsck.fat`. Two things stopped it, both expected and both already
  planned: writing `RESOURCE.CFG` got "Write protect error writing drive
  A" (several Fails, then `INSTALL` went on without saving, so a
  configuration other than the disk's would be lost), and the batch's
  "insert Disk 2" `PAUSE` cannot be answered by a VFD MOUNT at the
  prompt, only by the chooser (M5).

**M8: the install on VFD, verified** (`tests/silpheed.sh DISK1 DISK2`,
outside CI: two QEMU boots of GR-DOS, keys typed as a person would).
With `VFD MOUNT A: C:\SILPH --rw` (working copies of both disks), the
same answers, and the chooser at "insert Disk 2" (Ctrl+Alt+F12, Down,
Enter; it asks "Change the disk anyway?", RESOURCE.CFG being open for
writing: Y), the install ends as one from a real (emulated) floppy drive
does, and both are complete (the 42 files of `tests/silpheed.sha256`,
the known disks' install): `C:\SIERRA` the same, file for file; `RESOURCE.CFG` on disk 1 the
same; disk 1 changed only in that file's directory sector and data,
disk 2 not at all; `fsck.fat` finds nothing new. One thing M7 got
wrong showed only here: `INSTALL.EXE` keeps `RESOURCE.CFG` open for
writing while the batch file asks for disk 2, and M7 refused a change
with a file open to write, so the batch asked forever (M7's VFD fails
the script). A floppy's change is not refused, and DOS's close then
writes nothing to disk 2 ("Writable media", item 1); VFD now lets the
user allow it, asking at the change.

**Conclusion for Silpheed: D1 is sufficient; no hybrid INT 13h hook.**
It needs **writable media** (M7) for one in-place file write on disk 1,
and the **chooser** (M5) to change disks inside a `PAUSE`. Not traced:
the "3½ floppy" play mode, in which `SIERRA.EXE` asks for disks itself,
and play past the copy protection (saves go to the current directory,
on C: after a hard-disk install). The static check covers both; M8
repeats the trace for them.

**The tool**: `tools/vfdtrace.asm`, VFDTRACE.COM. It stays resident,
counts and logs, and passes every call on unchanged:

- INT 13h for floppy drives, split by caller: a call whose return
  address is in IO.SYS's code segment (that of DOS's first block driver)
  is DOS's own disk access; any other is **direct**, and is logged with
  its registers and return address;
- INT 25h and INT 26h;
- INT 21h file calls (by path or FCB) on A: or B:.

*Verified* in `make test` on a boot with a real (emulated) floppy: DIR
and COPY on A: appear as IO.SYS reads (19) and INT 21h calls, and
BIOS13's direct read appears as one direct read with its return address.
Limits: it must be loaded after any disk cache that hooks INT 13h; it
does not see a program that calls the BIOS by a far call to a saved
vector, or INT 40h directly; and it attributes calls by code segment,
which a program loaded into IO.SYS's segment would confuse (none does).

**The procedure** (M2, by hand, licensed media, disposable working
copies only):

1. Copy the original disks to images; never use the originals.
2. Boot GR-DOS in QEMU with the images in a **real** emulated floppy
   drive, VFDTRACE on, and run the installer (and the game once, for a
   key-disk check). Swap images with QEMU's monitor (`change floppy0`).
   DUMP after each disk.
3. Repeat with VFD's virtual A: and no floppy drive. Compare the
   results and the installed files.
4. Record the counts, the direct calls and their callers in this
   document, as verified.

**The decision rule**: no direct INT 13h reads or writes of drive 0/1
during install or play → D1 as is. Any → the hybrid hook is required.
It would serve INT 13h AH=00h, 02h, 03h, 04h, 08h, 15h and 16h for the
virtual drive's BIOS unit from the image through the host driver,
**only when InDOS = 0 and no driver call is in progress** (else it
returns "not ready"), and would also make the equipment word show the
drive. Its re-entrancy and safety are then the M2 design question.

## Chooser and hotkey (M5, M6)

M5 (*verified* in QEMU, typed at through its keyboard):

- **The hotkey** is taken where the BIOS's keyboard interrupt offers
  each scan code: INT 15h AH=4Fh, on any BIOS that says it calls it
  (INT 15h AH=C0h, feature byte 1 bit 4: AT and later). VFD answers CF
  clear for the hotkey's make code with Ctrl and Alt down, so the BIOS
  drops it, and sets *pending*; nothing else happens in IRQ context.
  Every other key, the hotkey's release, and the hotkey when no
  directory is mounted, go on, with the caller's registers and flags as
  they came (*verified*: a keyboard TSR beneath VFD, KBSPY, finds the
  live flags at each INT 9, 15h and 16h entry equal to those the INT
  pushed, and an unrelated INT 15h call's flags, CF included, and
  registers unchanged); on the hotkey only CF is changed, in the flags
  the BIOS gets back. On an IBM PC or XT (model byte FFh, FEh or FBh),
  whose BIOS has no such call, INT 9 looks at port 60h before the BIOS
  does (an XT's keyboard latch keeps the byte). *Verified*: peeking at
  port 60h in INT 9 is **not** safe on an AT-class controller as QEMU
  emulates it, where a read takes the byte: an E0-prefixed key (the
  grey arrows) then reached programs twice. So on a machine that is
  neither (a BIOS that does not say it calls AH=4Fh, and no PC or XT
  model byte) there is **no hotkey**: MOUNT and STATUS say so, and every
  key goes to the program untouched (*verified*, with KBSPY making the
  BIOS say so). The XT path is not tested (M6/M8, on hardware). A
  hotkey held down, repeating, opens the chooser once (*verified*, with
  the key going down again after the chooser closed).
- **Where it opens**: at the INT 16h hook, when the foreground program
  reads or checks the keyboard (AH=00h, 01h, 10h, 11h), as an installer
  waiting for "insert disk 2" does, and as DOS's console does. For a
  read that waits (AH=00h, 10h), VFD waits itself: it asks the BIOS
  whether a key is there (AH=01h, 11h), and if not halts until the next
  interrupt, so that a hotkey pressed while the program is already
  waiting is seen at once. A key or the hotkey arriving between the
  BIOS's answer and the halt is not left to the next timer tick: with
  interrupts off, VFD looks again at the BIOS's buffer (its head and
  tail, BDA 41Ah and 41Ch) and at whether the chooser could open now
  (the hotkey pressed and nothing holding it off), and halts with
  `STI; HLT`, which lets an interrupt in only once the halt has begun.
  A hotkey held off (VFD's driver or INT 13h busy, an insertion or a
  VFD command running) does not keep the loop awake: it sleeps, and
  each interrupt wakes it to look again (*verified*: a key wait made
  from inside an INT 13h call, with the hotkey pending, asks the BIOS
  about once a timer tick, reads the key typed, and the chooser opens
  at the next wait once out).
  With no directory mounted every INT 16h call goes straight to the
  BIOS. Keys read through VFD, with and without a catalog, are those
  read without it, extended keys included, with the same registers and
  flags (*verified*: AH=10h and 00h, the grey arrows, F12, keypad
  Enter). Not while VFD's driver or INT 13h is busy, an
  insertion is going in, or a VFD command runs; then at a later INT 16h
  call. A program that never calls INT 16h never sees the chooser. M6
  decided against opening it from the timer: a program that reads the
  keyboard's port itself, or draws to the screen at any moment, would
  have its keys taken or its screen overwritten under it, and the
  installers the issue targets wait through INT 16h.
- **What it does**: text modes only (BIOS modes 0 to 3, 7, from the
  BIOS data area); in any other mode it declines without touching video
  memory (*verified* in mode 4). It declines too, touching neither
  video memory nor the cursor, unless the screen fits it: at least 40
  columns (BDA 44Ah) and 17 rows (BDA 484h plus one, where the BIOS
  keeps it: an EGA or later, which BDA 487h shows; else 25, as a CGA or
  MDA BIOS has), a page from 0 to 7, a page size (BDA 44Ch) that holds
  rows × columns cells, a page start (BDA 44Eh) that is the page times
  that size, as the BIOS puts it, and even, and the page ending inside
  the adapter's memory: 32K on an EGA or later (BDA 487h), else 16K for
  a CGA (B800h) or 4K for an MDA (B000h); every product and sum checked
  for overflow (*verified*, with the BIOS data made to say 39 columns,
  16 rows, a page starting at 7062h, page 8, a page size too small, a
  page start that is not page × size, and, with no EGA state, a CGA's
  page 4 and an MDA's page 1, refused; a CGA's page 3 and an MDA's page
  0, in a real mode 7, opened). Other layouts are drawn where they
  fit, centred (*verified*, M6: page 1 active, 40 columns, 50 rows). It saves the 40 x 17 cells under the
  popup, centred on the active page, and the cursor's position and
  shape, hides the cursor, and puts all of them back (*verified*: the
  whole screen and the cursor compared before and after). It runs on its
  own 512-byte stack, reads keys from the BIOS (the original INT 16h),
  and does no disk I/O and no DOS call (D5): Enter only records the
  image (INT 2Fh AL=1). If that is refused (busy) it beeps and stays.
  The image in the drive is found in the list by its full name, letters
  compared as DOS compares them (a to z as A to Z): an image put in
  through INT 2Fh by a lowercase name is marked (*verified*).
- **Default hotkey**: Ctrl+Alt+F12 when the BIOS reports an enhanced
  keyboard (BDA 0496h bit 4), else Ctrl+Alt+F10 (an 83-key XT keyboard
  has no F11/F12, and F10 is the last key it has that programs rarely
  take with Ctrl and Alt).

M6 (*verified* in QEMU):

- **One hotkey, configurable**: `VFD HOTKEY` says it; `VFD HOTKEY
  Ctrl+Shift+F5` makes it another, at once, and the old one goes to
  programs again. The syntax: modifiers Ctrl, Alt and Shift (either
  Shift key), at least one of Ctrl and Alt (so that ordinary typing is
  never taken), and one key, F1 to F12, A to Z or 0 to 9 (by position:
  scan codes, as the keyboard sends them, whatever the layout), joined
  by `+`, in any case and order. Anything else is refused with status
  1: no Ctrl or Alt, an unknown key (Del is not offered: Ctrl+Alt+Del
  restarts the machine), two keys, a modifier twice. The modifiers
  must be down **exactly**: with Ctrl+Shift+F5 the hotkey,
  Ctrl+Alt+Shift+F5 goes to the program. F11 or F12 with a BIOS that
  reports no enhanced keyboard is set, with a note to fall back to
  Ctrl+Alt+F10 if it does nothing: such BIOSes are common with
  keyboards that send F11 and F12 (phaistos, docs/hardware.md). The setting
  lives in the resident copy, so it lasts until UNLOAD; a
  `VFD HOTKEY` line after the first MOUNT in AUTOEXEC.BAT makes it
  permanent. Conflicts to avoid: KEYB's Ctrl+Alt+F1 and F2 (layout
  switching), and whatever the program uses.
- **Keyboard state**: the keys typed ahead before the hotkey, still in
  the BIOS's buffer, are taken out while the chooser is open (so that
  it reads only keys typed at it; an Enter typed ahead would otherwise
  choose a disk), and put back after, ahead of any typed since; up to
  32. This is the chooser's first act, before the screen or cursor is
  touched, and its last, after both are back: no foreground key is in
  the buffer while the chooser is on the screen, for a keyboard TSR or
  an interrupt-driven reader to see.
  - *The buffer is checked first*, with interrupts off: VFD uses the
    PC's (40:1Eh to 40:3Eh: BDA 480h and 482h say so, or are both 0 on
    a BIOS that does not keep them) or one a keyboard enhancer put at
    40:200h or above (past the BIOS's and DOS's data, 400h to 5FFh),
    with room for 16 keys at least, its start and end even, and the
    head and tail inside it, on a key. Anything else (odd, too small,
    over the BIOS's data, a head or tail outside it or off a key, one
    of 480h and 482h 0), or more than 32 keys in it: the chooser does
    not open, and nothing is changed (*verified*: FG RING, every byte of
    the BIOS data and of the buffer compared). The keys are counted
    from the head and tail, not walked.
  - *Putting them back*: the head goes back over the saved keys, so
    they come before any typed as the chooser closed. If the buffer
    cannot hold them all, the newest go: those typed since first, then
    the latest of the saved ones (*verified*: FG TEAR puts keys in the
    buffer as the chooser closes, as a keyboard TSR would). If the
    buffer has become one VFD cannot use, it is left alone and the
    saved keys are lost.
  - *Toggles*: Caps, Num and Scroll Lock and Insert (BDA 417h bits 4
    to 7) pressed in the chooser are put back as they were. Only those
    bits: which keys are held down (418h, 496h) is the keyboard's as it
    is now, and is not put back. The lights: VFD does not send them;
    an AT-class BIOS compares 417h with its record of the lights (497h
    bits 0 to 2) at each INT 16h call and sends the keyboard a command
    when they differ (IBM's AT BIOS and SeaBIOS do), so they follow at
    the program's next keyboard call (*verified* on SeaBIOS: after the
    chooser, 497h agrees with 417h, and Caps, Num and Scroll Lock then
    toggle and translate keys as before). A BIOS that sends the lights
    only from INT 9 would show the old lights until the next lock key;
    an XT has none. Physical lights, and Insert (SeaBIOS does not
    toggle it), are M8's to check on hardware.
- **Held keys**: the shift keys' state is the BIOS's, from the keys'
  own make and break codes, which all reach it (only the hotkey's make
  code is taken). Once the hotkey's make code is taken, every make of
  that key is taken until its break, whatever the modifiers do
  meanwhile: with Alt+V, letting Alt go before V would otherwise let
  V's repeats type v. A new press needs the modifiers again
  (*verified*).

## Minimum CPU and DOS

- CPU: 8086/8088. `cpu 8086` in NASM rejects anything newer, and
  `make test` boots the GR-DOS disk in DOSBox-X with `cputype=8086`,
  where VFD mounts, reads and refuses as on QEMU (*verified*). Nothing
  needs EMS, XMS or a 386.
- DOS: **3.10+**. It needs the CDS (DOS 3.0's list of lists differs), the
  SFT lookup through INT 2Fh AX=1220h/1216h, and TRUENAME (AH=60h). The
  DPB and CDS layouts differ between 3.x and 4.0+, and the code handles
  both (`cdssize`, `drvoff`). DOS 2.x has no CDS, so drive letters would
  need a different mechanism. Out of scope unless asked for.
- Hosts *verified*: FAT16 below 32 MB, FAT16 above 32 MB with the
  image past sector 65535 (VFD asks IO.SYS for it with 32-bit sector
  numbers), and FAT12.
- Tested on MS-DOS 4.00 (GR-DOS) only. MS-DOS 3.30 and 5.00 are in the
  test plan "as feasible": they are not freely redistributable, so CI
  cannot fetch them.

## Blockers and risks

No blocker was found for the MVP architecture. The risks, each with the
milestone that settles it:

| Risk | Milestone |
|---|---|
| ~~The DOS 3.3/5.0 layouts (DPB, CDS, SFT, list of lists) are untested; VFD picks them by version.~~ Verified read-only on MS-DOS 3.30 and 5.00 (`tests/otherdos.sh`, outside CI: MOUNT on A: and B:, DIR and COPY, an insertion, the chooser at a PAUSE, EJECT, STATUS, `--rw` refused by S1, UNLOAD leaving DOS's drive tables as they were; MS-DOS 5.00's MEM shows VFD's 14,496 bytes). `--rw` stays 4.00-only: M7's tests read DOS 4's buffer tables, and porting them is what adding 5.00 to S1 would take. | M8, closed for read-only |
| ~~How to detect DOS's dirty buffers for the virtual drive without calling DOS, for writable swaps.~~ Not needed: the swap happens where DOS may be called, which writes them (AH=0Dh; "Writable media"). | M7, closed |
| Lifetime protection depends on SHARE (6,304 bytes on GR-DOS): is it present on nanite's DOS? Without it, MOUNT is refused (D9). | M8, on nanite |
| ~~Host coherence for writes: each row of the table under "Host coherence" not yet verified.~~ Verified for the supported configuration (D11, S1 to S6) on GR-DOS; other DOS versions and real caches are refused or untested (M8). | M7, closed |
| Installers that use INT 13h directly on A: would need the hybrid INT 13h hook. **Silpheed does not** (verified, "Direct BIOS access"). | M2: the same procedure for the Sierra installer |
| Nanite's BIOS and DOS: is A: a phantom by the rule above (equipment word, IO.SYS unit), with its CDS entry blank or in use (Q1)? VFD handles both. | M8, on hardware |
| The 64-extent cap per image, against real fragmentation on CF. 64 works and 65 is refused (verified); how fragmented real images get is unmeasured. | M8, on nanite's CF; the error says to copy the image |

## Open questions

- Q1: resolved in M3, from the source: the floppy-less A:/B: CDS
  entries are blanked only on a BIOS without INT 15h AH=C0h ("Drive
  assignment").
- Q2: resolved in M3: the device chain is not needed. CHKDSK needed the
  generic IOCTL GET DEVICE PARAMETERS, which the driver now answers;
  MEM and DIR work. FORMAT and DISKCOPY write, and are refused on a
  read-only drive; on a `--rw` drive they are not supported (they use
  the generic IOCTL's track functions, which VFD does not offer) and
  not tested: M7's writes are DOS's file calls and INT 26h.
- Q3: resolved by D9: yes, and SHARE is required.
- Q4: resolved in M2: a mount without SHARE is never offered. A
  read-only one could not damage the host, but could serve another
  file's data as the disk's, which is the stale-extent hazard the issue
  rules out.
