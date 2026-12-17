# vfd16

A virtual floppy drive for real-mode DOS, under the MIT license: raw
floppy image files on a hard disk or CF card served as a real `A:` or
`B:`, with a resident text-mode chooser to change the disk in the
drive while a program (an installer asking for disk 2) keeps running.
The plan is [issue #1](https://github.com/gr-dos/vfd16/issues/1).

**Status: M8, installers and other DOSes; hardware pending.** `VFD.COM` serves raw floppy images
as up to two drives, `A:` and `B:` included, read-only or (with
`--rw`) writable in place, protects each image on the host while it is
mounted, lists a directory of images and lets you change disks from a
chooser that a configurable hotkey pops up over a running text-mode
program, leaving its screen, cursor, page and keyboard state as they
were (the disk change checked, at a safe point, seen by DOS as a disk
change), and unloads, leaving DOS's drives as they were. Silpheed's
original installer runs from it to the end, its disk 2 chosen with the
hotkey, and it works on MS-DOS 3.30 and 5.00 as well as 4.00 (writable
mounts on 4.00 only). That is M8's software, verified in emulators.
M8's acceptance on real hardware, and with it the MVP's, is still to
come: Silpheed's install, a Sierra multi-disk installer and so the
primary acceptance test, has passed on phaistos (a V20, its floppy
drives disabled, GR-DOS 4.0, the disk changed with the hotkey) and on
nanite, where issue #1 asks for it. The rest of the procedure is still
to be recorded.
The procedure, and the table its results go in, are in
[`docs/hardware.md`](docs/hardware.md); until it has been followed,
M8 and the MVP stay open.

- [`docs/design.md`](docs/design.md): the design decision record. It
  covers the architectures compared, the one chosen and why, drive
  assignment, backing-file access without re-entering DOS, media change,
  the plan for writable media, and the blockers and open questions.
- [`docs/license-audit.md`](docs/license-audit.md): SHSUFDRV's
  provenance and license, and what else was consulted.
- [`docs/memory.md`](docs/memory.md): the measured footprint and an
  estimate for the MVP.
- [`docs/test-plan.md`](docs/test-plan.md): how each milestone is
  tested.
- [`docs/hardware.md`](docs/hardware.md): the steps for real machines
  (nanite, an XT), and their results.

## VFD.COM

`VFD.COM` is an 8086 `.COM` program, assembled with NASM. It needs DOS
3.10 or later, and **SHARE**, and has been tested on GR-DOS (MS-DOS
4.00), on an emulated 8086 too. The first `MOUNT` leaves it resident
(14,496 bytes) as a block device with two units:

    VFD MOUNT A: C:\IMAGES\KQ4         list a directory's images for the
                                        chooser, and put in the first
    VFD MOUNT B: C:\IMAGES\DISK2.IMG    put an image in B:
    VFD MOUNT A: C:\IMAGES\DISK3.IMG    change A:'s (another format is fine)
    VFD INSERT A: C:\IMAGES\DISK4.IMG   change it as the chooser does
    VFD REFRESH                         list the directory again
    VFD HOTKEY Ctrl+Shift+F5            make the chooser's hotkey another
    VFD EJECT A:                        empty the drive
    VFD STATUS                          what is in each drive
    VFD UNLOAD                          give the drives back to DOS
    VFD MOUNT A: C:\WORK\SILPHEED --rw  writable: the images chosen
                                        are written in place
    VFD MOUNT A: C:\IMAGES\DISK1.IMG --replace
                                        take a real floppy drive's place
    VFD --help, VFD --version

    A: is C:\IMAGES\KQ4\DISK1.IMG, 1440 sectors in 1 extents on C:, read-only
    A: chooses from 'C:\IMAGES\KQ4': 4 images, Ctrl+Alt+F12
    VFD installed, resident 12064 bytes

On a machine with no floppy drive it becomes `A:` and `B:`, taking the
place of the drives MS-DOS keeps for the missing floppies; beside a
single real `A:` it becomes `B:` (DOS's "drive B: is drive A:" alias).
A letter DOS has no drive for, below `LASTDRIVE`, also works. A real
floppy drive is taken only with `--replace`; no drive is taken while a
file is open on it (the "B: is A:" alias included); a hard disk, `SUBST`, `JOIN` or network drive never.
`UNLOAD` puts back everything VFD changed in DOS (the drive tables, the
chain of drives, the number of drives, INT 2Fh, 21h, 13h, 9, 15h and
16h) and frees its memory;
it refuses, changing nothing, while a file is open on a VFD drive, while
one is the current drive, or if another program has since hooked one of
those interrupts or changed DOS's drives. If DOS will not close an image, that
image stays in its drive and VFD stays installed, to try again; a
failure DOS reports once the drives are back is reported too. The image
may not be on a VFD drive itself (nor on a `SUBST` of one). The image
must be a standard floppy size (160K to 2.88M), with a boot-sector BPB
that matches its size (or a DOS 1 disk with none), on a local FAT12 or
FAT16 disk with 512-byte sectors (of any size).

While an image is mounted, VFD keeps it open so that nothing can delete,
rename, truncate or change it through DOS, which would let DOS give its
clusters to another file. That needs SHARE (load it first; it takes
about 6 KB), and `MOUNT` refuses without it. The image can't even be
copied while it is mounted: `EJECT` it first. Tools that write the disk
below DOS (CHKDSK /F, defragmenters, disk editors) must not be run while
an image is mounted. It may be fragmented, in up to 64 pieces.
Without `--rw`, writes fail with "write protect". `CHKDSK` (without
`/F`) works on a VFD drive.

### Writable images

`MOUNT ... --rw` makes the drive writable, for every image put in it
(by `MOUNT`, `INSERT` or the chooser, which then says `read-write` on
its bottom line, as `STATUS` does). To make a drive that holds an
image read-only writable, `EJECT` it first: VFD's own hold on the image
keeps it from being opened to write. **Use working copies** of images
you care about: writes go to the image file in place. DOS's file
operations and absolute writes (INT 26h) on the drive go to the
image's own sectors, through the host drive's driver, as reads do;
nothing is ever allocated or extended, so the image keeps its size and
its place on the host disk. A write is done when the host's driver
returns it (a disk cache with delayed writes holds it until it flushes,
as for any file). There is no protection against power loss in the
middle of a write: the image is then like a floppy pulled out
mid-write.

Before a writable drive's disk changes (the chooser, `INSERT`,
`MOUNT`, `EJECT`, `UNLOAD`), VFD has DOS write what it still holds for
the drive to the image in it, so that nothing meant for one disk lands
on the next. A file left open on the drive to write makes VFD ask
first: a program writing through it after the change would write to
the next disk, which can damage its image. Some installers keep one
open while they ask for the next disk, harmlessly (DOS updates the
file's directory entry at the close only on a disk that has it), and
a floppy's change would go on, so the change is yours to allow: the
chooser asks "Change the disk anyway?" (Y yes; N, Esc or Enter no,
back to the list), and `MOUNT`, `INSERT` and `EJECT` ask "(y/N)" on
their standard input, or go on without asking with `--force`. A change
made with such files open is reported ("A: changed its disk with files
open for writing on it"); one not allowed leaves the disk in the
drive. A written image gets the date and
time it was taken out; if DOS will not set them, the change still
happens (what was written is on the disk), and VFD says so: `EJECT`,
`MOUNT` and `UNLOAD` with status 2, `INSERT` and `STATUS` for a change
made by an insertion.

Writable mounts are allowed only where VFD can be sure that nothing
else holds a copy of the image's sectors (design.md, D11): DOS 4.00 (as
tested; other versions are refused), the host drive served by IO.SYS's
own driver (not one a cache, compressor or disk manager has put in its
place; checked again before every write: if one appears, writes fail
with "write protect" and `STATUS` says why), SHARE, an image file
that is not read-only, and a host disk with no cross-linked files: VFD
checks that no other file or directory shares the image's clusters
(it reads the disk's FAT and every directory, at each `--rw` mount and
disk change; run CHKDSK if it refuses). Caches that hook INT 13h,
below IO.SYS, are fine.

### The chooser

`MOUNT` of a directory lists the images in it, at the prompt: every
file of a standard floppy size (160K to 2.88M), by name, 64 at most
(more are counted, not listed; hidden files and subdirectories are not
looked at). It puts the first in the drive. Then, in any program
running in a text mode, **Ctrl+Alt+F12** (Ctrl+Alt+F10 on a keyboard
without F12) opens the chooser over it:

    += VFD A: C:\IMAGES\KQ4 =================+
    | * DISK1    IMG   1.44M                 |
    |   DISK2    IMG   1.44M                 |   (the selected line in
    |   DISK3    IMG   1.44M                 |    reverse video; * the
    |   DISK4    IMG   1.44M                 |    image in the drive)
    += read-only = ^v Enter Esc =============+

Up, Down, PgUp, PgDn, Home and End move; **Enter** changes the disk, and
**Esc** leaves it as it is. The screen under the chooser, the cursor,
the active page and the keyboard's state are put back as they were:
keys typed before the hotkey wait for the program (the chooser reads
only keys typed at it), and Caps, Num, Scroll Lock and Insert pressed
in it are undone. If the BIOS's keyboard buffer is not one VFD can be
sure of (design.md, "Keyboard state"), or holds more than 32 keys, the
chooser does not open and nothing is touched. The chooser reads only what `MOUNT` listed
and does no disk I/O: Enter records the image, which goes in as
`INSERT`'s does, at the program's next DOS call, checked then. It opens
when the program next reads or checks the keyboard, as an installer
waiting for "insert disk 2" does; a program that never does (one that
reads the keyboard's port itself) never shows it. In a graphics mode the
hotkey does nothing, as on a screen or page too small for the chooser.
On a machine whose BIOS does not offer the keyboard intercept (INT 15h
AH=4Fh) and that is not an IBM PC or XT, there is no hotkey (MOUNT and
STATUS say so): VFD does not risk losing keys. A directory that cannot
be read to its end is refused, and `REFRESH` then keeps the list it
had. Only one directory is listed at a time, for the
drive it was mounted on. `REFRESH` lists it again, after images are
added or removed on the host.

`VFD HOTKEY` says the hotkey; `VFD HOTKEY combination` makes it
another, until `UNLOAD` (put it after the first `MOUNT` in
`AUTOEXEC.BAT`). A combination is modifiers and one key joined by `+`,
in any case: **Ctrl**, **Alt** and **Shift** (either), Ctrl or Alt at
least, so that ordinary typing is never taken, and one of **F1–F12**,
**A–Z** or **0–9**: `Ctrl+Shift+F5`, `Alt+V`, `Ctrl+Alt+0`. The
modifiers must be down exactly as given. There is only ever one
hotkey; the old one goes back to programs. Avoid KEYB's Ctrl+Alt+F1
and F2, and keys the program itself uses; F11 and F12 need an
enhanced (101-key) keyboard, and the default is Ctrl+Alt+F10 when the
BIOS reports none. Many BIOSes don't report one that is there: if your
keyboard has F12, `VFD HOTKEY Ctrl+Alt+F12` may work anyway (VFD
says to go back to F10 if it does nothing).

### Changing disks

`INSERT` is how the chooser changes disks, and works from the prompt
too: VFD only records the image, then puts it in at the next
*safe point*, the start of the next DOS call made while DOS is idle
(at the prompt, right away). There it opens and holds the image, checks
it as `MOUNT` does, SHARE included (but for a spot check of each piece
instead of a compare of every sector, so a change is quick), and the
drive reports a
changed disk, so DOS rereads it, whatever its format. A missing or
damaged image leaves the drive empty, and `STATUS` says why:

    A: is empty: cannot open 'C:\IMAGES\GONE.IMG'

A program can ask for the same through INT 2Fh (AX=D601h, BL = the
drive, DS:SI = the image's full name), even from an interrupt handler,
cancel it (AX=D602h) or ask how it stands (AX=D603h; design.md,
"Catalog"); a read in progress always finishes from the disk it started
on. A file left open on the old disk reads the new one, as with a real
floppy. If DOS will not close an image VFD is done with, VFD keeps its
handle, tries again at the next change, and refuses to change a drive
until it can: `STATUS` says so.

Exit status: 0 done, 1 bad usage, 2 the operation failed. Every message
goes to standard output.

## Building and testing

Everything is built and tested on Linux with GNU make, as in
[hello16](https://github.com/gr-dos/hello16):

    make         # vfd.com, build/vfdtrace.com and build/vfdbench.com
    make test    # tests/grdos.sh: VFD on GR-DOS, in QEMU and DOSBox-X
    make clean

`make test` needs `nasm`, `qemu-system-i386`, `dosbox-x`, `mtools`,
`dosfstools` (`mkfs.fat`, `fsck.fat`), `python3` and `curl` (`DOSBOX=none` skips
the 8086 boot). It downloads the GR-DOS 0.08
release floppy once into `build/grdos`, checked by SHA-256. It installs
GR-DOS on a hard disk image, then boots that disk with **no floppy
drive attached**, through SeaBIOS, GR-DOS's IO.SYS and kernel. It does
not use DOSBox-X's built-in DOS, which has no CDS, DPBs or device
drivers to test against. On that boot, and on others from copies of the
same disk, it checks:

- `A:`, which GR-DOS has but cannot read, becomes the image's drive;
- `DIR`, `COPY` (including from a subdirectory), and changing images of
  different formats (1.44M, 360K, 720K);
- an image stored in 7 pieces on `C:`;
- refused mounts (no file, a bad size, a BPB that contradicts the size
  or is damaged, each way, the image's own drive), `EJECT`, and mounting
  again afterwards;
- every standard size, and DOS 1 disks with no BPB, read sector by
  sector through INT 25h and compared;
- images in exactly 1, 2, 7 and 64 pieces read the same way, and 65
  pieces refused;
- images on a FAT12 disk, and on a FAT16 disk bigger than 32 MB past its
  first 65536 sectors;
- the image protected while mounted (delete, rename, truncate, writes,
  attribute changes, COPY), freed by `EJECT` or another `MOUNT`, no
  handle leaked by 40 mounts, and `MOUNT` refused without SHARE, or
  when SHARE's presence is faked;
- images whose chain in the host's FAT is damaged (loops, wrong or early
  ends, FAT copies that disagree), and BPBs whose FATs can't hold their
  clusters, refused;
- critical errors during `MOUNT`, even ones that can only be ignored:
  nothing changes;
- writes refused, with the drive still usable and still changeable
  afterwards;
- with separate boots, `B:` and the new letter `D:`, each with `E:`
  (the last letter) as a second drive and `F:` refused;
- `A:` and `B:` at once with no floppy drive; `B:` beside one real
  floppy, and `A:` refused there but taken with `--replace`; both real
  floppies of two refused, and `B:` taken with `--replace`; `CHKDSK` and
  `MEM` on the virtual drives;
- `UNLOAD`: DOS's drive tables byte-identical to before (`DOSDUMP`), no
  buffer left holding a VFD drive's sectors (`BUFS`), the real floppy
  reading its own disk again, `VFD` reinstalling afterwards; refused with
  a file open, on the current drive, or with INT 2Fh hooked after VFD;
  failed closes and frees (`FAULT`) leaving VFD installed or reported;
- `INSERT`: 24 disk changes across all eight standard formats, each
  checked with `DIR` and a compared `COPY`; missing and damaged images
  leaving the drive empty with the reason in `STATUS`; an image
  overwritten on the host between changes read as it is now; a change
  asked for in the middle of a read (`MIDSWAP`), which finishes from the
  old disk; a file open on the old disk; closes DOS fails, once or every
  time, with every handle kept until closed; SHARE checked at every
  change; FAT copies compared exactly;
- the insertion call and its safe point (`VFDX`): each condition that
  defers it, the caller's flags, registers, PSP, extended error and
  INT 23h/24h kept, a cancelled insertion;
- the chooser, typed at as a person would (QEMU's keyboard, through
  its monitor: `tests/keys.py`) while a program waits for a key: a
  directory of 65 images (64 listed, by name, though written in reverse
  order), one among other files, and one with none; the list on the
  screen, the image in the drive marked and selected, scrolling; every
  key; Esc changing nothing; an installer reading disk 1, choosing disk
  2 and reading it; the screen and cursor put back; `REFRESH`; the
  hotkey held down; a graphics mode, and screens or pages the chooser
  does not fit, left untouched; a keyboard TSR beneath VFD getting
  every call with the caller's flags and registers; keys, extended ones
  too, read as without VFD; an image put in by a lowercase name marked;
  a directory that cannot be read changing nothing; no hotkey on a BIOS
  that does not offer the keyboard intercept;
- the hotkey (M6): `HOTKEY` showing, refusing and changing it, the old
  one then reaching the program, the new one only with its exact
  modifiers, a letter, a hotkey held while its modifier is let go;
  every key name; keys typed ahead kept for the program, toggles put
  back and the lock keys working after; the chooser on page 1, in 40
  columns and 50 rows, with the screen, cursor, video state and toggles
  kept; the BIOS's keyboard buffer made odd, too small, misplaced or
  too full (the chooser declining, nothing changed) or wrapped, full
  and extended (the keys kept), and keys arriving as the chooser
  closes coming after those typed ahead;
- an image on a VFD drive (directly or through `SUBST`) refused; the
  single-drive alias `B:` refused with a file open through it; BPBs with
  a geometry not the format's refused;
- what an open file is protected from on the host, with and without
  SHARE (the facts design.md's D9 builds on);
- the same disk booted in DOSBox-X as an **8086**, mounting, reading and
  refusing as on QEMU;
- `VFDTRACE`, on a boot with a real floppy, telling DOS's disk access
  from a program's direct BIOS calls;
- that the images are byte-for-byte unchanged, that they keep their
  clusters, and that `C:` passes `fsck.fat`;
- the resident size, as `MEM /PROGRAM` reports it.

## Conventions

As in [hello16](https://github.com/gr-dos/hello16#conventions):

- **`main` is protected.** It changes only by merging a pull request.
  The `test` check from `ci.yml` must pass, administrators included
  (`enforce_admins`), and force pushes and deletion are disallowed.
- **CI must pass before merging.** `.github/workflows/ci.yml` builds and
  runs `make test` on every pull request and every push to `main`.
- **`VERSION`** holds the version, MS-DOS style (`0.01`, `0.02`, ...),
  printed by `--version`.

- **Releases.** `.github/workflows/release.yml` runs on every push to
  `main`. If `VERSION` names a version with no tag yet, it builds and
  tests that commit, tags it `v<VERSION>` and publishes a release with
  `vfd.com`, `vfdtrace.com`, `vfdbench.com` and their `SHA256SUMS`. So
  to release, raise `VERSION` in a pull request. GR-DOS's full
  distribution picks up `vfd.com` from the release through its
  `dist16` (gr-dos/gr-dos, `docs/dist16.md`), pinned in its lock.

## Files

- `vfd.asm`: `VFD.COM`
- `Makefile`: build and test
- `VERSION`: the version, compiled in
- `tests/grdos.sh`: the tests, on GR-DOS in QEMU
- `tests/harness.sh`: what the test scripts share (the GR-DOS release,
  the checks, the disks, the boots)
- `tests/silpheed.sh`: Silpheed's installer on VFD against a floppy's,
  by hand (`tests/silpheed.sh DISK1.IMG DISK2.IMG`: licensed disks, not
  in this repository)
- `tests/otherdos.sh`: VFD on MS-DOS 3.30 and 5.00, by hand
  (`tests/otherdos.sh 330 DISK01.IMG DISK02.IMG`, or `500` with 5.00's
  setup disks 1 and 3); `tests/szdd.py` expands 5.00's compressed files
- `tools/vfdtrace.asm`: `VFDTRACE.COM`, which shows how a program
  reaches the floppy (DOS, or the BIOS directly): run an installer with
  it, then `VFDTRACE DUMP`
- `tools/vfdbench.asm`: `VFDBENCH.COM`, which times reading a whole
  drive (`VFDBENCH A: 5`)
- `tests/wrtest.asm`: test helper that tries to write with critical
  errors failed
- `tests/hold.asm`, `tests/hostop.asm`: test helpers that hold a file
  open, resident, and try one operation on it
- `tests/bios13.asm`: test helper that reads drive 0 through INT 13h and
  INT 25h
- `tests/rdsecs.asm`: test helper that reads a whole drive through INT
  25h into a file
- `tests/fault.asm`: test helper that makes DOS misbehave (fakes SHARE
  or its absence, refuses an open, raises critical errors, also at a
  disk reset, fails closes or a free, calls DOS from inside a BIOS disk
  call) and records the flags DOS is called with
- `tests/fatpoke.py`: test helper that damages a file's chain in a FAT
  (or makes its copies differ)
- `tests/dosdump.asm`: test helper that writes DOS's drive tables
  (list of lists, CDS, DPB chain, INT 2Fh) to a file
- `tests/bufs.asm`: test helper that counts DOS's buffers holding a
  drive's sectors
- `tests/midswap.asm`: test helper that asks VFD for another disk in
  the middle of a long read
- `tests/fg.asm`: test helper that waits for a key as an installer does
  (in a text or graphics mode), and says whether its screen was kept
- `tests/kbspy.asm`: test helper, a keyboard TSR loaded beneath VFD
  that checks the calls VFD passes on, and can make the BIOS deny the
  keyboard intercept or a directory search fail
- `tests/keys.py`: test helper that types at QEMU and reads its screen
- `tests/vfdx.asm`: test helper that drives VFD's INT 2Fh calls and its
  safe point directly, and makes a request of VFD's driver from inside
  one
- `tests/dirty.asm`, `tests/wrsecs.asm`, `tests/wfail.asm`,
  `tests/drvstub.asm`, `tests/wbcache.asm`, `tests/pwrite.asm`,
  `tests/stacks.asm`, `tests/xlink.py`, `tests/pwplan.py`: M7's test
  helpers for writable mounts (see each file's header)
- `tests/ask.asm`, `tests/rundirty.asm`, `tests/lowmem.asm`,
  `tests/kbflag.asm`: test helpers that print VFD's query for a drive,
  run a command while a file is open to write and a buffer of DOS's is
  dirty, run a program with little memory free, and clear or set the
  BIOS's "enhanced keyboard" flag
- `tests/mbr.asm`: the tests' master boot record (from
  [fdimg16](https://github.com/gr-dos/fdimg16))
- `docs/`: the design, license audit, memory and test plan
- `.github/workflows/ci.yml`: build and test on PRs and pushes to
  `main`
- `.github/workflows/release.yml`: on a push to `main` with a new
  `VERSION`, build, test, tag and publish the release

## License

MIT. See `LICENSE`.
