# vfd16

A virtual floppy drive for real-mode DOS, under the MIT license: raw
floppy image files on a hard disk or CF card served as a real `A:` or
`B:`, with a resident text-mode chooser to change the disk in the
drive while a program (an installer asking for disk 2) keeps running.
The plan is [issue #1](https://github.com/gr-dos/vfd16/issues/1).

**Status: M2, safe read-only image access.** `VFD.COM` serves a raw
floppy image as a read-only drive, and protects the image on the host
while it is mounted. The disk chooser, hotkey and writable media are
milestones M3 to M8, so it is not yet the tool the issue asks for:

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

## VFD.COM

`VFD.COM` is an 8086 `.COM` program, assembled with NASM. It needs DOS
3.10 or later, and **SHARE**, and has been tested on GR-DOS (MS-DOS
4.00), on an emulated 8086 too. The first `MOUNT` leaves it resident
(2,160 bytes) as a read-only block device:

    VFD MOUNT A: C:\IMAGES\DISK1.IMG    put an image in A:
    VFD MOUNT A: C:\IMAGES\DISK2.IMG    change it (another format is fine)
    VFD EJECT A:                        empty the drive
    VFD STATUS                          what is in the drive
    VFD --help, VFD --version

    A: is C:\IMAGES\DISK1.IMG, 2880 sectors in 1 extents on C:, read-only
    VFD installed, resident 2160 bytes

On a machine with no floppy drive it becomes `A:` (or `B:`), taking the
place of the drive MS-DOS keeps for the missing floppy. A letter DOS has
no drive for also works. It refuses any other drive DOS uses. The image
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
Writes fail with "write protect". It serves one drive. It has no hotkey,
chooser or unload yet: those are milestones M2 to M8.

Exit status: 0 done, 1 bad usage, 2 the operation failed. Every message
goes to standard output.

## Building and testing

Everything is built and tested on Linux with GNU make, as in
[hello16](https://github.com/gr-dos/hello16):

    make         # vfd.com and build/vfdtrace.com, with NASM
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
- with separate boots, `B:` and the new letter `D:`;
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

There is no release workflow yet. Packaging for GR-DOS is post-MVP.

## Files

- `vfd.asm`: `VFD.COM`
- `Makefile`: build and test
- `VERSION`: the version, compiled in
- `tests/grdos.sh`: the tests, on GR-DOS in QEMU
- `tools/vfdtrace.asm`: `VFDTRACE.COM`, which shows how a program
  reaches the floppy (DOS, or the BIOS directly): run an installer with
  it, then `VFDTRACE DUMP`
- `tests/wrtest.asm`: test helper that tries to write with critical
  errors failed
- `tests/hold.asm`, `tests/hostop.asm`: test helpers that hold a file
  open, resident, and try one operation on it
- `tests/bios13.asm`: test helper that reads drive 0 through INT 13h and
  INT 25h
- `tests/rdsecs.asm`: test helper that reads a whole drive through INT
  25h into a file
- `tests/fault.asm`: test helper that makes DOS misbehave (fakes SHARE,
  refuses an open, raises critical errors)
- `tests/fatpoke.py`: test helper that damages a file's chain in a FAT
- `tests/mbr.asm`: the tests' master boot record (from
  [fdimg16](https://github.com/gr-dos/fdimg16))
- `docs/`: the design, license audit, memory and test plan
- `.github/workflows/ci.yml`: build and test on PRs and pushes to
  `main`

## License

MIT. See `LICENSE`.
