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
| GR-DOS, QEMU, one floppy | Same, with one floppy drive attached | B: beside a physical A:; refusing A:; the single-drive alias | Yes (M3 on) |
| GR-DOS, QEMU, two floppies | Same, with two | Refusing both; an explicit replace option | Yes (M3 on) |
| **GR-DOS on DOSBox-X's emulated 8086** (the same hard disk booted with `boot c:`, `cputype=8086`, ended by `-time-limit`) | Real DOS on an 8086-only CPU | Proves no 186+ instruction slips in. NASM's `cpu 8086` also enforces this when assembling. Its BIOS reports a floppy drive, so D: is used | Yes (M2 on) |
| GR-DOS, QEMU, a second hard disk | D: as a FAT12 disk, or as a FAT16 disk above 32 MB | The host filesystems VFD supports | Yes (M2 on) |
| MS-DOS 3.30, 5.00 | Licensed images, not redistributable | The DOS 3.x DPB/CDS layouts; DOS 5's list of lists | By hand, "as feasible" |
| Host unit tests | C (or a NASM-on-Linux harness) for pure logic | Edge cases that are slow to boot | Not needed so far: the logic stayed in assembly, and the boots are fast (the whole suite takes about two minutes). The request-to-extent mapping is tested in DOS instead, by reading every sector through INT 25h in runs that start and end everywhere |
| **nanite** (physical) | Floppy-less 8088-class machine with CF | Primary acceptance | M8 |
| XT / V20, physical | 83-key keyboard | Hotkey fallback, speed | M8 |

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

### M2: safe read-only image access (in CI now)

`tests/grdos.sh`, besides M1's steps:

- **Every standard size** (160K, 180K, 320K, 360K, 720K, 1.2M, 1.44M,
  2.88M, each with a boot-sector BPB) and **DOS 1 disks** of 160K,
  180K, 320K and 360K with none: mounted, every sector read through INT
  25h and compared with the image, a file copied.
- **Invalid images**, each refused with the disk in the drive kept: a
  wrong size, zero length, a directory; a BPB with each consistency
  field out of range (sectors per cluster, reserved sectors, FATs, root
  entries none or not whole sectors, media byte, FAT sectors none or
  more than the disk) or contradicting the size; a media byte F5h; FATs
  too small for the clusters; too many clusters for FAT12; no BPB on a
  720K disk; no BPB on a 360K disk whose FAT does not start with its
  media byte.
- **Damaged host chains** (`tests/fatpoke.py`), on a FAT12 and a FAT16
  second disk: the end of the image's chain replaced by free, reserved
  (1, FFF0h), bad, its first cluster, or a spare cluster that then
  ends; a loop in the middle; an early end; a second FAT that differs.
  Each refused, the good image in the drive kept and read whole.
- **Faults** (`tests/fault.asm`, resident, hooking INT 21h and INT 2Fh):
  SHARE's installation check answered without SHARE, an open refused
  with "access denied" without DOS seeing it, both, with and without
  SHARE: never a mount. A critical error in MOUNT's reads that may only
  be ignored, and one that may be failed: refused, with nothing
  installed and the image not left open, or with the image in the drive
  kept, still protected, and the refused one free.
- **Lifetime protection** (D9), with VFD holding an image: delete, FCB
  delete, rename, truncate, open for writing, attribute change and
  COPY's open (HOSTOP O; COPY itself would stop at the critical error
  prompt) are all refused, and the images are byte-identical
  afterwards. A second MOUNT, from a new VFD process that exits, leaves
  the new image protected and frees the old one; EJECT frees it; 40
  MOUNTs in a row leak no handle. Without SHARE, MOUNT is refused and
  VFD does not go resident.
- **Fragmentation**: images in exactly 1, 2, 7 and 64 pieces (checked
  on the host first), every sector read through INT 25h in runs of 1 to
  19 sectors and compared; 65 pieces refused; a sector past the end not
  found.
- **Hosts**: FAT16 below 32 MB (C:); FAT12 (D:, a second disk); FAT16
  above 32 MB with the images past sector 65535 (DOS 4 "huge"
  requests); `fsck.fat` on the hosts.
- **An 8086**: DOSBox-X booting the same disk: real A: refused, MOUNT on
  D:, DIR, COPY, INT 25h reads of images in 7 and 64 pieces, a refused
  BPB, EJECT.

Left for later, by hand: the VFDTRACE procedure on a Sierra installer,
when licensed media is available (Silpheed's was done in M1: DOS access
only, no hook needed); MS-DOS 3.30 and 5.00.

### M3: A:/B: assignment (in CI now)

`tests/grdos.sh`, besides M2's:

- **No floppy**: A: and B:, both phantoms, mounted at once; STATUS,
  DIR, COPY from each; `CHKDSK A:` (1,457,664 bytes, no errors); `MEM`;
  a third drive refused ("two drives at most").
- **One floppy** (QEMU drive A: only): B:, the single-drive alias,
  replaced; the real A: still reads its own disk; A: refused, then
  taken with `--replace`; refused with `--replace` while a file is open
  on it.
- **Two floppies**: A: and B: both refused; `--replace` takes B:, and
  after UNLOAD B: reads its own disk.
- **New letters**: D: (and B:), each with E:, GR-DOS's LASTDRIVE, as a
  second drive; F: refused ("beyond LASTDRIVE").
- **UNLOAD restores DOS exactly**: `tests/dosdump.asm` writes NUMIO,
  LASTDRIVE, INT 2Fh, every CDS entry and every DPB in the chain;
  before VFD and after UNLOAD they are byte-identical, in every boot
  above (phantoms, real floppies replaced, letters added, so NUMIO
  raised). While VFD is attached, only its own drives' CDS entries and
  DPBs (and INT 2Fh) differ.
- **No stale buffers**: with BUFFERS=99 and DIR A: just before UNLOAD,
  `tests/bufs.asm` counts DOS's buffers tagged A: (the image's): some
  before, none after; then the real A: reads its own disk.
- **UNLOAD refused, changing nothing**: a file open on a VFD drive (HOLD),
  a VFD drive current, INT 2Fh hooked after VFD (FAULT); VFD reinstalls
  after an UNLOAD.
- **Cleanup failures** (FAULT, loaded before VFD): a close that fails
  during UNLOAD or EJECT leaves that image in its drive, VFD installed
  and the dumps unchanged; a critical error ignored while closing, and
  a memory free DOS fails, are reported (status 2) after an UNLOAD that
  put DOS's tables back.
- **One floppy, a file open through B:** (the alias; HOLD, with the
  BIOS byte 0:504h set so IO.SYS does not ask for B:'s diskette): VFD
  refuses B:, is not installed, and B: still lists the real disk.
- **Images on VFD drives**: B: from `A:\INNER.IMG`, from
  `E:\INNER.IMG` with `SUBST E: A:\`, and A: changed to a file on B:,
  all refused; both drives still read.
- **BPB geometry**: 360K images with 0 sectors a track, 0 heads, 256
  heads, 265 sectors a track, 7 sectors a track, and 18 sectors a track
  on 1 head, refused.

The dumps leave out what DOS changes on its own as it works: a CDS
path's bytes after its terminating zero, and a DPB's free-cluster hint
and free count.

Left for later, by hand: MS-DOS 3.30 and 5.00 (their DPB, CDS and SFT
layouts, which VFD handles by version, are untested), and nanite's BIOS
(M8).

### M4: swapping, geometry, cache and media change (in CI now)

`tests/grdos.sh`, the `swap` and `swaphold` boots, with `VFD INSERT`
(the chooser's path: the image recorded, put in at the next safe point):

- **24 swaps** across all eight standard formats (160K, 180K, 320K,
  360K, 720K, 1.2M, 1.44M, 2.88M), three rounds, each followed by DIR
  (the volume label and file) and a COPY compared with the host's copy.
- **A swap with a file open on the old disk** (HOLD): the documented
  behavior, the swap goes ahead and DIR shows the new disk. Bit 11 and
  volume IDs are not adopted (design.md, "Media change").
- **A missing image** and **a damaged BPB**: refused, with the reason;
  the drive is left empty and STATUS says why; an absolute read of it
  fails.
- **An image changed on the host between insertions** (overwritten by
  another format): inserted with its new contents, never stale; then
  deleted: refused.
- **A swap asked for during a long read** (`tests/midswap.asm`: one
  90-sector INT 25h read; at its first INT 13h call it asks VFD for
  another disk through INT 2Fh): the read is all the old disk's
  sectors; the new disk is in afterwards.
- **DOS failing to close the old image** at the safe point (FAULT): the
  new image is in; EJECT closes the old one (refusing once while DOS
  still fails), and UNLOAD then restores DOS's tables exactly.
- INSERT on a letter that is not a VFD drive is refused.
- **Handles DOS will not close** (FAULT 128, every close failing): an
  image refused while the old one's close also fails keeps both
  handles; the next insertion is refused and leaves the drive as it is,
  MOUNT and UNLOAD are refused too, STATUS says so; once DOS closes
  again the next insertion closes both first and goes on, and HOSTOP
  can open both images for writing. MOUNT over an image whose close
  fails keeps it for EJECT. Three handles at one insertion (FAULT 1024
  + 128: the sharing probe opens, and nothing closes) are all kept and
  later closed. A critical error at MOUNT's disk reset after the
  resident open (new FAULT 2048), with that close failing too, for a
  replacement (A: keeps its image) and an attachment (B: not attached,
  DOS's tables byte-identical): the handle is kept, and closed by the
  next MOUNT or EJECT. After UNLOAD, no image is left open.
- **Sharing, at every insertion** (the `share` boot): refused when SHARE
  says it is not installed (FAULT 256), when the probe's open is
  refused for another reason (FAULT 2), and when it is not refused at
  all (FAULT 1024, the open made denying none); the probe's own handle
  is closed.
- **FAT copies compared exactly** (the `chain12` and `chain16` boots,
  `sums`): the second FAT differs from the first in chain entries,
  with every sector's rotate-and-add checksum unchanged; refused.

`tests/vfdx.asm` drives the INT 2Fh calls and the safe point directly
(the `excl` boot, FAULT under VFD):

- **Flags (F2)**: an insertion asked for with DF and the arithmetic flags
  set: the name arrives whole, the caller's flags and registers come
  back, and DOS gets the caller's flags both when the safe point runs
  and when it does not.
- **Cancel (F5)**: an insertion cancelled, then one for the other drive
  asked for at once: accepted, and only it goes in.
- **Each exclusion (F6)**, with an insertion pending: InDOS set, the
  critical error flag set, a DOS call from inside a BIOS disk call
  (FAULT 512), VFD's driver serving an INT 25h request (with InDOS 0),
  an insertion already going in (from INT 13h inside it), and a VFD
  command running (VFDX COMMAND asks at the command's own installation
  check). Each defers it, with the count of insertions carried out
  unchanged; it goes in once when none holds.
- **The caller's state**: PSP, extended error, INT 23h and INT 24h, the
  same after a safe point with nothing pending, a good insertion and a
  refused one.

What M4 does not test: the spot check finding a mismatch (that would
take dirty host buffers DOS did not flush, which the flush before it
rules out on GR-DOS), and a busy DOS that makes no idle INT 21h call
for a long time (the insertion waits; M5 adds INT 28h).

### M5: directory chooser (in CI now)

`tests/grdos.sh`, the `choose` boot. `tests/keys.py` types at QEMU's
keyboard and reads its text screen through QMP: `sendkey` and
`input-send-event` (a key going down again, as a held key repeats),
and `xp` on video memory, after a marker the guest writes to the debug
port (E9h). `tests/fg.asm` (FG) is the foreground program: it waits for
a key through INT 16h, as an installer waiting for the next disk does,
and checks the whole screen, the cursor and its shape afterwards.

- **Catalogs**: a directory with no image (a text file and a file of
  another size: refused); one with 65 images written in reverse order
  (64 listed, sorted, "1 more not listed"); one image among other
  files; two images, then a third added on the host and `REFRESH`.
- **The list on screen**: the title with drive and directory, the image
  in the drive marked and selected, 15 lines from the top, the help
  line; End scrolls to I49–I63.
- **Keys**: End, Home, Up at the top, Down, PgDn, PgUp, each checked by
  the line selected on screen and the image that then goes in; Esc
  changes nothing; the hotkey never reaches the program.
- **An installer** (FG INST): reads disk 1, waits; the hotkey, Down,
  Enter; then its own key; it reads disk 2. The screen and cursor are
  as before.
- **Graphics mode** (4): the hotkey changes neither video memory nor
  the mode, and the chooser does not open later.
- **A held hotkey**: Esc closes the chooser while the hotkey is still
  down; the key repeating does not open it again (caught by a mutant
  that drops the guard).
- **Transparency** (`tests/kbspy.asm`, KBSPY, a keyboard TSR loaded
  beneath VFD): at every INT 9, 15h and 16h call VFD passes on, the
  live flags are those the INT pushed; an unused INT 15h function
  (AH=E9h) called with every arithmetic flag and DF set, and with none,
  arrives with those flags and its registers; the scan codes the BIOS
  offers at AH=4Fh. First with VFD not loaded (the check itself), then
  after the chooser's sessions.
- **Keys read through VFD** (FG KEYS): eight keys, the grey Up, F12 and
  keypad Enter among them, read with AH=10h and 00h, with known
  registers and flags: the same values, registers and returned flags
  with VFD not loaded, loaded with no catalog, with one, and with no
  hotkey.
- **Screens the chooser does not fit** (FG NARROW, SHORT, OFFSET,
  PAGE: the BIOS data area made to say 39 columns, 16 rows, a page
  starting at 7062h, page 8, while FG waits): the hotkey changes no byte
  of the 32K of video memory, nor the cursor. FG BDA sets any BIOS
  data while it waits: with no EGA state (BDA 487h 0), a CGA's page 3
  (3000h, the last in its 16K) and, in a real mode 7, an MDA's page 0
  open the chooser there (read at B000h and BB000h); a CGA's page 4, an
  MDA's page 1, a page size (44Ch) too small, and a page start that is
  not page × size are refused, with all of video memory and the cursor
  kept.
- **A request held off** (KBSPY HOLD: a key wait from inside an INT
  13h call, beneath VFD's hook, so that VFD's INT 13h count holds the
  chooser off): the hotkey pressed meanwhile does not open it; VFD's
  wait asks the BIOS about once a tick (at most 3 a tick, plus 20),
  not continually; the key typed is read; once out, the next wait
  opens the chooser.
- **A lowercase name**: an image put in through INT 2Fh as
  `c:\cat2\d2.img` is marked and selected.
- **Directories that cannot be read**: REFRESH of a removed directory;
  REFRESH with FindFirst failing (access denied, injected by KBSPY) and
  with the third FindNext failing (general failure); MOUNT of a
  directory with FindNext failing. Each says why, with status 2, and
  the catalog and the drive stay as they were.
- **No hotkey**: KBSPY makes INT 15h AH=C0h say that INT 9 does not
  call AH=4Fh (SeaBIOS's model byte is an AT's): MOUNT says "no
  hotkey", Ctrl+Alt+F12 reaches the program, and keys read as without
  VFD.

Each of these was checked against VFD with the fix taken out (a
mutant): flags changed in INT 15h and in INT 9, each bound of the
screen dropped (columns, rows, page, the segment's end, the page size,
the page start, the CGA's 16K, the MDA's 4K), names compared exactly,
a REFRESH error ignored, the port 60h path used on any machine, a
held-off request keeping the wait awake.

What M5 does not test: the XT path (INT 9 looking at port 60h, on an
IBM PC or XT); modes 0, 1, 2 and 7, other pages and row counts drawn;
a key arriving between VFD's check and its halt (the window is closed
by construction, not shown); a program that never calls INT 16h. M6
and M8.

### M6: hotkey and screen restoration (in CI now)

`tests/grdos.sh`, the `hotkey` boot (and M5's `choose` boot, which
already covers held keys, unrelated keys, graphics mode 4 and a
request held off while VFD is busy):

- **VFD HOTKEY**: before VFD is installed, refused; says the default;
  refuses (status 1) `F5` (no Ctrl or Alt), `Ctrl+Alt+Del`,
  `Ctrl+Alt+F5+F6`, `Ctrl+Ctrl+F5` and `Ctrl+`; sets `Ctrl+Shift+F5`,
  which STATUS then names. With no hotkey possible (M5's boot), says so.
- **The new hotkey**: Ctrl+Alt+F12 reaches the program (key 8Ch);
  Ctrl+Alt+Shift+F5, a modifier more, too; Ctrl+Shift+F5 opens the
  chooser, which changes the disk; `Alt+V`, a letter, opens it.
- **Keys typed ahead** (FG AHEAD: 3 seconds without reading the
  keyboard): `a` and Enter, then the hotkey; Down and Esc in the
  chooser; the program then reads a, Enter and x, and the disk is
  unchanged.
- **Toggles** (FG LOCKS): Caps, Num and Scroll Lock and Insert
  pressed in the chooser: BDA 417h's toggles as before; then, the
  program's again, Caps Lock gives `A`, keypad 8 is Up until Num Lock
  makes it `8`, Scroll Lock toggles, and after each key the BIOS's
  record of the lights (497h) agrees with 417h.
- **A hotkey held**: Alt+V, Alt let go, V's make repeated: no v reaches
  the program; V alone then does; Alt+V afresh opens the chooser.
- **The grammar**: every key name with Ctrl (48), any case, any order;
  refused: `Ctrl++F5`, `+F5`, two keys, `F13`, `F0`, `AA`, Shift twice,
  no key, Shift alone; after the refusals the hotkey is unchanged.
- **The program's display**: the chooser with page 1 active (read at
  B9000h), in 40 columns (mode 1), in 50 rows (the 8x8 font): all 32K
  of video memory, the cursor and its shape on the active page, the
  video state (mode, columns, page size and start, page, rows) and the
  toggles as before. FG checks the video state and toggles at every
  wait.

The `kbring` boot, the BIOS's keyboard buffer (FG RING makes it another
while the hotkey is pressed; the extended buffers are in the shell's
PSP, 80h to FFh, as FG itself is beyond segment 40h's reach):

- **Declined, nothing changed** (every byte of the BIOS data but the
  timer's, and of the buffer's area): an odd start; a head at the end;
  an odd head; a tail outside; room for 15 keys; a buffer over the
  BIOS's data (1Eh to 60h); 480h 0 with 482h not; 33 keys; a buffer in
  DOS's area (100h). The screen, cursor and video state kept.
- **Opened, keys kept in order**: the PC's buffer wrapped, empty and
  full; 40 places holding 32 keys, wrapped.
- **Teardown** (FG TEAR): keys put in the buffer as the chooser puts
  the cursor back, as a keyboard TSR would, come after those typed
  ahead; with 13 typed ahead and 4 put, the last 2 are dropped; no key
  typed ahead is in the buffer then.

Each was checked against a mutant: the typed-ahead keys not taken out,
not put back, the toggles not put back, the modifiers matched as a
subset (M6); the buffer's place not checked, more than 32 keys taken,
the keys given back before the screen, the newest not dropped, the
hotkey's repeats let through once the modifiers change (the review).

Not tested here: the legacy buffer (480h and 482h both 0: SeaBIOS uses
them, so it cannot be emulated), physical lights and Insert's toggle
(SeaBIOS leaves it alone; M8, on hardware); the 83-key fallback (F10) and F11/F12's warning,
which need a BIOS that reports no enhanced keyboard (M8, on an XT);
modes 0, 2; 43 rows (EGA).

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
