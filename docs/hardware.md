# VFD on hardware: the M8 procedure

What emulation cannot show, checked by hand on real machines: **nanite**
(floppy-less, 8088-class, CompactFlash), and an XT or V20 machine where
there is one. Each step says what to record; put the results in the
"Results" table at the end, and the answers to the open questions in
design.md's table of open questions.

**Only part of it has been done** (on phaistos, a V20 machine, and
nanite: see "Results"). M8's
software is done and verified in emulators; M8's acceptance, and the
MVP's, need this procedure followed and its results recorded (the
primary acceptance test, a Sierra multi-disk installer, is step 5:
Silpheed's, step 4, is one; issue #1 asks for it on nanite).
Until then neither is complete, in the issue's milestones or in any
release's notes.

Everything here is read-only for the host except the steps marked
**writes**, which use working copies. Keep the originals elsewhere.

## What to take

On the machine's C: (CF), in `C:\VFD`:

- `VFD.COM` (`make`), `VFDTRACE.COM` and `VFDBENCH.COM` (`build/`);
- SHARE from the machine's own DOS (`SHARE.EXE`);
- `C:\VFD\IMG\`: two or three ordinary images (one 1.44M, one 720K,
  one 360K), copies;
- `C:\VFD\SILPH\`: working copies of Silpheed's two disks (the ones
  `tests/silpheed.sh` checks the hashes of);
- for step 5, Silpheed's disks serve (Sierra's own two-disk
  installer); another Sierra multi-disk installer's images, copies, in
  a directory of their own (`C:\VFD\SIERRA\`), if there is one.

## 1. The machine as VFD sees it

1. `VER`, and `MEM /C` (DOS 4 or later) or `CHKDSK` (earlier): the DOS
   and free memory. **Record** both.
2. `SHARE`. If the DOS has none, or it will not load, MOUNT is refused
   ("file sharing is not enforced: load SHARE first"): **record** that,
   and stop (design.md, D9).
3. `VFD MOUNT A: C:\VFD\IMG\DISK1.IMG`. On a machine with no floppy
   drive A: is a phantom and VFD takes it without `--replace`.
   **Record** what it says. If it is refused as a real floppy drive,
   record the message and the BIOS's equipment word (DEBUG: `D 40:10
   L2`): this is design.md's Q1.
4. `DIR A:`, `COPY A:\*.* C:\VFD\OUT\`, then `FC /B` against the same
   files copied from the image on a PC (or `COMP`). **Record** OK or
   the difference.
5. `VFD`: **record** the line ("A: is ..., N sectors in E extents on
   C:"). E is how fragmented the copy is on the CF; for each image
   used below, record E (design.md: the 64-extent cap).
6. `MEM /C` again: VFD's size should be 14,512 bytes, its 14,496 and
   the block's 16-byte header (`MEM /PROGRAM` shows `0038A0`, 14,496,
   without it). **Record** it.

## 2. Speed

`VFDBENCH A: 5`, then `VFDBENCH C:` (and `VFDBENCH B:` on a machine
with a real floppy drive, with a disk in it). **Record** the three lines.
VFD's A: should read at close to the CF's rate, since each request is
one call to the host driver.

## 3. The chooser and the keyboard

1. `VFD MOUNT A: C:\VFD\IMG` (the directory). Then at the prompt type
   `DIR A:` but do not press Enter; press **Ctrl+Alt+F12** (Ctrl+Alt+F10
   on an 84-key keyboard, which has no F12; MOUNT says which). The
   chooser opens; choose another image with the arrows and Enter.
   Press Enter: DIR shows the new disk. **Record** it working, and how
   long the hotkey takes to open the chooser.
2. On an **XT** (no AH=4Fh keyboard intercept): MOUNT says whether there
   is a hotkey. **Record** what it says, and whether the hotkey opens
   the chooser (design.md: "The XT path is not tested").
3. With Caps Lock on, open and close the chooser: Caps Lock is still on
   and its light still lit. Then Num Lock, Scroll Lock and Insert.
   **Record** the lights (design.md: "Physical lights ... are M8's to
   check on hardware").
4. In a graphics program (any game in CGA or EGA mode), press the
   hotkey: nothing on the screen may change, and the program goes on.
   **Record** it.

## 4. Silpheed (writes, working copies)

The same as `tests/silpheed.sh`, by hand:

1. `VFD MOUNT A: C:\VFD\SILPH --rw`. `A:` `INSTALL`. EGA (or the
   machine's adapter), its sound, no joystick, HARD DISK, `C`, Enter.
2. At "Please insert the disk labeled "Disk 2"": Ctrl+Alt+F12, Down,
   Enter. The chooser asks "Change the disk anyway?" (files are open
   for writing on disk 1): Y. Then any key. The install goes on to "To
   run SILPHEED".
3. `VFD`: it says "A: changed its disk with files open for writing on
   it" (INSTALL.EXE keeps RESOURCE.CFG open: design.md, "Writable
   media", item 1). `VFD UNLOAD`.
4. `CD \SIERRA`, `SILPHEED`: the game starts. **Record** it.
5. On a PC, check the working copies: disk 2 byte-identical to the
   original, disk 1 different only in `RESOURCE.CFG`'s directory
   sector and data (`tests/silpheed.sh` has the comparison; `cmp -l`
   shows the sectors).

**The "3½ floppy" play mode, traced** (left over from M1):

1. `VFDTRACE ON`, `VFD MOUNT A: C:\VFD\SILPH --rw`, `A:`, `INSTALL`, and
   choose **3 1/2 FLOPPY** instead of HARD DISK.
2. `A:`, `SIERRA` (from disk 1). Play past the copy protection (the
   manual's lookup), and when the game asks for disk 2, use the
   chooser. Play a little, then quit.
3. `VFDTRACE DUMP > C:\VFD\TRACE.TXT`. **Record** the INT 13h counts:
   direct calls (not from IO.SYS) must be 0, as in M1's install trace;
   any direct call means the hybrid INT 13h hook (design.md, "Direct
   BIOS access").

## 5. A Sierra multi-disk installer (writes, working copies)

The primary acceptance (issue #1): an unmodified multi-disk text-mode
installer, from VFD's A:, with the hotkey for each disk, on nanite.
Silpheed's install (step 4) is one: a Sierra installer, two disks, its
disk 2 chosen with the hotkey. Another, if there is one, the same way:

1. `VFDTRACE ON`. `VFD MOUNT A: C:\VFD\SIERRA` (add `--rw` if the
   installer writes to its disk, as Silpheed's does).
2. `A:`, then the installer (`INSTALL`). Answer it; at each "insert
   disk N", the hotkey, the disk, Enter, then the installer's key.
3. Let it finish; run the game.
4. `VFDTRACE DUMP > C:\VFD\TRACE2.TXT`. **Record**: the installer's
   name and version, the disks, the swaps, the result, and the direct
   INT 13h count (0 expected).
5. On a PC: the read-only disks byte-identical to their originals; for
   a `--rw` mount, what changed.

## 6. Other DOS configurations

1. A disk cache that hooks INT 13h (SMARTDRV from DOS 5 or later, or
   any): `--rw` mounts work and the written files read back after a
   reboot. **Record** the cache and the result.
2. A cache or compressor that replaces the hard disk's driver: `--rw`
   is refused ("needs the host drive on IO.SYS's own driver"; design.md,
   D11 S2). **Record** what is refused.

## Results

| Step | Machine | DOS | Result | Date |
|---|---|---|---|---|
| 1.1 DOS, free memory | | | | |
| 1.2 SHARE | phaistos (V20) | GR-DOS 4.0 | MOUNT refused until SHARE was loaded ("load SHARE first"), as designed; works once it is | 2026-12-16 |
| 1.3 A: taken (phantom?) | phaistos (V20), floppy drives disabled | GR-DOS 4.0 | MOUNT works | 2026-12-16 |
| 1.4 DIR, COPY, FC | | | | |
| 1.5 extents of each image | | | | |
| 1.6 VFD's size (MEM) | nanite | GR-DOS 4.0 | `MEM /C`: 14,512, as in QEMU (14,496 and the 16-byte header) | 2026-12-16 |
| 2 VFDBENCH A:, C:, B: | | | | |
| 3.1 chooser at the prompt | | | | |
| 3.2 XT hotkey | | | | |
| 3.x default hotkey | phaistos (V20) | GR-DOS 4.0 | Ctrl+Alt+F10 (the keyboard has F12, but the BIOS does not report an enhanced keyboard, so VFD chose F10); after `VFD HOTKEY Ctrl+Alt+F12` (which warns of no enhanced keyboard), Ctrl+Alt+F12 works; byte at 40:96 not recorded | 2026-12-16 |
| 3.3 lock lights | | | | |
| 3.4 graphics mode | | | | |
| 4 Silpheed install, game | phaistos (V20) | GR-DOS 4.0 | With `--rw`: the chooser's disk 2, its open-files question answered Y; the install finishes, `VFD` reports the change with files open, the game plays. Without `--rw` the install fails (it writes RESOURCE.CFG to disk 1: expected). Working copies not yet checked on a PC (4.5) | 2026-12-16 |
| 4 Silpheed 3½ trace | | | | |
| 5 Sierra installer | phaistos (V20) | GR-DOS 4.0 | Silpheed's (step 4): passed. VFDTRACE's direct INT 13h count not recorded | 2026-12-16 |
| 5 Sierra installer | nanite | GR-DOS 4.0 | Silpheed's (step 4): passed: disk 2 chosen with the hotkey, the install finishes, the game plays. VFDTRACE's direct INT 13h count not recorded | 2026-12-16 |
| 6 caches | | | | |
