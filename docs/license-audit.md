# License audit (M1)

vfd16 is MIT-licensed. It may borrow code only from explicitly
permissive, MIT-compatible sources. It takes nothing copyleft (GPL,
LGPL, AGPL and the like) and vendors nothing whose license is unclear.
Source being available, or a program being freeware, is not a grant to
reuse its code.

**Result: vfd16 contains no third-party code.** `vfd.asm` and
`tests/wrtest.asm` are written for this project. `tests/mbr.asm` is
copied from the MIT-licensed fdimg16 by the same author (below). What
else was read informed the design only and is recorded here.

## SHSUFDRV

The issue asks for SHSUFDRV's source, license and revision to be
verified, and for its design to be studied.

### Provenance

| | |
|---|---|
| Upstream repository | <https://gitlab.com/FreeDOS/drivers/shsufdrv> (GitLab project 23204492, default branch `master`) |
| Revision examined | `2e02b1701cf30b30e8f6cd7a3880b0ed2f2015e5` (2026-11-04, "Bulk operation: Polish metadata, translations and other NLS updates") |
| Package version | SHSUFDRV 1.02 / SHSURDRV 1.11, 21 December 2005 (`APPINFO/SHSUFDRV.LSM`, `DOC/SHSUFDRV/README.TXT`) |
| Author | Jason Hood (`jadoxa@yahoo.com.au`); the LSM says "looking for a new maintainer" |
| Original site | `http://adoxa.altervista.org/shsufdrv/index.html` (earlier on geocities, now defunct) |
| FreeDOS help page | <https://help.fdos.org/en/hhstndrd/base/shsufdrv.htm> (by W. Spiegl, 2008; it says "SHSUFDRV is buggy!" and that in its example DIR shows garbage) |

Since 2005 the repository has changed only metadata and translations.
The source files' timestamps in `.timestamps` are all from 2005. The
SHA-256 of the files read at that revision:

    51e3c174ad07379d9f4428d85a3a0801cc799bfd8c89199fc2564e8d5d2fe0d4  DOC/SHSUFDRV/README.TXT
    b18bf4c77d37c514feddfb90f8ff9da54859ffc3024b21ca3792665c5c39231d  APPINFO/SHSUFDRV.LSM
    a0dace39c517b44bea95aeece56edcaf01708db78bafffd524c1d34c30b5021d  SOURCE/SHSUFDRV/SHSUFDRV.NSM
    9022dcb298925243760166b1143bdadf963142ef930af35423eff938b83189a2  SOURCE/SHSUFDRV/DRVON.NSM
    05eb107248d53dd13402d26f7a39073fa379c4a00551b0c1109d0195b3d261a9  SOURCE/SHSUFDRV/MAKEFILE
    f05577dbc0767b49e5d917c8d81415a467404918225d20502099abc7fab63957  SOURCE/SHSUFDRV/ZLIBCDRD.TXT

### License text

There is no license file. Every statement about terms there is:

- `README.TXT`: "Copyright 2005 Jason Hood" / "Freeware."
- `SHSUFDRV.LSM`: `Copying-policy: Freeware / source code available`
- `SHSUFDRV.NSM` header: author, dates and contact, with no license
  statement.
- The repository's `INDEX.md` (FreeDOS boilerplate): "Make sure to check
  all source code licenses, especially for any code you might reuse".

`ZLIBCDRD.LIB` / `ZLIBCDRD.TXT` (SHSURDRV's gzip support) is a patched
zlib 1.2.3, under zlib's own license. SHSUFDRV does not use it, and
neither does vfd16.

### Conclusion

"Freeware, source code available" grants no right to copy, modify or
redistribute the source. **No SHSUFDRV code, data, tables or structure
definitions are used in vfd16.** Its source was read only to learn its
design (below), as the issue asks. vfd16's driver is written from the
documented DOS device-driver interface and from the MS-DOS 4.00 source
(MIT; see below).

### What SHSUFDRV does, and does not do

From its README, its help page and a reading of `SHSUFDRV.NSM` at the
revision above:

- **Form.** An `.EXE` run from the command line (or as DEVLOD would
  load it). It links its device header into the device chain, builds a
  DPB per image with INT 21h AH=53h, links it at the end of DOS's DPB
  chain, and fills in the CDS entry of a free drive letter. It takes
  the letter named, or the first free one, but skips any letter whose
  CDS is in use (`FindAvailDrive`), so the next image moves to a later
  letter. It needs LASTDRIVE headroom and cannot take over an existing
  drive such as a phantom `A:`. `/U` unloads it.
- **Backing storage.** It keeps the image file **open** and reads and
  writes it **through DOS from inside the driver**: it saves DOS's
  swappable data area (SDA, INT 21h AX=5D06h) when InDOS is set, calls
  INT 21h AX=4200h/3Fh/40h, then restores the SDA. DR-DOS gets special
  handling. The file "should not be moved whilst it is active".
- **Media change.** None. Media check always answers "not changed", and
  the image is fixed for the life of the drive. The drive is
  non-removable, with media byte F8h.
- **Writes.** Off by default (`/W`). The author warns: "image and 'host'
  (the drive the image is on) corruption may occur", and "Todo: get
  write working".
- **Limitations.** 386 by default, with an 8086/286 build
  (`SHFDRV86.EXE`); 512-byte sectors; the first partition of a hard
  disk image only; not under Windows 9x; reads capped at 127 sectors a
  request; FORMAT can disable the drive (`DRVON` re-enables it).
- **Interactive swap.** None. There is no hotkey, chooser or command to
  change the image in a drive.

vfd16 rejects the DOS-within-DOS approach and does the rest differently
(see [design.md](design.md#backing-file-access)).

## Other sources consulted

| Source | License | Use in vfd16 |
|---|---|---|
| MS-DOS 4.00 source, as in [gr-dos/gr-dos](https://github.com/gr-dos/gr-dos) `v4.0/src` (`INC/DPB.INC`, `INC/CURDIR.INC`, `INC/SF.INC`, `DOS/FAT.ASM`, `DOS/MISC.ASM`, `DOS/MACRO.ASM`, `DOS/ISEARCH.ASM`, `BIOS/MSINIT.ASM`, `BIOS/SYSINIT1.ASM`, `BIOS/MSBIO1.ASM`) | MIT (Microsoft) | Read for the layouts of the DPB, CDS and SFT, and for how DOS handles media change, `FIND_DPB`/`InitCDS`, `$SETDPB`, `$DISK_RESET`, the request header and the floppy-less A:/B:. Offsets are used as facts of the interface; no code is copied. MIT would allow it anyway. |
| [gr-dos/fdimg16](https://github.com/gr-dos/fdimg16) `tests/mbr.asm`, and the structure of its `tests/grdos.sh` | MIT (same author) | `tests/mbr.asm` is copied, with attribution in its header. `tests/grdos.sh` follows the same approach. |
| [gr-dos/hello16](https://github.com/gr-dos/hello16) | MIT (same author) | Repository conventions, `LICENSE`, CI layout. |
| Ralf Brown's Interrupt List (as SHSUFDRV credits it) and general DOS documentation | Reference | Interface facts only (INT 2Fh AX=1216h/1220h, list of lists offsets). |
| QEMU, SeaBIOS, mtools, dosfstools, NASM | Various (GPL among them) | Build and test tools only. Nothing from them is in `VFD.COM`. |
| The GR-DOS 0.08 release floppy image | GR-DOS's (MIT) | Downloaded at test time to boot QEMU. Not redistributed here. |

## For later milestones

- Any code taken from elsewhere gets a row in this table, with its
  license and revision, in the same PR.
- FreeDOS components, the FreeDOS kernel included, are mostly GPL and
  are not to be used as a source of code.
- MS-DOS 1.25, 2.11 and 4.00 are MIT and may be read, or used with
  attribution.
