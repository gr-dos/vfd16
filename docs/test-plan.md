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
| MS-DOS 3.30, 5.00 | Licensed images, not redistributable | The DOS 3.x DPB/CDS layouts; DOS 5's list of lists | `tests/otherdos.sh`, outside CI (M8): the read-only core passes on both |
| Host unit tests | C (or a NASM-on-Linux harness) for pure logic | Edge cases that are slow to boot | Not needed so far: the logic stayed in assembly, and the boots are fast (the whole suite takes about two minutes). The request-to-extent mapping is tested in DOS instead, by reading every sector through INT 25h in runs that start and end everywhere |
| **nanite** (physical) | Floppy-less 8088-class machine with CF | Primary acceptance | M8, by hand: `docs/hardware.md` |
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
(SeaBIOS leaves it alone; M8, on hardware); modes 0, 2; 43 rows (EGA).
The F10 default and F11/F12's note, with a BIOS that reports no
enhanced keyboard, are tested since M8's hardware (phaistos's BIOS
reports none with a keyboard that has F12): KBFLAG 0 clears the flag,
MOUNT then says Ctrl+Alt+F10, `VFD HOTKEY Ctrl+Alt+F11` sets it with
the note (status 0), Ctrl+Alt+F10 without; KBFLAG 1 puts it back.

### M7: read-write (in CI now)

`tests/grdos.sh`, five boots on scratch images (`C:\RW`, `C:\RWD`, and
FRAG.IMG), with `BUFFERS=60` so that DOS's buffers would keep image
sectors if MOUNT did not drop them:

- **`rw`**:
  - refused: `--rw` on an image with the read-only attribute; `--rw`
    twice. Read-only MOUNT: a file create gets write protect;
  - `--rw` MOUNT, STATUS: `read-write`; host access to the image
    (open for reading as COPY does, open for writing, delete, rename)
    refused (S4);
  - DOS on A:: copy in, a directory, a file into it, delete, rename,
    `echo >`; DIR and copies back read what was written; INT 26h
    (WRSECS) writes 3 sectors;
  - persistence across a swap to W2 and back, and EJECT and MOUNT;
  - DIRTY: with a file open to write, a change asked for with no yes
    (INT 2Fh AL=1) is refused, and so is one with a yes for a
    generation not the drive's, or replaced by a request with none
    before the safe point; with a yes for the drive's generation (AL=5)
    the changes to W2 and back to W1 go ahead (as on a floppy), VFD's
    query saying files were open; the yes for the change back is
    refused once it is made; the file closed with W1 back in gets its size in W1, and W2
    nothing; with the file renamed, and its entry renamed again in
    DOS's buffer of the directory, marked dirty and not written
    (MS-DOS 4 writes its buffers at a close and a rename, so DIRTY
    leaves one dirty itself), a change goes ahead and the entry is in
    W1;
  - INT 26h writes 64 sectors across FRAG.IMG's extents; INT 25h
    reads them back;
  - WFAIL: every host disk write failing (INT 13h AH=03h): the
    critical error is A:'s, the writes fail;
  - NW mounted `--rw` and ejected unwritten;
  - PWRITE, calling A:'s driver itself, with one host sector made bad
    (the BIOS writes the sectors before it and fails): a write inside
    one of W1's extents, one whose second host request (in FRAG's
    second extent) fails, and the same on C:'s own driver: VFD's count
    is the requests done and what IO.SYS says of the failed one (on
    GR-DOS none, as on C:), and the host has exactly the sectors the
    BIOS wrote, never fewer than the count;
  - W1 put in by INSERT into a `--rw` drive: BUFS finds no buffer of
    DOS's holding a sector of W1 (S5 at an insertion), and a file
    written to it reads back;
  - STACKS: each of VFD's stacks kept 128 bytes it never used, after
    all of the above (DIRTY's buffer written from inside the safe
    point, WFAIL's critical errors, INT 26h across extents);
  - W1, ejected, copied through DOS (S5), first read in part through
    DOS (HOSTOP P), so that BUFS shows it sees such a buffer (1).
  
  Then on the host: W1's files are an mtools reference's (the same
  changes made with mtools), DIRTY's file is there under the name only
  DOS's dirty buffer had (DIRTY.TX3), INT 26h's sectors
  are; `fsck.fat` passes on W1, W2 and C:; W2 has its new file and
  nothing of DIRTY's; FRAG.IMG is the original with INT 26h's sectors;
  NW, RO and the read-only images are byte-identical, NW's date
  unchanged and W1's changed; every image's length and clusters on C:
  unchanged; the copy of W1 made through DOS is W1.
- **`rwxl`** (S6): XLINK cross-links copies of images on C: with
  other files: XA's third cluster is the first of a file three
  directories down, XB's chain runs on from another file's last
  cluster. `--rw` MOUNT refused for both ("cross-linked: run CHKDSK"),
  read-only MOUNT of XA allowed; XC, clean, mounted `--rw` and written;
  an insertion of XB into the `--rw` drive refused, the drive left
  empty and STATUS saying why; XC back in. On the host: XA, XB and the
  files cross-linked with them unchanged, XC has its file and passes
  `fsck.fat`.
- **`rwconf`** (the supported configuration's checks): S2 first, before
  VFD is installed: DRVSTUB's layer in every DPB on IO.SYS's driver,
  the first one's too: `--rw` refused. S1, FAULT making
  DOS say 5.00: `--rw` refused, a read-only MOUNT not; S2, DRVSTUB's
  forwarding layer in C:'s DPB: `--rw` refused; put there after a
  `--rw` MOUNT: a write gets write protect, reads go on through it,
  STATUS says why; taken away: writes work again. FAULT 8192, DOS
  refusing to set a file's date and time: EJECT of a written image
  goes on, says so, status 2, and the image can be mounted again; an
  insertion goes on, INSERT (status 2) and STATUS say so; the images
  have what was written and their old dates. Counts: DRVSTUB failing
  reads of a FRAG host request, the driver's count 3 (fewer than
  asked): PWRITE R gets 3; left as asked: 0; more than asked: 0; the
  second of two requests failing: the first's sectors and 3. S5 at an
  insertion: FAULT 16384 reads the image through DOS as the safe
  point opens it (an on-access scanner): after a read-only drive's
  insertion BUFS finds that sector in DOS's buffers, after a `--rw`
  drive's none.
- **`rwcache`** (S3): WBCACHE, a write-back INT 13h cache built for the
  test, below IO.SYS: VFD's writes to W1 and DOS's to C: held in it,
  read back through it by VFD and DOS; MOUNT again verifies W1 through
  DOS and through the extents, both through the cache; flushed at the
  end, W1 and C: on the host have everything, `fsck.fat` clean.
- **`rwboot`**: the `rw` boot's disk booted again: W1 has what was
  written (a reboot); B: mounted `--rw` on a directory: the chooser's
  bottom line says read-write; D2 chosen takes a file, D1 unchanged;
  STACKS: the chooser's stack was used, and 128 bytes of each kept.
- **`excl`** (M4's boot), VFDX NEST: a read of B: made from INT 13h
  inside VFD's own request gets "not ready" (8102h), and the first
  read's sector is right.

Each safeguard was checked against a mutant, a VFD with it taken out,
which these boots fail: no check for files open to write before a
change (DIRTY's first change goes ahead: since M8 it does, by design,
and the check only reports); no flush before it (the
renamed entry is not in W1, W2 does not go in); no check of the host's
driver before a write (DRVSTUB's layer gets the write); no date stamp;
the write's command left in place after a write (the checks' reads of
the host's FAT become writes: C: and W2 corrupted, as M7's development
first found); the driver nested under the safe point at its stack's
top, or right at the safe point's last DOS call (over the registers
DOS saved there: both hang); the hand-over without the owner changed
(MOUNT's exit closes the image: the host gets it). One mutant survives
by design: without the AH=0Dh right after MOUNT's verify, MOUNT's
later one (after the resident copy's open) still invalidates DOS's
buffers before the first write (S5).

The review of M7 added these, each checked against its mutant as well:
no reset after an insertion's checks (rwconf's BUFS finds the
scanner's sector; without the scanner it survived, since the
insertion's earlier reset, before the open, drops what was there
before, and the checks' own reads through DOS are of whole sectors,
which DOS 4 reads directly, dropping a buffer of the same sector: the
scanner reads from offset 1024, a sector the checks read only through
the host driver); no cross-link check (rwxl's `--rw`
mounts and insertion go ahead); one stack for the driver and the safe
point; a request taken while one is served (NEST); the failed
request's count dropped (rwconf's 3 and the first request's sectors
not counted); the driver's count believed when it is as asked
(rwconf's 0s); a date that could not be set not reported, by EJECT and
by an insertion; IO.SYS's driver taken from the first DPB (rwconf's
first `--rw` MOUNT goes ahead).

Not tested here: the scratch-file diagnostic (left for M8, where real
caches and disk managers are evaluated on hardware); a freely
redistributable INT 13h cache (none chosen yet); MS-DOS 3.30 and 5.00
(S1 lists 4.00 only); power loss.

### M8: installers, other DOSes and hardware

Outside CI (licensed media, given by path; never in this repository):

- **`tests/silpheed.sh DISK1 DISK2`**: Silpheed's original installer,
  two QEMU boots of GR-DOS with keys typed as a person would: from a
  real (emulated) floppy drive, the disks changed through QEMU's
  monitor; and from VFD's `--rw` A: on a directory of working copies,
  the chooser answering "insert Disk 2". Each install complete by
  itself (the review's F5): for the known 2.2 disks, exactly the 42
  files of `tests/silpheed.sha256` (names and digests, made from the
  original disks with the same answers), `SIERRA.EXE` and `S.EXE`
  among them, and the check shown to refuse a tree missing one; every
  file copied out checked. `C:\SIERRA` the same after
  both, `RESOURCE.CFG` the same, disk 1 changed only in its directory
  sector and data, disk 2 not at all, `fsck.fat` finding nothing new.
  M7's VFD fails it (the change refused while INSTALL.EXE holds
  `RESOURCE.CFG` open: the batch asks for disk 2 forever). Other disks
  (no manifest, unless `MANIFEST` gives one): the script says the
  installs only match, not that they are complete, and exits 3.
- **`tests/otherdos.sh 330|500 DISK DISK`**: MS-DOS 3.30 (C: made with
  its FORMAT /S: its SYS writes no boot sector) and 5.00 (its SYS,
  SHARE, MEM and CHKDSK expanded by `tests/szdd.py`), booted from C:
  with no floppy drive: MOUNT on A: and B:, DIR and COPY, an insertion,
  the chooser at a PAUSE, EJECT, STATUS, `--rw` refused (S1), UNLOAD
  leaving DOS's drive tables (DOSDUMP) as they were; MS-DOS 5.00's MEM
  shows VFD's 14,496 bytes; the images unchanged.

In CI, added in M8 (`tests/grdos.sh`):

- **Files open for writing at a change** (rw, rwconf, rwboot; the
  review's F1): DIRTY's requests through INT 2Fh, above. HOLD X
  holding a file open to write: INSERT, MOUNT and EJECT ask "Change
  the disk anyway (y/N)?"; "n", an empty file and none on standard
  input refuse (status 2, W2 still in A:, nothing said changed); "y"
  goes on, and says so; EJECT `--force` does not ask. The chooser, B:
  --rw on RWD: asks over the list; Esc, N and Enter go back to it, the
  disk unchanged; Y changes it, STATUS saying files were open; the
  next change asks again; a change with no file open (the first) is
  not asked; UNLOAD is refused. Silpheed's install answers Y
  (`tests/silpheed.sh`). With VFD's writes failing (DRVSTUB), each run by
  RUNDIRTY (a file open to write on A:, a buffer of A:'s dirty in DOS),
  with `--force`: INSERT, MOUNT and EJECT are refused, W2 stays in A:, and nothing
  (they, STATUS, the query through ASK) says the disk changed.
- **VFDBENCH** (bench; the review's F3): a run on VFD's A: (2880
  sectors, 2 passes); `/CALC`, the report for given counts, against
  Python's arithmetic: a run across midnight (the tick count back to 0
  after 1800B0h), 65535 passes of 65535 sectors in one tick and in
  almost a day, no time at all; pass counts of 0, over 65535, not
  digits, an extra operand, and a tick count over 32 bits refused
  (status 1). (F4) With 8K free (LOWMEM) it says there is not enough
  memory for its buffer, with 40K it runs; a drive DOS does not have,
  and a DPB saying 1024-byte sectors (FAULT 32768), are refused
  (status 2).

On hardware, by hand: `docs/hardware.md` (nanite; an XT or V20 where
there is one): SHARE, the phantom A: (Q1), DIR, COPY and FC, the
images' extents on CF, VFD's size, VFDBENCH's rates, the chooser and
the lock lights, the XT's hotkey, a graphics program, Silpheed's
install and its "3½ floppy" play mode traced with VFDTRACE, a Sierra
multi-disk installer, disk caches.
