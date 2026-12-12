# Test plan

How vfd16 is tested, milestone by milestone, against the acceptance
criteria in issue #1. The principle is the issue's: test **real BIOS
and DOS paths**, not DOSBox-X's built-in DOS. DOSBox-X's DOS has no
CDS, DPB chain or IO.SYS driver to integrate with, so VFD's driver
cannot be meaningfully tested on it.

## Environments

| Environment | What it is | Used for | In CI |
|---|---|---|---|
| **GR-DOS, QEMU, no floppy** | GR-DOS installed on a hard disk image, booted with QEMU's floppy controller empty (`tests/grdos.sh`) | Virtual A:/B: on floppy-less hardware, the main path | Yes (M1 on) |
| GR-DOS, QEMU, one floppy | Same, with one floppy drive attached | B: beside a physical A:; refusing A:; the single-drive alias | M3 |
| GR-DOS, QEMU, two floppies | Same, with two | Refusing both; an explicit replace option | M3 |
| GR-DOS on DOSBox-X's emulated 8086 (`boot` a GR-DOS image, `cputype=8086`, as fdimg16's `tests/dosbox-8086` does) | Real DOS on an 8086-only CPU | Proves no 186+ instruction slips in. NASM's `cpu 8086` also enforces this when assembling. | M2 |
| MS-DOS 3.30, 5.00 | Licensed images, not redistributable | The DOS 3.x DPB/CDS layouts; DOS 5's list of lists | By hand, "as feasible" |
| Host unit tests | C (or a NASM-on-Linux harness) for pure logic: the format table, BPB checks, the FAT12/16 chain walk into extents, request-to-extent mapping | Edge cases that are slow to boot | M2, if the logic moves to C or a shared table |
| **nanite** (physical) | Floppy-less 8088-class machine with CF | Primary acceptance | M8 |
| XT / V20, physical | 83-key keyboard | Hotkey fallback, speed | M6/M8 |

Every QEMU test boots, runs one batch file of steps, then powers off
through QEMU's `isa-debug-exit` port. A hang fails with a timeout
rather than blocking CI. Step N's exit status goes in `RN.TXT` and its
output in `ON.TXT`, and both are checked on the host with mtools.
Critical errors would stop the batch at an Abort/Retry/Fail prompt, so
tests that expect one run under a helper that answers Fail
(`tests/wrtest.asm`, `tests/hostop.asm`). Test helpers live in `tests/`
and are never part of a release; VFDTRACE, an investigation tool for
users and developers, is in `tools/`.

## Host-side checks after every boot

- Read-only images are **byte-identical** to the originals (`cmp`).
- Every image keeps its **cluster chain** (`mshowfat` before and after).
- The host partition passes **`fsck.fat -n`**.
- From M7: writable images contain **exactly the intended changes**.
  Compare with a reference made by mtools doing the same operations on a
  copy, and run `fsck.fat` on the image itself. Images keep their length
  and allocation. Unrelated images and files are unchanged.

## By milestone

### M1: feasibility prototype (in CI now)

`tests/grdos.sh`, on GR-DOS 0.08:

- version and STATUS before install; the phantom A: fails before VFD;
- refusals: the image's own drive, a missing file, a bad size;
- MOUNT A: (phantom replaced), STATUS, `DIR`, `COPY`, `COPY` from a
  subdirectory;
- changing to a 360K and then a 720K image (different geometry, no stale
  FAT or directory);
- a fragmented image (7 extents) read correctly;
- a refused MOUNT keeps the current image; EJECT; MOUNT again;
- writes refused; the drive still works; an image change afterwards
  works;
- one drive only; bad usage;
- BPBs (D10): a DOS 1 160K disk with no BPB mounts and reads; a 1.44M
  disk whose BPB contradicts its size, and one whose BPB is damaged,
  are refused and the current disk stays;
- around DOS: with A: mounted and no floppy, a direct INT 13h read of
  drive 0 fails and INT 25h reaches VFD; VFDTRACE classifies both;
- separate boots for phantom B: and a new letter D: (end of DPB chain,
  NUMIO raised);
- lifetime protection facts (D9), two boots, about DOS rather than VFD:
  a file held open (deny write, deny all, compatibility) is deleted,
  renamed, truncated, opened for writing and made read-only without
  SHARE; with SHARE every one of those, and an FCB delete, is refused
  and the file is unchanged;
- VFDTRACE on a boot with a real floppy: IO.SYS reads, a direct read
  with its return address, INT 25h and INT 21h file calls counted;
- resident size from `MEM /PROGRAM`.

### M2: safe read-only image access

- The images of every standard size: 160K, 180K, 320K, 360K, 720K,
  1.2M, 1.44M, 2.88M, each with a boot-sector BPB; and DOS 1 disks of
  160K, 180K, 320K and 360K with none (standard BPB).
- Invalid images, each refused with nothing mounted: a wrong size, a
  zero length, a directory instead of a file; BPBs that contradict the
  size (total sectors, and a FAT/root layout larger than the disk); each
  field of the consistency check out of range; no BPB on a 720K+ size;
  no BPB on a 360K whose FAT does not start with the media byte.
- **Lifetime protection** (D9), with VFD keeping the image open: with
  SHARE, delete, FCB delete, rename, truncate, open for writing,
  attribute changes and COPY of a mounted image are all refused, from
  the prompt and from a program; the image is byte-identical and its
  cluster chain unchanged afterwards; after EJECT all of them work.
  Without SHARE, MOUNT is refused (the probe). A second MOUNT from a new
  VFD process, then that process exiting: the handle stays (owned by
  the resident PSP). Many mounts and ejects: no handles or SFT entries
  leak.
- **Direct BIOS access**: the VFDTRACE procedure ("Direct BIOS access"
  in design.md) on a Sierra installer, as soon as licensed media is
  available; the hybrid INT 13h decision recorded. Done for Silpheed in
  M1 (DOS access only; no hook needed).
- Fragmentation: 1, 2, 64 and 65 extents (refused). The host FAT12
  (small CF partition) and FAT16, below and above 32 MB (32-bit host
  sectors and DOS 4 "huge" requests).
- BIOS reads through the virtual drive via INT 25h (DOS absolute read).
- An 8086-only CPU (DOSBox-X booting GR-DOS).
- Unit tests of the extent mapping at extent and request boundaries.

### M3: A:/B: assignment

- No floppy: A: and B: phantom; mount both.
- One floppy: B: (alias) replaced; A: refused unless told to replace;
  the real A: still reads its own disk.
- Two floppies: both refused.
- A new letter below LASTDRIVE; at LASTDRIVE (refused).
- Unload restores the CDS, the DPB chain and NUMIO exactly. Compare the
  list of lists, CDS and DPB chain dumps before and after (a test helper
  that writes them to a file).
- No change to any other drive's CDS or DPB (the same dumps).
- MEM, CHKDSK and DIR on the virtual drive.

### M4: swapping, geometry, cache and media change

- Repeated swaps (20+) across geometries, each followed by DIR and a
  compare of a file's contents.
- A swap with a file open on the old disk: the documented behavior
  (and, if bit 11 and volume IDs are adopted, DOS's "insert volume"
  prompt).
- An image missing or replaced on the host between catalog and
  insertion: the drive ends up empty, with the reason in STATUS.
- An image modified on the host while mounted (size or first cluster
  changed): refused at insertion, never stale.
- A swap requested during a long read: it takes effect only after the
  request.

### M5: directory chooser

- A directory with 0, 1, 2, 64 and 65 images, sorted by name; non-image
  files skipped; the current disk highlighted.
- Arrows, PgUp/PgDn, Home/End, Enter and Esc, driven by injected
  keystrokes: QEMU's `sendkey` through the monitor, after a marker in
  the step's output.
- A deterministic "installer" test program: reads disk 1, asks for disk
  2 and waits in INT 16h, reads disk 2, and checks the contents. The
  harness injects the hotkey, arrows and Enter.
- REFRESH after adding an image on the host.

### M6: hotkey and screen restoration

- The screen, attributes, cursor position and shape, active page and
  keyboard flags are the same before and after the chooser. Compare
  QEMU `screendump`s, and video memory read by a helper.
- Held keys; the hotkey pressed during disk I/O, inside DOS, and inside
  the chooser.
- Unrelated keys reach the foreground program unchanged.
- Graphics mode: set mode 4/6/0Dh/12h/13h, press the hotkey, and check
  that video memory and the mode are unchanged and the program is
  unaffected.
- Configured hotkeys, and the 83-key fallback (F10).

### M7: read-write

- DOS file create, modify, delete and directory create on the virtual
  drive. The image is checked with `fsck.fat` and compared to an mtools
  reference.
- BIOS-level writes via INT 26h.
- Persistence across swap, eject and remount, and a reboot.
- Read-only image file → write protect; a read-only mount → write
  protect.
- A swap with dirty DOS buffers for the drive: refused or deferred, and
  never applied to the next image.
- Host write failures (fdimg16's `fault.asm` approach, with INT 13h
  faults injected on the host disk): errors reported, nothing written
  elsewhere.
- **Host coherence** (D11), each supported condition, on scratch
  images only:
  - S5: after a `--rw` MOUNT, the clean host buffers from the verify are
    gone (change a sector through VFD, read it through a fresh DOS
    handle after EJECT; and with many buffers, `BUFFERS=`, so they
    would otherwise survive);
  - S4: conflicting host access (open, COPY, delete, rename) refused
    while mounted writable;
  - S2: a stub driver-level layer in the host DPB, present at MOUNT:
    refused; installed after MOUNT: writes fail with write protect,
    reads go on, STATUS says why;
  - S3: a write-back INT 13h cache built for the test, and any freely
    redistributable cache: mixed DOS and VFD writes, then each image
    and the host compared with the reference after the cache flushes;
  - S1: an untested DOS version (faked version number): refused;
  - a mount without SHARE, on a read-only image, or with the image
    already open: refused;
  - no case writes to the image before the first DOS write to the
    virtual drive (the image is byte-identical after MOUNT and EJECT
    with no writes);
  - `fsck.fat` on the host after every case.
- The scratch-file diagnostic, against the stub configurations above:
  it reports the stub that hides writes, and changes nothing but its
  own scratch file.
- Unrelated images, files and host metadata unchanged; image length and
  allocation unchanged.

### M8: installers and hardware

- A Sierra multi-disk installer (licensed media, by hand) on nanite with
  virtual A: and hotkey swaps.
- Silpheed's installer against disposable writable working copies:
  `RESOURCE.CFG` written on disk 1, the disk 2 `PAUSE` answered with the
  chooser, the installed files identical to a real-floppy install; and
  the "3½ floppy" play mode traced with VFDTRACE.
- Memory footprint (MEM) and read throughput recorded; an XT/V20 run
  where possible.
- The VFDTRACE results from M2 confirmed on nanite.
