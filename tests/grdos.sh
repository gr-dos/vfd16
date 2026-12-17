#!/bin/sh
#
# Test vfd.com on GR-DOS itself (MS-DOS 4.00's kernel and COMMAND.COM)
# in headless QEMU, booted from a hard disk with no floppy drive at all:
# QEMU's controller has no drives and the BIOS's equipment word says
# so, which is how GR-DOS ends up with A: and B: in its tables but
# "invalid".  VFD has to make A: work from image files on C:, through
# the real BIOS, IO.SYS disk driver and DOS kernel, not DOSBox-X's
# built-in DOS.
#
# The hard disk is made bootable by a first boot, from the GR-DOS
# release's 1.44 MB floppy, which runs SYS C: (tests/mbr.asm is the
# master boot record that mkfs.fat does not write).  The second boot,
# from C:, runs the steps from AUTOEXEC.BAT, then OFF.COM ends QEMU
# through its isa-debug-exit port.  Step N records its exit status in
# RN.TXT and its output in ON.TXT; the results are checked on the host.
#
# The GR-DOS release is downloaded once into build/grdos and checked
# against the SHA-256 below.
#
# Every boot from C: loads SHARE, which VFD requires (design.md, D9),
# unless C:\NOSHARE.FLG exists.
#
# Usage: tests/grdos.sh [path/to/vfd.com [build-dir]]
#   build-dir holds mbr.bin and the helpers (wrtest, hold, hostop,
#   bios13, rdsecs, fault, dosdump, bufs, midswap, vfdx, fg, kbspy, dirty,
#   wrsecs, wfail, drvstub, wbcache, pwrite, stacks, ask, rundirty, lowmem, kbflag) and the tools vfdtrace and vfdbench, as .com files (default:
#   build).
# Environment: QEMU (default qemu-system-i386), DOSBOX (default dosbox-x;
#              "none" skips the 8086 boot), KEEP=1 to keep the work
#              directory.

set -u

top=$(cd "$(dirname "$0")/.." && pwd)
com=${1:-$top/vfd.com}
bld=${2:-$top/build}
mbr=$bld/mbr.bin
QEMU=${QEMU:-qemu-system-i386}
DOSBOX=${DOSBOX:-dosbox-x}

if [ "$DOSBOX" != none ]; then
    command -v "$DOSBOX" >/dev/null || { echo "$DOSBOX not found (DOSBOX=none skips it)" >&2; exit 2; }
fi
for t in "$QEMU" python3 curl mformat mcopy mdir mdel mmd mlabel mshowfat mkfs.fat fsck.fat; do
    command -v "$t" >/dev/null || { echo "$t not found" >&2; exit 2; }
done
for f in "$com" "$mbr" "$bld/wrtest.com" "$bld/hold.com" "$bld/hostop.com" \
         "$bld/bios13.com" "$bld/rdsecs.com" "$bld/fault.com" "$bld/dosdump.com" "$bld/bufs.com" "$bld/midswap.com" "$bld/vfdx.com" "$bld/fg.com" "$bld/kbspy.com" \
         "$bld/dirty.com" "$bld/wrsecs.com" "$bld/wfail.com" "$bld/drvstub.com" "$bld/wbcache.com" \
         "$bld/pwrite.com" "$bld/stacks.com" "$bld/ask.com" "$bld/rundirty.com" "$bld/lowmem.com" "$bld/kbflag.com" "$bld/vfdtrace.com" "$bld/vfdbench.com"; do
    [ -f "$f" ] || { echo "$f not found" >&2; exit 2; }
done

. "$top/tests/harness.sh"
fetch_grdos
start_work grdosvfd

hd=hd.img
hdp="$hd@@$HD_OFFSET"
mkhdd $hd
# SYS wants the root's first entries for the system files
mlabel -c -i "$hdp" :: || exit 2
dd if="$mbr" of=$hd bs=446 count=1 conv=notrunc 2>/dev/null

# the first boot: from the GR-DOS floppy, to make C: bootable
sysboot $hd "$grdos_img" '@echo off\r\na:\\sys c: >c:\\sys.txt\r\ncopy a:\\command.com c:\\ >nul\r\ncopy a:\\mem.exe c:\\ >nul\r\ncopy a:\\share.exe c:\\ >nul\r\ncopy a:\\chkdsk.com c:\\ >nul\r\ncopy a:\\subst.exe c:\\ >nul\r\ncopy a:\\debug.com c:\\ >nul\r\n'

# ------------------------------------------------------------------
# the images
#
# disk1: 1.44M, with a nested directory; disk2: 360K, another format;
# frag: 720K, stored on C: in pieces; bad: not a floppy size; pre160: a
# DOS 1 160K disk, with no BPB in its boot sector; contra: a 1.44M disk
# whose BPB says 2400 sectors (1.2M); damaged: a 1.44M disk whose BPB
# says 4660 bytes a sector.

head -c 30000 /dev/urandom > one.dat
head -c 5000 /dev/urandom > two.dat
head -c 12345 /dev/urandom > only2.dat
head -c 600000 /dev/urandom > big.dat
mformat -C -f 1440 -v DISK1 -i disk1.img :: &&
mcopy -i disk1.img one.dat ::ONE.DAT &&
mmd -i disk1.img ::DIR &&
mcopy -i disk1.img two.dat ::DIR/TWO.DAT || exit 2
mformat -C -f 360 -v DISK2 -i disk2.img :: &&
mcopy -i disk2.img only2.dat ::ONLY2.DAT || exit 2
mformat -C -f 720 -v FRAG -i frag.img :: &&
mcopy -i frag.img big.dat ::BIG.DAT || exit 2
head -c 1000 /dev/urandom > bad.img
mformat -C -f 160 -v PRE160 -i pre160.img :: &&
mcopy -i pre160.img two.dat ::TWO.DAT || exit 2
dd if=/dev/zero of=pre160.img bs=1 seek=11 count=19 conv=notrunc 2>/dev/null
cp disk1.img contra.img
printf '\140\011' | dd of=contra.img bs=1 seek=19 conv=notrunc 2>/dev/null
cp disk1.img damaged.img
printf '\064\022' | dd of=damaged.img bs=1 seek=11 conv=notrunc 2>/dev/null

mmd -i "$hdp" ::IMAGES ::OUT || exit 2
mcopy -i "$hdp" disk1.img ::IMAGES/DISK1.IMG &&
mcopy -i "$hdp" disk2.img ::IMAGES/DISK2.IMG &&
mcopy -i "$hdp" bad.img ::IMAGES/BAD.IMG &&
mcopy -i "$hdp" pre160.img ::IMAGES/PRE160.IMG &&
mcopy -i "$hdp" contra.img ::IMAGES/CONTRA.IMG &&
mcopy -i "$hdp" damaged.img ::IMAGES/DAMAGED.IMG || exit 2
# FRAG.IMG into the holes left by deleted files, so it is in pieces
i=0
while [ $i -lt 12 ]; do
    head -c 20000 /dev/zero > pad.dat
    mcopy -i "$hdp" pad.dat "::PAD$i.DAT" || exit 2
    i=$((i + 1))
done
i=0
while [ $i -lt 12 ]; do
    mdel -i "$hdp" "::PAD$i.DAT" || exit 2
    i=$((i + 2))
done
mcopy -i "$hdp" frag.img ::IMAGES/FRAG.IMG || exit 2
# extents IMAGE-ON-DISK DISK: the runs of clusters a file has
extents() { mshowfat -i "$2" "$1" | tr ' ' '\n' | grep -c '<'; }
pieces=$(extents ::IMAGES/FRAG.IMG "$hdp")
check "FRAG.IMG is in pieces on C: ($pieces)" [ "$pieces" -gt 1 ]

# poke IMAGE OFFSET OCTAL-BYTES...: change bytes of an image
poke() {
    f=$1 o=$2
    shift 2
    # shellcheck disable=SC2059
    printf "$*" | dd of="$f" bs=1 seek="$o" conv=notrunc 2>/dev/null
}

# Images refused for their BPB (D10), each a 360K disk with one thing
# wrong, and two without a BPB that are not DOS 1 disks.  Each MOUNT
# must fail and leave the drive as it was.
mformat -C -f 360 -v BPBBASE -i bpbbase.img :: || exit 2
bpbcases="SPC3 RES0 FATS3 ROOT0 ROOT7 MEDIA FAT0 SYSBIG TOTAL"
for c in $bpbcases; do
    cp bpbbase.img "b_$c.img"
done
poke b_SPC3.img 13 '\003'           # sectors a cluster: not a power of two
poke b_RES0.img 14 '\000\000'      # no reserved sector
poke b_FATS3.img 16 '\003'          # three FATs
poke b_ROOT0.img 17 '\000\000'     # no root directory
poke b_ROOT7.img 17 '\007\000'     # root entries not whole sectors
poke b_MEDIA.img 21 '\340'        # media byte E0h
poke b_FAT0.img 22 '\000\000'      # FATs of no sectors
poke b_SYSBIG.img 22 '\000\002'    # FATs bigger than the disk
poke b_TOTAL.img 19 '\240\005'     # 1440 sectors, on a 720-sector disk
# more, after the others (steps 52 on): a 360K disk whose FATs are of
# 1 sector, too few for its 355 clusters; one with media byte F5h; and
# a 2.88M disk of 1 sector a cluster and FATs of 17 sectors, room for
# its 5710 clusters, but too many for FAT12; then geometries that are
# not the format's (360K: 9 sectors a track, 2 heads): none, 0 sectors
# a track, 0 heads, 256 heads and 265 sectors a track (low bytes 0 and
# 9), 7 sectors a track (720 is no whole number of cylinders), and 18
# sectors a track on 1 head (40 cylinders, but not a 360K disk's)
bpbmore="FAT1 MEDF5 FAT16 SPT0 HEADS0 H256 SPT265 SPT7 S18H1"
for c in SPT0 HEADS0 H256 SPT265 SPT7 S18H1; do
    cp bpbbase.img "b_$c.img"
done
poke b_SPT0.img 24 '\000\000'
poke b_HEADS0.img 26 '\000\000'
poke b_H256.img 26 '\000\001'
poke b_SPT265.img 24 '\011\001'
poke b_SPT7.img 24 '\007\000'
poke b_S18H1.img 24 '\022\000\001\000'
cp bpbbase.img b_FAT1.img
poke b_FAT1.img 22 '\001\000'
cp bpbbase.img b_MEDF5.img
poke b_MEDF5.img 21 '\365'
mformat -C -f 2880 -v BPBBIG -i b_FAT16.img :: || exit 2
poke b_FAT16.img 13 '\001'
poke b_FAT16.img 22 '\021\000'
# no BPB: a 720K disk, and a 360K disk whose FAT does not start FDh FFh FFh
mformat -C -f 720 -v NOBPB -i n_720.img :: || exit 2
poke n_720.img 11 '\000\000'
cp bpbbase.img n_360.img
poke n_360.img 11 '\000\000'
poke n_360.img 512 '\371'
: > zero.img
for c in $bpbcases $bpbmore; do
    mcopy -i "$hdp" "b_$c.img" "::IMAGES/B_$c.IMG" || exit 2
done
mcopy -i "$hdp" n_720.img ::IMAGES/N_720.IMG &&
mcopy -i "$hdp" n_360.img ::IMAGES/N_360.IMG &&
mcopy -i "$hdp" zero.img ::IMAGES/ZERO.IMG &&
mmd -i "$hdp" ::IMAGES/ADIR.IMG || exit 2

# Images in exactly 2, 64 (the most VFD takes) and 65 pieces: a 360K
# image (180 clusters of C:'s 2 KB) copied into H holes of 2 clusters,
# left by deleting every other file of a row, fills them in order and
# ends in one more piece after the row.
head -c 200000 /dev/urandom > ext.dat
mformat -C -f 360 -v EXTENTS -i ext.img :: &&
mcopy -i ext.img ext.dat ::EXT.DAT || exit 2
head -c 4096 /dev/zero > pad2.dat
mmd -i "$hdp" ::PADS || exit 2
# holes NAME H: make H holes, then copy ext.img into them as NAME
holes() {
    i=0
    while [ $i -lt $((2 * $2)) ]; do
        mcopy -i "$hdp" pad2.dat "::PADS/$1$i.DAT" || exit 2
        i=$((i + 1))
    done
    i=0
    while [ $i -lt $((2 * $2)) ]; do
        mdel -i "$hdp" "::PADS/$1$i.DAT" || exit 2
        i=$((i + 2))
    done
    mcopy -i "$hdp" ext.img "::IMAGES/$1.IMG" || exit 2
}
holes EXT2 1
holes EXT64 63
holes EXT65 64
for n in 2 64 65; do
    got=$(extents "::IMAGES/EXT$n.IMG" "$hdp")
    check "EXT$n.IMG is in $n pieces on C: ($got)" [ "$got" -eq $n ]
done

# ------------------------------------------------------------------
# the second boot: from C:, no floppy drive

cat > steps.txt <<'EOS'
vfd --version >c:\o1.txt
call rc 1
vfd status >c:\o2.txt
call rc 2
wrtest a:\x.txt >c:\o3.txt
call rc 3
vfd mount c: c:\images\disk1.img >c:\o4.txt
call rc 4
vfd mount a: c:\images\nothere.img >c:\o5.txt
call rc 5
vfd mount a: c:\images\bad.img >c:\o6.txt
call rc 6
vfd mount a: c:\images\disk1.img >c:\o7.txt
call rc 7
vfd status >c:\o8.txt
call rc 8
dir a: >c:\o9.txt
copy a:\one.dat c:\out\one1.dat >c:\o10.txt
copy a:\dir\two.dat c:\out\two1.dat >c:\o11.txt
vfd mount a: c:\images\disk2.img >c:\o12.txt
call rc 12
dir a: >c:\o13.txt
copy a:\only2.dat c:\out\only2.dat >c:\o14.txt
vfd mount a: c:\images\frag.img >c:\o15.txt
call rc 15
copy a:\big.dat c:\out\big.dat >c:\o16.txt
vfd mount a: c:\images\bad.img >c:\o17.txt
call rc 17
vfd status >c:\o18.txt
call rc 18
vfd eject a: >c:\o19.txt
call rc 19
vfd status >c:\o20.txt
call rc 20
vfd mount a: c:\images\disk1.img >c:\o21.txt
call rc 21
copy a:\one.dat c:\out\one2.dat >c:\o22.txt
wrtest a:\new.txt >c:\o23.txt
call rc 23
dir a: >c:\o24.txt
vfd mount b: c:\images\disk2.img >c:\o25.txt
call rc 25
vfd bogus >c:\o26.txt
call rc 26
mem /program >c:\o27.txt
vfd mount a: c:\images\disk2.img >c:\o28.txt
call rc 28
dir a: >c:\o29.txt
vfd mount a: c:\images\pre160.img >c:\o30.txt
call rc 30
copy a:\two.dat c:\out\two160.dat >c:\o31.txt
vfd mount a: c:\images\contra.img >c:\o32.txt
call rc 32
vfd mount a: c:\images\damaged.img >c:\o33.txt
call rc 33
vfdtrace on >c:\o34.txt
bios13 >c:\o35.txt
vfdtrace dump >c:\o36.txt
EOS
n=37
for c in $bpbcases; do
    printf 'vfd mount a: c:\\images\\b_%s.img >c:\\o%s.txt\ncall rc %s\n' $c $n $n
    n=$((n + 1))
done >> steps.txt
cat >> steps.txt <<'EOS'
vfd mount a: c:\images\n_720.img >c:\o46.txt
call rc 46
vfd mount a: c:\images\n_360.img >c:\o47.txt
call rc 47
vfd mount a: c:\images\zero.img >c:\o48.txt
call rc 48
vfd mount a: c:\images\adir.img >c:\o49.txt
call rc 49
vfd status >c:\o50.txt
dir a: >c:\o51.txt
EOS
n=52
for c in $bpbmore; do
    printf 'vfd mount a: c:\\images\\b_%s.img >c:\\o%s.txt\ncall rc %s\n' $c $n $n
    n=$((n + 1))
done >> steps.txt
rc_bat | crlf > rc.bat
crlf < steps.txt > steps.bat
printf '@echo off\r\npath c:\\\r\nif not exist c:\\noshare.flg share\r\ncall steps.bat\r\noff\r\n' > autoexec.bat
# FILES=30: the default 8 runs out when files are held open (below)
printf 'FILES=30\r\n' > config.sys
mcopy -o -i "$hdp" "$com" ::VFD.COM || exit 2
for h in wrtest hold hostop bios13 rdsecs fault dosdump bufs midswap vfdx fg kbspy vfdtrace vfdbench \
         dirty wrsecs wfail drvstub wbcache pwrite stacks ask rundirty lowmem kbflag; do
    mcopy -o -i "$hdp" "$bld/$h.com" "::$(echo $h | tr a-z A-Z).COM" || exit 2
done
mcopy -o -i "$hdp" config.sys rc.bat steps.bat autoexec.bat off.com :: || exit 2
cp $hd before.img

timeout 300 "$QEMU" -display none -no-reboot -m 4 \
    -device isa-debug-exit,iobase=0xf4,iosize=0x01 \
    -global isa-fdc.fdtypeA=none -global isa-fdc.fdtypeB=none \
    -drive "file=$hd,if=none,format=raw,id=hd0" \
    -device "ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=$HD_CYLINDERS,heads=$HD_HEADS,secs=$HD_SECTORS" \
    -boot c >qemu2.log 2>&1
status=$?
check "second boot: QEMU exit status $status, expected 1 (OFF.COM)" [ "$status" -eq 1 ]
mcopy -n -i "$hdp" '::R*.TXT' '::O*.TXT' . 2>/dev/null
rm -rf OUT
mcopy -s -n -i "$hdp" ::OUT . 2>/dev/null

version=$(cat "$top/VERSION")

# version, and nothing installed yet; A: is GR-DOS's phantom
rc 1 0
says 1 "vfd (vfd16) $version"
rc 2 0
says 2 "VFD is not installed"
# GR-DOS keeps an A: with no drive behind it: using it fails
rc 3 0
says 3 "refused create"
# refusals before installing: the image's own drive, no file, a bad
# size
rc 4 2
says 4 "the image cannot be on the drive it is put in"
rc 5 2
says 5 "cannot open"
rc 6 2
says 6 "not a floppy image of a standard size"
# A: from DISK1.IMG
rc 7 0
says 7 "A: is C:\\IMAGES\\DISK1.IMG, 2880 sectors in 1 extents on C:, read-only"
says 7 "VFD installed, resident"
rc 8 0
says 8 "A: is C:\\IMAGES\\DISK1.IMG"
says 9 "DISK1"
says 9 "ONE      DAT"
says 9 "DIR          <DIR>"
check "DIR, COPY: ONE.DAT from disk1" cmp -s OUT/ONE1.DAT one.dat
check "COPY from a subdirectory: DIR\\TWO.DAT" cmp -s OUT/TWO1.DAT two.dat
# changing the image: another format
rc 12 0
says 12 "A: is C:\\IMAGES\\DISK2.IMG, 720 sectors in 1 extents on C:"
lacks 12 "installed"
says 13 "DISK2"
says 13 "ONLY2    DAT"
lacks 13 "ONE      DAT"
check "after the change, ONLY2.DAT from disk2" cmp -s OUT/ONLY2.DAT only2.dat
# an image in pieces
rc 15 0
says 15 "A: is C:\\IMAGES\\FRAG.IMG, 1440 sectors in $pieces extents on C:"
check "BIG.DAT from the fragmented image" cmp -s OUT/BIG.DAT big.dat
# a refused change leaves the image in the drive
rc 17 2
rc 18 0
says 18 "A: is C:\\IMAGES\\FRAG.IMG"
# eject, then mount again
rc 19 0
says 19 "A: ejected"
rc 20 0
says 20 "A: is empty"
rc 21 0
check "after EJECT and MOUNT, ONE.DAT from disk1" cmp -s OUT/ONE2.DAT one.dat
# read-only: writes are refused, and the drive still works afterwards
rc 23 0
says 23 "refused"
says 24 "ONE      DAT"
lacks 24 "NEW      TXT"
# BPBs: a DOS 1 disk gets the standard one; a contradictory one is
# refused; a damaged one (not 512 bytes a sector) counts as none, and a
# 1.44M disk without one is refused; the disk in the drive stays
rc 30 0
says 30 "A: is C:\\IMAGES\\PRE160.IMG, 320 sectors in 1 extents"
check "COPY from the DOS 1 disk" cmp -s OUT/TWO160.DAT two.dat
rc 32 2
says 32 "BPB is damaged or does not match its size"
rc 33 2
says 33 "no BPB in its boot sector, and not a DOS 1 disk"
# around DOS: with no floppy drive, a direct INT 13h read of drive 0
# fails while INT 25h reaches VFD; VFDTRACE sees the BIOS calls as
# direct, and none from IO.SYS
says 34 "VFDTRACE on"
says 35 "int13 error"
says 35 "int25 ok"
says 36 "INT 13h floppy, from IO.SYS: read 0 write 0"
says 36 "INT 13h floppy, direct: read 3"
says 36 "INT 25h 1"
says 36 "B AH=02 AL=01 DL=00 CX=0001 DX=0000 from"
# every BPB fault, refused (D10), and the disk in the drive stays
n=37
for c in $bpbcases; do
    rc $n 2
    says $n "BPB is damaged or does not match its size"
    n=$((n + 1))
done
rc 46 2
says 46 "no BPB in its boot sector, and not a DOS 1 disk"
rc 47 2
says 47 "no BPB in its boot sector, and not a DOS 1 disk"
rc 48 2
says 48 "not a floppy image of a standard size"
rc 49 2
says 49 "no floppy images (160K to 2.88M) in"
says 50 "A: is C:\\IMAGES\\PRE160.IMG"
says 51 "TWO      DAT"
n=52
for c in $bpbmore; do
    rc $n 2
    says $n "BPB is damaged or does not match its size"
    n=$((n + 1))
done
# a change after the refused write: DOS kept no dirty buffer for A:,
# which would make it refuse the change ("invalid disk change")
rc 28 0
says 29 "ONLY2    DAT"
# a second drive, B:, GR-DOS's other phantom; bad usage
rc 25 0
says 25 "B: is C:\\IMAGES\\DISK2.IMG"
rc 26 1
says 26 "unrecognized command"
# the memory it takes, as MEM sees it: what VFD said, rounded up to
# a paragraph, with its PSP
resbytes=$(tr -d '\r' < O7.TXT 2>/dev/null | sed -n 's/.*resident \([0-9]*\) bytes.*/\1/p')
says 27 "VFD          $(printf '%06X' $(( (${resbytes:-0} + 15) / 16 * 16 )))     Program"
tr -d '\r' < O27.TXT 2>/dev/null | grep ' VFD ' | sed 's/^ */MEM: /'

# nothing was written to the images, or to anything else on C: but
# the steps' output files
for f in DISK1 DISK2 FRAG; do
    rm -f got.img
    mcopy -n -i "$hdp" "::IMAGES/$f.IMG" got.img
    lower=$(echo $f | tr 'A-Z' 'a-z')
    check "$f.IMG is unchanged" cmp -s got.img $lower.img
done
# every cluster the images held before the boot holds the same now
for f in DISK1 DISK2 FRAG BAD; do
    a=$(mshowfat -i "before.img@@$HD_OFFSET" "::IMAGES/$f.IMG")
    b=$(mshowfat -i "$hdp" "::IMAGES/$f.IMG")
    check "$f.IMG keeps its clusters" [ "$a" = "$b" ]
done
dd if=$hd of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "C: passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1

# ------------------------------------------------------------------
# ------------------------------------------------------------------
# Other drive letters, a boot each: B:, GR-DOS's other phantom floppy
# (IO.SYS's unit 1), and D:, a letter DOS has no drive for, which VFD
# adds at the end of DOS's chain of drives.

for d in B D; do
    mkdir -p drv$d
    cat > drv$d/steps.txt <<EOS
dosdump c:\\out\\d0.txt
vfd mount $d: c:\\images\\disk1.img >c:\\o1.txt
call rc 1
dir $d: >c:\\o2.txt
copy $d:\\dir\\two.dat c:\\out\\two.dat >c:\\o3.txt
vfd mount $d: c:\\images\\disk2.img >c:\\o4.txt
call rc 4
dir $d: >c:\\o5.txt
vfd mount f: c:\\images\\disk1.img >c:\\o6.txt
call rc 6
vfd mount e: c:\\images\\disk1.img >c:\\o7.txt
call rc 7
dir e: >c:\\o8.txt
vfd >c:\\o9.txt
vfd unload >c:\\o10.txt
dosdump c:\\out\\d1.txt
EOS
    bootc drv$d
    cd drv$d || exit 2
    rc 1 0
    says 1 "$d: is C:\\IMAGES\\DISK1.IMG"
    says 2 "DIR          <DIR>"
    check "$d: COPY from a subdirectory" cmp -s OUT/TWO.DAT ../two.dat
    rc 4 0
    says 5 "ONLY2    DAT"
    # GR-DOS's LASTDRIVE is E:: F: is past it; E:, the last, is a
    # second drive
    rc 6 2
    says 6 "drive letter beyond LASTDRIVE"
    rc 7 0
    says 7 "E: is C:\\IMAGES\\DISK1.IMG"
    says 8 "ONE      DAT"
    says 9 "$d: is C:\\IMAGES\\DISK2.IMG"
    says 9 "E: is C:\\IMAGES\\DISK1.IMG"
    # UNLOAD takes the added letters away again, and NUMIO back
    says 10 "VFD unloaded"
    check "$d: and E:: UNLOAD puts DOS's drive tables back" cmp -s OUT/D0.TXT OUT/D1.TXT
    cd ..
done

# ------------------------------------------------------------------
# A: and B: together, and UNLOAD (M3).  DOSDUMP writes DOS's drive
# tables (NUMIO, LASTDRIVE, INT 2Fh, every CDS entry and every DPB in
# the chain) to a file: UNLOAD must put them back byte for byte, and
# while VFD is attached only its own drives' entries may differ.
#
# samedrives A B: the dumps A and B (in OUT) agree but for the CDS
# entries and DPBs of the drive letters given after them, and INT 2Fh
samedrives() {
    a=$1 b=$2
    shift 2
    pat='^INT2F'
    for l in "$@"; do pat="$pat|^CDS $l |^DPB $l "; done
    [ -s "OUT/$a" ] && [ -s "OUT/$b" ] &&
        [ "$(grep -Ev "$pat" "OUT/$a")" = "$(grep -Ev "$pat" "OUT/$b")" ]
}

# No floppy drive: A: and B:, both phantoms, at once.
mkdir -p twovd
cat > twovd/steps.txt <<'EOS'
dosdump c:\out\d0.txt
vfd mount a: c:\images\disk1.img >c:\o1.txt
call rc 1
vfd mount b: c:\images\disk2.img >c:\o2.txt
call rc 2
vfd status >c:\o3.txt
dir a: >c:\o4.txt
dir b: >c:\o5.txt
copy a:\one.dat c:\out\one.dat >nul
copy b:\only2.dat c:\out\only2.dat >nul
chkdsk a: >c:\o6.txt
mem /program >c:\o7.txt
dosdump c:\out\d1.txt
vfd mount d: c:\images\disk1.img >c:\o8.txt
call rc 8
vfd eject b: >c:\o9.txt
vfd status >c:\o10.txt
a:
vfd unload >c:\o11.txt
call rc 11
c:
vfd unload >c:\o12.txt
call rc 12
vfd >c:\o13.txt
dosdump c:\out\d2.txt
mem /program >c:\o14.txt
vfd mount b: c:\images\disk2.img >c:\o15.txt
call rc 15
dir b: >c:\o16.txt
hold W b:\only2.dat >c:\o17.txt
vfd unload >c:\o18.txt
call rc 18
vfd >c:\o19.txt
EOS
bootc twovd
cd twovd || exit 2
rc 1 0
says 1 "A: is C:\\IMAGES\\DISK1.IMG"
says 1 "VFD installed, resident"
rc 2 0
says 2 "B: is C:\\IMAGES\\DISK2.IMG"
lacks 2 "installed"
says 3 "A: is C:\\IMAGES\\DISK1.IMG"
says 3 "B: is C:\\IMAGES\\DISK2.IMG"
says 4 "ONE      DAT"
says 5 "ONLY2    DAT"
check "two drives: COPY from A:" cmp -s OUT/ONE.DAT ../one.dat
check "two drives: COPY from B:" cmp -s OUT/ONLY2.DAT ../only2.dat
says 6 "1457664 bytes total disk space"
lacks 6 "rror"
resbytes=$(tr -d '\r' < O1.TXT 2>/dev/null | sed -n 's/.*resident \([0-9]*\) bytes.*/\1/p')
says 7 "VFD          $(printf '%06X' $(( (${resbytes:-0} + 15) / 16 * 16 )))     Program"
check "two drives: only A: and B: changed in DOS's tables" samedrives D0.TXT D1.TXT A B
rc 8 2
says 8 "VFD serves two drives at most"
says 9 "B: ejected"
says 10 "A: is C:\\IMAGES\\DISK1.IMG"
says 10 "B: is empty"
rc 11 2
says 11 "the current drive is A:"
rc 12 0
says 12 "VFD unloaded"
says 13 "VFD is not installed"
check "UNLOAD: DOS's drive tables as they were" cmp -s OUT/D0.TXT OUT/D2.TXT
lacks 14 " VFD "
rc 15 0
says 15 "VFD installed"
says 16 "ONLY2    DAT"
says 17 "held"
rc 18 2
says 18 "files are open on B:"
says 19 "B: is C:\\IMAGES\\DISK2.IMG"
echo "UNLOAD: DOS's tables before VFD:"
tr -d '\r' < OUT/D0.TXT 2>/dev/null | grep -E '^(NUMIO|INT2F|DPB)' | cut -c1-40 | sed 's/^/    /'
cd ..

# One real floppy drive: B:, the single-drive alias, is a phantom and
# replaced; A:, real, is refused, and replaced only with --replace;
# after UNLOAD, A: reads its own disk again, not the image's sectors
# DOS still had in its buffers.  INT 2Fh hooked after VFD stops UNLOAD.
head -c 3000 /dev/urandom > real.dat
mformat -C -f 1440 -v REALA -i reala.img :: &&
mcopy -i reala.img real.dat ::REAL.DAT || exit 2
mformat -C -f 1440 -v REALB -i realb.img :: &&
mcopy -i realb.img two.dat ::REALB.DAT || exit 2
mkdir -p onefd
cp reala.img onefd/fa.img
cat > onefd/steps.txt <<'EOS'
dir a: >c:\o1.txt
dosdump c:\out\d0.txt
vfd mount b: c:\images\disk1.img >c:\o2.txt
call rc 2
dir b: >c:\o3.txt
dir a: >c:\o4.txt
vfd mount a: c:\images\disk2.img >c:\o5.txt
call rc 5
vfd mount a: c:\images\disk2.img --replace >c:\o6.txt
call rc 6
vfd status >c:\o8.txt
dosdump c:\out\d1.txt
dir a: >c:\o7.txt
bufs a: >c:\o17.txt
vfd unload >c:\o9.txt
call rc 9
bufs a: >c:\o18.txt
dir a: >c:\o10.txt
copy a:\real.dat c:\out\real.dat >nul
dosdump c:\out\d2.txt
vfd mount b: c:\images\disk1.img >c:\o11.txt
call rc 11
fault 0 >nul
vfd unload >c:\o12.txt
call rc 12
vfd >c:\o13.txt
hold W a:\real.dat >c:\o14.txt
vfd mount a: c:\images\disk2.img --replace >c:\o15.txt
call rc 15
vfd mount a: c:\images\disk2.img --bogus >c:\o16.txt
call rc 16
EOS
# BUFFERS=99, and DIR A: just before UNLOAD: DOS still has the image's
# directory in its buffers, under A:'s number, when the real A: is back
cp before.img onefd.base.img
printf 'FILES=30\r\nBUFFERS=99\r\n' > onefd/config.sys
mcopy -o -i "onefd.base.img@@$HD_OFFSET" onefd/config.sys :: || exit 2
BASE=onefd.base.img bootc onefd -drive "file=onefd/fa.img,if=floppy,index=0,format=raw" \
    -global isa-fdc.fdtypeB=none
rm -f onefd.base.img
cd onefd || exit 2
says 1 "REAL     DAT"
rc 2 0
says 2 "B: is C:\\IMAGES\\DISK1.IMG"
says 3 "ONE      DAT"
says 4 "REAL     DAT"
rc 5 2
says 5 "drive is in use by DOS"
rc 6 0
says 6 "A: is C:\\IMAGES\\DISK2.IMG"
says 7 "ONLY2    DAT"
lacks 7 "REAL     DAT"
says 8 "A: is C:\\IMAGES\\DISK2.IMG"
says 8 "B: is C:\\IMAGES\\DISK1.IMG"
check "one floppy: only A: and B: changed in DOS's tables" samedrives D0.TXT D1.TXT A B
rc 9 0
# DOS had the image's sectors in buffers under A:'s number; UNLOAD
# makes it drop them before the real A: is back
check "before UNLOAD, DOS has A: (the image) in its buffers" \
    sh -c "tr -d '\r' < O17.TXT | grep -q 'buffers for A: [1-9]'"
says 18 "buffers for A: 0"
says 10 "REAL     DAT"
lacks 10 "ONLY2    DAT"
check "after UNLOAD, the real A: reads its own disk" cmp -s OUT/REAL.DAT ../real.dat
check "one floppy: UNLOAD puts DOS's drive tables back" cmp -s OUT/D0.TXT OUT/D2.TXT
rc 11 0
rc 12 2
says 12 "another program hooked INT 2Fh after VFD"
says 13 "B: is C:\\IMAGES\\DISK1.IMG"
says 14 "held"
rc 15 2
says 15 "files are open on the drive"
rc 16 1
says 16 "unrecognized option"
cd ..

# Two real floppy drives: neither is a phantom, so both are refused;
# --replace takes B:, and UNLOAD gives it back.
mkdir -p twofd
cp reala.img twofd/fa.img
cp realb.img twofd/fb.img
cat > twofd/steps.txt <<'EOS'
dir a: >c:\o1.txt
dir b: >c:\o2.txt
dosdump c:\out\d0.txt
vfd mount a: c:\images\disk1.img >c:\o3.txt
call rc 3
vfd mount b: c:\images\disk1.img >c:\o4.txt
call rc 4
vfd mount b: c:\images\disk1.img --replace >c:\o5.txt
call rc 5
dir b: >c:\o6.txt
dir a: >c:\o7.txt
vfd unload >c:\o8.txt
call rc 8
dir b: >c:\o9.txt
dosdump c:\out\d1.txt
EOS
bootc twofd -drive "file=twofd/fa.img,if=floppy,index=0,format=raw" \
    -drive "file=twofd/fb.img,if=floppy,index=1,format=raw"
cd twofd || exit 2
says 1 "REAL     DAT"
says 2 "REALB    DAT"
rc 3 2
says 3 "drive is in use by DOS"
rc 4 2
says 4 "drive is in use by DOS"
rc 5 0
says 6 "ONE      DAT"
says 7 "REAL     DAT"
rc 8 0
says 9 "REALB    DAT"
lacks 9 "ONE      DAT"
check "two floppies: UNLOAD puts DOS's drive tables back" cmp -s OUT/D0.TXT OUT/D1.TXT
cd ..
for f in reala realb; do
    for d in onefd twofd; do
        [ -f $d/f${f#real}.img ] || continue
        check "$d: the real floppy $f is unchanged" cmp -s $d/f${f#real}.img $f.img
    done
done

# One real floppy drive, with a file held open through B:, its alias:
# B: is no phantom then, and VFD must not take it.  0:504h is the BIOS
# data byte IO.SYS keeps for the drive the one floppy last served as:
# set to B:, it does not ask for B:'s diskette (and wait for a key).
mkdir -p onealias
cp reala.img onealias/fa.img
cat > onealias/steps.txt <<'EOS'
dir a: >c:\o1.txt
echo e 0:504 1 >c:\b504.txt
echo q >>c:\b504.txt
debug <c:\b504.txt >nul
hold W b:\real.dat >c:\o2.txt
dosdump c:\out\d0.txt
vfd mount b: c:\images\disk1.img >c:\o3.txt
call rc 3
vfd >c:\o4.txt
dir b: >c:\o5.txt
dosdump c:\out\d1.txt
EOS
bootc onealias -drive "file=onealias/fa.img,if=floppy,index=0,format=raw" \
    -global isa-fdc.fdtypeB=none
cd onealias || exit 2
says 1 "REAL     DAT"
says 2 "held"
rc 3 2
says 3 "files are open on the drive"
says 4 "VFD is not installed"
says 5 "REAL     DAT"
check "one floppy, a file open through B:: DOS's drive tables unchanged" cmp -s OUT/D0.TXT OUT/D1.TXT
cd ..

# An image on a VFD drive, directly or through SUBST, is refused: VFD
# would read it through itself.  Refusals leave both drives as they are.
mformat -C -f 1440 -v OUTER -i outer.img :: &&
mcopy -i outer.img disk2.img ::INNER.IMG || exit 2
cp before.img nested.base.img
mcopy -o -i "nested.base.img@@$HD_OFFSET" outer.img ::IMAGES/OUTER.IMG || exit 2
mkdir -p nested
cat > nested/steps.txt <<'EOS'
vfd mount a: c:\images\outer.img >c:\o1.txt
call rc 1
vfd mount b: a:\inner.img >c:\o2.txt
call rc 2
subst e: a:\ >c:\o3.txt
vfd mount b: e:\inner.img >c:\o4.txt
call rc 4
subst e: /d >nul
vfd mount a: a:\inner.img >c:\o5.txt
call rc 5
vfd mount b: c:\images\disk2.img >c:\o6.txt
call rc 6
vfd mount a: b:\only2.dat >c:\o7.txt
call rc 7
vfd >c:\o8.txt
copy a:\inner.img c:\out\inner.img >nul
copy b:\only2.dat c:\out\only2.dat >nul
EOS
BASE=nested.base.img bootc nested
rm -f nested.base.img
cd nested || exit 2
rc 1 0
rc 2 2
says 2 "the image cannot be on a VFD drive"
rc 4 2
says 4 "the image cannot be on a VFD drive"
rc 5 2
says 5 "the image cannot be on the drive it is put in"
rc 6 0
rc 7 2
says 7 "the image cannot be on a VFD drive"
says 8 "A: is C:\\IMAGES\\OUTER.IMG"
says 8 "B: is C:\\IMAGES\\DISK2.IMG"
check "nested: A: still reads its image" cmp -s OUT/INNER.IMG ../disk2.img
check "nested: B: still reads its image" cmp -s OUT/ONLY2.DAT ../only2.dat
cd ..

# UNLOAD and EJECT when DOS fails to close an image or free VFD's
# memory (FAULT, loaded before VFD so that INT 2Fh stays VFD's): a close
# that fails leaves that image in its drive, VFD installed and DOS's
# tables as they were, so the command can be tried again; a disk error
# while closing, or memory DOS does not free, comes after DOS's drives
# are back and is reported as a failure of an UNLOAD that was done.
mkdir -p unloadf
cat > unloadf/steps.txt <<'EOS'
fault 0 >nul
dosdump c:\out\d0.txt
vfd mount a: c:\images\disk1.img >c:\o1.txt
call rc 1
vfd mount b: c:\images\disk2.img >c:\o2.txt
call rc 2
dosdump c:\out\d1.txt
fault 16 >nul
vfd unload >c:\o3.txt
call rc 3
vfd >c:\o4.txt
dosdump c:\out\d2.txt
dir a: >c:\o5.txt
fault 16 >nul
vfd eject b: >c:\o6.txt
call rc 6
vfd >c:\o7.txt
dir b: >c:\o8.txt
fault 32 >nul
vfd unload >c:\o9.txt
call rc 9
vfd >c:\o10.txt
dosdump c:\out\d3.txt
vfd mount a: c:\images\disk1.img >c:\o11.txt
call rc 11
fault 64 >nul
vfd unload >c:\o12.txt
call rc 12
vfd >c:\o13.txt
dosdump c:\out\d4.txt
EOS
bootc unloadf
cd unloadf || exit 2
rc 1 0
rc 2 0
rc 3 2
says 3 "cannot close the image, so it stays in A:"
lacks 3 "VFD unloaded"
says 4 "A: is C:\\IMAGES\\DISK1.IMG"
says 4 "B: is C:\\IMAGES\\DISK2.IMG"
says 5 "ONE      DAT"
check "a failed close: DOS's drive tables as they were" cmp -s OUT/D1.TXT OUT/D2.TXT
rc 6 2
says 6 "cannot close the image, so it stays in B:"
lacks 6 "ejected"
says 7 "B: is C:\\IMAGES\\DISK2.IMG"
says 8 "ONLY2    DAT"
rc 9 2
says 9 "VFD unloaded"
says 9 "but a disk error was ignored closing an image"
says 10 "VFD is not installed"
check "UNLOAD after an ignored disk error: DOS's drive tables back" cmp -s OUT/D0.TXT OUT/D3.TXT
rc 11 0
rc 12 2
says 12 "VFD unloaded"
says 12 "but DOS did not free its memory"
says 13 "VFD is not installed"
check "UNLOAD, memory not freed: DOS's drive tables back" cmp -s OUT/D0.TXT OUT/D4.TXT
cd ..

# ------------------------------------------------------------------
# Changing disks (M4).  INSERT goes the way M5's chooser will: the image
# is only recorded, then goes in at the next safe point (the entry of
# an INT 21h call with DOS idle), checked as MOUNT checks it, and DOS
# sees a changed disk at its next media check.  Every standard format
# in turn, three times over, each with DIR and a COPY compared; refused
# images, which leave the drive empty with the reason in STATUS; a file
# open on the old disk; an image changed on the host between insertions;
# a change asked for in the middle of a read (MIDSWAP); and a close DOS
# fails at the safe point (FAULT).
cp before.img swap.base.img
fmts="160 180 320 360 720 1200 1440 2880"
for f in $fmts; do
    head -c $((f * 7 + 1234)) /dev/urandom > s$f.dat
    mformat -C -f $f -v F$f -i f$f.img :: &&
    mcopy -i f$f.img s$f.dat ::SWAP.DAT &&
    mcopy -o -i "swap.base.img@@$HD_OFFSET" f$f.img ::IMAGES/F$f.IMG || exit 2
done
mcopy -o -i "swap.base.img@@$HD_OFFSET" disk1.img ::IMAGES/X.IMG &&
mcopy -o -i "swap.base.img@@$HD_OFFSET" bpbbase.img ::IMAGES/BPB.IMG &&
mcopy -o -i "swap.base.img@@$HD_OFFSET" b_SPC3.img ::IMAGES/BADBPB.IMG || exit 2
mkdir -p swap
{
    printf '%s\n' 'fault 0 >nul' 'dosdump c:\out\d0.txt' \
        'vfd mount a: c:\images\disk1.img >c:\o1.txt' 'call rc 1'
    n=10
    for r in 1 2 3; do
        for f in $fmts; do
            printf '%s\n' "vfd insert a: c:\\images\\f$f.img >c:\\o$n.txt" \
                "call rc $n" "dir a: >c:\\o$((n + 1)).txt" \
                "copy a:\\swap.dat c:\\out\\s$f-$r.dat >nul"
            n=$((n + 2))
        done
    done
    cat <<'EOS'
vfd insert a: c:\images\gone.img >c:\o2.txt
call rc 2
vfd >c:\o3.txt
rdsecs a: 1 c:\out\gone.bin >c:\o4.txt
vfd insert a: c:\images\badbpb.img >c:\o5.txt
call rc 5
vfd >c:\o6.txt
vfd insert a: c:\images\disk2.img >c:\o7.txt
call rc 7
dir a: >c:\o8.txt
vfd insert b: c:\images\disk2.img >c:\o9.txt
call rc 9
vfd insert a: c:\images\x.img >c:\o60.txt
call rc 60
vfd insert a: c:\images\f720.img >c:\o61.txt
call rc 61
copy c:\images\f360.img c:\images\x.img >nul
vfd insert a: c:\images\x.img >c:\o64.txt
call rc 64
copy a:\swap.dat c:\out\x360.dat >nul
vfd insert a: c:\images\f720.img >c:\o76.txt
call rc 76
del c:\images\x.img
vfd insert a: c:\images\x.img >c:\o65.txt
call rc 65
vfd >c:\o66.txt
vfd insert a: c:\images\disk1.img >c:\o67.txt
call rc 67
midswap a: 90 c:\images\f1440.img c:\out\mid.bin >c:\o68.txt
call rc 68
vfd >c:\o69.txt
dir a: >c:\o70.txt
fault 16 >nul
vfd insert a: c:\images\disk1.img >c:\o71.txt
call rc 71
vfd >c:\o72.txt
fault 16 >nul
vfd eject a: >c:\o73.txt
call rc 73
vfd eject a: >c:\o74.txt
call rc 74
vfd insert a: c:\images\f720.img >c:\o80.txt
call rc 80
fault 128 >nul
vfd insert a: c:\images\badbpb.img >c:\o81.txt
call rc 81
vfd >c:\o82.txt
vfd insert a: c:\images\f1440.img >c:\o83.txt
call rc 83
vfd >c:\o84.txt
vfd mount a: c:\images\f1440.img >c:\o85.txt
call rc 85
vfd unload >c:\o86.txt
call rc 86
fault 0 >nul
vfd insert a: c:\images\f1440.img >c:\o87.txt
call rc 87
vfd >c:\o88.txt
hostop W c:\images\badbpb.img >c:\o89.txt
hostop W c:\images\f720.img >c:\o90.txt
fault 16 >nul
vfd mount a: c:\images\f720.img >c:\o91.txt
call rc 91
vfd >c:\o92.txt
vfd eject a: >c:\o93.txt
call rc 93
vfd >c:\o94.txt
hostop W c:\images\f1440.img >c:\o95.txt
vfd insert a: c:\images\f720.img >c:\o100.txt
call rc 100
fault 1152 >nul
vfd insert a: c:\images\f1440.img >c:\o101.txt
call rc 101
vfd >c:\o102.txt
fault 0 >nul
vfd insert a: c:\images\f720.img >c:\o103.txt
call rc 103
vfd >c:\o104.txt
hostop W c:\images\f1440.img >c:\o105.txt
dosdump c:\out\d3.txt
fault 2176 >nul
vfd mount b: c:\images\f160.img >c:\o108.txt
call rc 108
vfd >c:\o109.txt
dosdump c:\out\d2.txt
fault 0 >nul
vfd mount b: c:\images\f160.img >c:\o115.txt
call rc 115
fault 2176 >nul
vfd mount a: c:\images\f360.img >c:\o106.txt
call rc 106
vfd >c:\o107.txt
fault 0 >nul
vfd eject b: >c:\o110.txt
call rc 110
vfd >c:\o111.txt
hostop W c:\images\f360.img >c:\o112.txt
hostop W c:\images\f160.img >c:\o113.txt
vfd insert a: c:\images\disk2.img >c:\o96.txt
call rc 96
fault 16 >nul
vfd insert a: c:\images\f160.img >c:\o97.txt
call rc 97
vfd unload >c:\o75.txt
call rc 75
hostop W c:\images\disk2.img >c:\o98.txt
hostop W c:\images\f160.img >c:\o99.txt
hostop W c:\images\f720.img >c:\o114.txt
dosdump c:\out\d1.txt
EOS
} > swap/steps.txt
BASE=swap.base.img bootc swap
cd swap || exit 2
rc 1 0
n=10
for r in 1 2 3; do
    for f in $fmts; do
        rc $n 0
        says $n "A: is C:\\IMAGES\\F$f.IMG, $((f * 2)) sectors in "
        says $((n + 1)) "Volume in drive A is F$f"
        says $((n + 1)) "SWAP     DAT"
        check "swap $r, F$f: COPY of the new disk's file" cmp -s OUT/S$f-$r.DAT ../s$f.dat
        n=$((n + 2))
    done
done
# a missing image: refused, the drive left empty, the reason in STATUS
rc 2 2
says 2 "cannot open 'C:\\IMAGES\\GONE.IMG'"
says 3 "A: is empty: cannot open 'C:\\IMAGES\\GONE.IMG'"
says 4 "error"
rc 5 2
says 5 "BPB is damaged or does not match its size 'C:\\IMAGES\\BADBPB.IMG'"
says 6 "A: is empty: its boot sector's BPB is damaged"
rc 7 0
says 8 "ONLY2    DAT"
rc 9 2
says 9 "not a VFD drive"
rc 60 0
rc 61 0
# an image changed on the host between insertions is taken as it is now
rc 64 0
says 64 "A: is C:\\IMAGES\\X.IMG, 720 sectors"
check "an image changed on the host: its new contents" cmp -s OUT/X360.DAT ../s360.dat
rc 76 0
rc 65 2
says 65 "cannot open 'C:\\IMAGES\\X.IMG'"
says 66 "A: is empty: cannot open"
# asked for in the middle of a read: that read is all from the old disk
rc 67 0
rc 68 0
says 68 "asked 0"
says 68 "read 90"
check "a change asked for during a read: the read is all the old disk" \
    sh -c "head -c $((90 * 512)) ../disk1.img | cmp -s - OUT/MID.BIN"
says 69 "A: is c:\\images\\f1440.img"  # as MIDSWAP gave it
says 70 "Volume in drive A is F1440"
# DOS fails to close the old image at the safe point: the new one is in,
# and EJECT closes the old one (after failing once itself)
rc 71 0
says 72 "A: is C:\\IMAGES\\DISK1.IMG"
rc 73 2
says 73 "DOS will not close an image VFD is done with"
rc 74 0
says 74 "A: ejected"
# (F3) every handle VFD opens is kept until DOS closes it.  DOS fails
# every close (FAULT 128): a refused image's handle and the old image's
# are both kept; no insertion, MOUNT or UNLOAD goes on while they are
# (each would open more), and the drive keeps what it has
rc 80 0
rc 81 2
says 81 "BPB is damaged"
says 82 "A: is empty: its boot sector's BPB is damaged"
says 82 "VFD still holds an image DOS would not close"
rc 83 2
says 83 "DOS would still not close an image VFD is done with"
says 84 "A: is empty"
says 84 "VFD still holds an image DOS would not close"
rc 85 2
says 85 "DOS will not close an image VFD is done with"
rc 86 2
says 86 "DOS will not close an image VFD is done with"
# DOS closes again: the next insertion closes both first, and goes on
rc 87 0
says 87 "A: is C:\\IMAGES\\F1440.IMG"
lacks 88 "still holds"
says 89 "ok"
says 90 "ok"
# MOUNT over the drive's image, and the old one's close fails: kept,
# and EJECT closes it
rc 91 2
says 91 "the old image could not be closed yet"
says 92 "VFD still holds an image DOS would not close"
rc 93 0
lacks 94 "still holds"
says 95 "ok"
# (F7) three handles at one insertion: the sharing probe's (FAULT 1024
# lets it open), the refused image's and the old image's, none closing
# (FAULT 128); all three kept, none lost: the next insertion closes them
# and both images can be opened for writing
rc 100 0
rc 101 2
says 101 "file sharing is not enforced"
says 102 "A: is empty"
says 102 "VFD still holds an image DOS would not close"
rc 103 0
lacks 104 "still holds"
says 105 "ok"
# (F8) a critical error at MOUNT's disk reset after the resident open
# (FAULT 2048), and that handle's close failing (128): kept, never
# lost.  Attaching B:: not attached, DOS's tables as they were; then
# the next MOUNT closes it first.  Replacing A:'s image: A: keeps its
# image; EJECT of B: closes the kept handle
rc 108 2
says 108 "disk error"
lacks 109 "B:"
says 109 "VFD still holds an image DOS would not close"
check "a failed attach leaves DOS's drive tables as they were" cmp -s OUT/D3.TXT OUT/D2.TXT
rc 115 0
rc 106 2
says 106 "disk error"
says 107 "A: is C:\\IMAGES\\F720.IMG"
says 107 "VFD still holds an image DOS would not close"
rc 110 0
lacks 111 "still holds"
says 112 "ok"
says 113 "ok"
# a close failing at the safe point, then UNLOAD: nothing left open
rc 96 0
rc 97 0
rc 75 0
says 98 "ok"
says 99 "ok"
says 114 "ok"
check "M4 swaps: UNLOAD puts DOS's drive tables back" cmp -s OUT/D0.TXT OUT/D1.TXT
cd ..

# (F2, F5, F6) The insertion call and the safe point, driven directly
# by VFDX, with FAULT under VFD (it records the flags each AH=0Bh call
# reaches DOS with, and makes a DOS call from inside a BIOS disk call).
# Each of the safe point's conditions is made to hold in turn while an
# insertion is pending: it waits, nothing is opened or read (the count
# of insertions carried out stays), and it goes in, once, when none
# holds.  The caller's flags, registers, PSP, extended error and INT
# 23h/24h are kept, around both a good insertion and a refused one.
# VFD's driver refuses a request made while it serves one (NEST).
mkdir -p excl
cat > excl/steps.txt <<'EOS'
fault 0 >nul
vfd mount a: c:\images\disk1.img >c:\o1.txt
call rc 1
vfd mount b: c:\images\disk2.img >c:\o2.txt
call rc 2
vfdx flags a: c:\images\f720.img >c:\o3.txt
vfd >c:\o4.txt
vfdx cancel a: c:\images\f1440.img b: c:\images\f360.img >c:\o5.txt
vfd >c:\o6.txt
fault 512 >nul
vfdx gates a: c:\images\f1440.img >c:\o7.txt
fault 0 >nul
vfd >c:\o8.txt
vfdx driver a: c:\images\f720.img >c:\o9.txt
vfd >c:\o10.txt
vfdx running a: c:\images\f1440.img b: c:\images\f160.img >c:\o11.txt
vfd >c:\o12.txt
vfdx state a: c:\images\f720.img c:\images\badbpb.img >c:\o16.txt
vfd >c:\o17.txt
vfdx nest b: >c:\o18.txt
vfdx command a: c:\images\f2880.img >c:\o13.txt
vfd >c:\o14.txt
vfd >c:\o15.txt
EOS
BASE=swap.base.img bootc excl
rm -f swap.base.img
cd excl || exit 2
rc 1 0
rc 2 0
# a request made with DF and the arithmetic flags set (F2): the name
# arrives whole, and the flags go back to the caller, and on to DOS
# (whether the safe point runs or not), as they were
says 3 "insert 0"
says 3 "caller flags kept"
says 3 "registers kept"
says 3 "pending 1"
says 3 "flags to DOS, safe point running: passed on"
says 3 "pending after 0"
says 3 "insertions 1"
says 3 "flags to DOS, idle: passed on"
says 4 "A: is c:\\images\\f720.img, 1440 sectors"
# cancelled, then another drive's asked for at once (F5): accepted, and
# only that one goes in
says 5 "ask 1 0"
says 5 "cancel 0"
says 5 "ask 2 0"
says 5 "pending 1 0"
says 5 "pending 2 1"
says 5 "in 2 1"
says 5 "insertions 1"
says 6 "A: is c:\\images\\f720.img"
says 6 "B: is c:\\images\\f360.img"
# each exclusion (F6): waits, then in once
says 7 "ask 1 0"
says 7 "asked: pending 1 inserted 0"
says 7 "InDOS set: pending 1 inserted 0"
says 7 "critical error set: pending 1 inserted 0"
says 7 "in a BIOS disk call: pending 1 inserted 0"
says 7 "free: pending 0 inserted 1"
says 7 "again: pending 0 inserted 1"
says 7 "DOS calls from the BIOS disk call 1"
says 8 "A: is c:\\images\\f1440.img"
# VFD's driver serving a request, InDOS 0
says 9 "ask 0"
says 9 "driver busy 1"
says 9 "pending then 1"
says 9 "inserted then 0"
says 9 "after: pending 0 inserted 1"
says 10 "A: is c:\\images\\f720.img"
# an insertion going in: another drive's is refused as busy
says 11 "ask 3"
says 11 "pending then 0"
says 11 "insertions 1"
says 12 "A: is c:\\images\\f1440.img"
says 12 "B: is c:\\images\\f360.img"
# the caller's state, with nothing pending, a good image, a refused one
n=$(grep -c "extended error kept" O16.TXT)
check "safe point: the extended error kept (3 times)" [ "$n" = 3 ]
n=$(grep -c "PSP kept" O16.TXT)
check "safe point: the PSP kept (3 times)" [ "$n" = 3 ]
n=$(grep -c "INT 23h, 24h kept" O16.TXT)
check "safe point: INT 23h, 24h kept (3 times)" [ "$n" = 3 ]
n=$(grep -c "pending 0" O16.TXT)
check "safe point: each went in at once (3 times)" [ "$n" = 3 ]
says 17 "A: is empty: its boot sector's BPB is damaged"
# a request to VFD's driver while it serves one (from INT 13h, inside
# it): refused, not ready, and the first goes on, its data right
says 18 "inner 8102"
says 18 "outer 0"
says 18 "same 1"
# a VFD command running: the insertion waits for its end
says 13 "armed"
says 14 "A: takes 'c:\\images\\f2880.img'"
says 15 "A: is c:\\images\\f2880.img"
cd ..

# A file open on the old disk does not stop a change: as with a real
# floppy, DOS then reads the new disk (design.md, "Media change").
mkdir -p swaphold
cat > swaphold/steps.txt <<'EOS'
vfd mount a: c:\images\disk1.img >c:\o1.txt
call rc 1
hold W a:\one.dat >c:\o2.txt
vfd insert a: c:\images\disk2.img >c:\o3.txt
call rc 3
dir a: >c:\o4.txt
EOS
bootc swaphold
cd swaphold || exit 2
rc 1 0
says 2 "held"
rc 3 0
says 3 "A: is C:\\IMAGES\\DISK2.IMG"
says 4 "ONLY2    DAT"
cd ..

# ------------------------------------------------------------------
# The chooser (M5).  MOUNT of a directory lists its images (by name;
# files of other sizes skipped; 64 kept); the hotkey, typed into QEMU
# (tests/keys.py, through its monitor) while FG waits for a key as an
# installer does, opens the chooser over it; arrows, PgUp, PgDn, Home,
# End, Enter and Esc pick; the screen and cursor are put back; the
# image goes in at the next safe point.  An installer (FG INST) reads
# disk 1, has disk 2 chosen, and reads it.  REFRESH sees an image added
# on the host.  In a graphics mode the hotkey changes nothing.
# KBSPY, a keyboard TSR loaded beneath VFD, checks that every call VFD
# passes on (INT 9, 15h, 16h) reaches it with the caller's flags and
# registers; FG KEYS reads keys (extended ones too) with VFD not
# loaded, loaded with no catalog, and with one: the same each time.
# The chooser declines a screen or page it does not fit; marks an image
# put in by a lowercase name; a REFRESH or MOUNT whose directory cannot
# be read to its end (gone, or an error KBSPY makes) changes nothing.
# Last, with a BIOS that says it does not call INT 15h AH=4Fh, and not
# an XT: no hotkey, and keys as without VFD.
cp before.img choose.base.img
cb="choose.base.img@@$HD_OFFSET"
mmd -i "$cb" ::CAT0 ::CAT1 ::CAT2 ::CAT65 ::EXTRA ::CATX || exit 2
head -c 1000 /dev/urandom > odd.img
printf 'notes\r\n' > notes.txt
mcopy -i "$cb" notes.txt ::CAT0/NOTES.TXT && mcopy -i "$cb" odd.img ::CAT0/BAD.IMG &&
mcopy -i "$cb" notes.txt ::CAT1/NOTES.TXT && mcopy -i "$cb" odd.img ::CAT1/ODD.IMG || exit 2
mformat -C -f 720 -v A1 -i a1.img :: && mcopy -i "$cb" a1.img ::CAT1/A1.IMG || exit 2
for d in 1 2 3; do
    printf 'DISK%s\r\n' $d > disk.id
    mformat -C -f 360 -v D$d -i d$d.img :: && mcopy -i d$d.img disk.id ::DISK.ID || exit 2
done
mcopy -i "$cb" d1.img ::CAT2/D1.IMG && mcopy -i "$cb" d2.img ::CAT2/D2.IMG &&
mcopy -i "$cb" d3.img ::EXTRA/D3.IMG || exit 2
# 65 images, written last first: the scan sorts them, and keeps 64
i=64
while [ $i -ge 0 ]; do
    n=$(printf 'I%02d' $i)
    mformat -C -f 160 -v $n -i cat.img :: && mcopy -i "$cb" cat.img ::CAT65/$n.IMG || exit 2
    i=$((i - 1))
done
mcopy -i "$cb" cat.img ::CATX/X1.IMG && mcopy -i "$cb" cat.img ::CATX/X2.IMG || exit 2
mkdir -p choose
cat > choose/steps.txt <<'EOS'
kbspy load >c:\o23.txt
fg keys k0 >c:\o24.txt
kbspy report >c:\o25.txt
vfd mount b: c:\extra\d3.img >c:\o26.txt
call rc 26
fg keys kn >c:\o27.txt
vfd eject b: >nul
vfd mount a: c:\cat0 >c:\o1.txt
call rc 1
vfd mount a: c:\cat65 >c:\o2.txt
call rc 2
fg keys k1 >c:\o28.txt
vfd >c:\o3.txt
fg wait w1 >c:\o4.txt
vfd >c:\o5.txt
fg wait w2 >c:\o6.txt
vfd >c:\o7.txt
fg wait w3 >c:\o8.txt
vfd >c:\o9.txt
fg wait w4 >c:\o10.txt
vfd >c:\o11.txt
vfd mount a: c:\cat2 >c:\o12.txt
call rc 12
fg inst i1 >c:\o13.txt
copy c:\extra\d3.img c:\cat2 >nul
vfd refresh >c:\o14.txt
call rc 14
fg wait w5 >c:\o15.txt
vfd >c:\o16.txt
vfdx flags a: c:\cat2\d2.img >c:\o29.txt
vfd >c:\o30.txt
fg wait w8 >c:\o31.txt
vfd mount a: c:\cat1 >c:\o17.txt
call rc 17
fg graph g1 >c:\o18.txt
vfd >c:\o19.txt
fg wait w6 >c:\o20.txt
fg wait w7 >c:\o22.txt
fg narrow n1 >c:\o32.txt
fg short n2 >c:\o33.txt
fg offset n3 >c:\o34.txt
fg page n4 >c:\o35.txt
fg bda c1 487=00 462=03 44e=3000 44c=1000 >c:\o50.txt
fg bda c2 487=00 462=04 44e=4000 44c=1000 >c:\o51.txt
fg bda m1 m7 487=00 >c:\o52.txt
fg bda m2 m7 487=00 462=01 44e=1000 >c:\o53.txt
fg bda p1 44c=f00 >c:\o54.txt
fg bda p2 462=01 44e=800 >c:\o55.txt
kbspy hold >c:\o56.txt
kbspy report >c:\o36.txt
vfd mount a: c:\catx >c:\o37.txt
call rc 37
vfd insert a: c:\extra\d3.img >nul
del c:\catx\x1.img
del c:\catx\x2.img
rd c:\catx
vfd refresh >c:\o38.txt
call rc 38
vfd >c:\o39.txt
vfd mount a: c:\cat65 >c:\o40.txt
call rc 40
kbspy fail 4f 31 3
vfd refresh >c:\o41.txt
call rc 41
kbspy fail 4e 5
vfd refresh >c:\o42.txt
call rc 42
kbspy fail 4f 31 3
vfd mount a: c:\cat2 >c:\o43.txt
call rc 43
vfd >c:\o44.txt
vfd unload >c:\o21.txt
call rc 21
kbspy noc0
vfd mount a: c:\cat2 >c:\o45.txt
call rc 45
fg keys k2 >c:\o46.txt
fg wait w9 >c:\o47.txt
vfd hotkey >c:\o49.txt
vfd unload >c:\o48.txt
call rc 48
kbspy c0
EOS
cat > choose/keys.txt <<'EOS'
# k0, kn, k1: keys read with AH=10h and 00h, extended ones too (eight
# keys for eight reads: SeaBIOS's AH=00h returns F12 too)
wait k0
key a up f12 kp_enter a up kp_enter b
wait kn
key a up f12 kp_enter a up kp_enter b
wait k1
key a up f12 kp_enter a up kp_enter b
# w1: the chooser as it opens, then End, Enter
wait w1
key ctrl-alt-f12
until VFD A:
screen s1
key end
until I63
screen s2
key ret
key x
# w2: Home, Up (nothing above), Down three times
wait w2
key ctrl-alt-f12
until VFD A:
key home up down down down
sleep 1
screen s3
key ret
key x
# w3: from I03, the image in the drive: PgDn, PgDn, PgUp, Down
wait w3
key ctrl-alt-f12
until VFD A:
key pgdn pgdn pgup down
sleep 1
screen s4
key ret
key x
# w4: Down, then Esc: nothing changes
wait w4
key ctrl-alt-f12
until VFD A:
key down esc
key x
# i1: the installer asks for disk 2
wait i1
key ctrl-alt-f12
until VFD A:
screen s5
key down ret
key ret
# w5: after REFRESH, the third image
wait w5
key ctrl-alt-f12
until VFD A:
screen s6
key end ret
key x
# w8: the image in the drive, put in by a lowercase name: marked
wait w8
key ctrl-alt-f12
until VFD A:
screen s9
key esc
gone VFD A:
key x
# g1: graphics: the hotkey does nothing visible
wait g1
key ctrl-alt-f12
sleep 2
key x
# w6: and it does not open later either
wait w6
sleep 2
screen s7
key x
# w7: the hotkey held down: the chooser opens, Esc closes it while the
# hotkey is still down, and the key repeating (F12 going down again, as
# a keyboard repeats a key held down) does not open it again
wait w7
down ctrl alt f12
until VFD A:
down esc
up esc
gone VFD A:
down f12 f12
up f12 alt ctrl
sleep 2
screen s8
key x
# n1 to n4: a screen or page the chooser does not fit: declined
wait n1
key ctrl-alt-f12
sleep 2
screen s11
key x
wait n2
key ctrl-alt-f12
sleep 2
screen s12
key x
wait n3
key ctrl-alt-f12
sleep 2
screen s13
key x
wait n4
key ctrl-alt-f12
sleep 2
screen s14
key x
# c1, m1: a CGA's last page (3, at 3000h, in its 16K), an MDA's only
# page (mode 7, its 4K), as the BIOS data says (no EGA's state): the
# chooser opens there; c2, m2: a page past them, p1: a page size too
# small for the screen, p2: a page start that is not page x size:
# declined
wait c1
at bb000
key ctrl-alt-f12
until VFD A:
screen s21
key esc
gone VFD A:
at b8000
key x
wait c2
key ctrl-alt-f12
sleep 2
screen s22
key x
wait m1
at b0000
key ctrl-alt-f12
until VFD A:
screen s23
key esc
gone VFD A:
at b8000
key x
wait m2
at b0000
key ctrl-alt-f12
sleep 2
screen s24
at b8000
key x
wait p1
key ctrl-alt-f12
sleep 2
screen s25
key x
wait p2
key ctrl-alt-f12
sleep 2
screen s26
key x
# h1: the hotkey while VFD holds the chooser off (inside an INT 13h
# call): VFD's wait sleeps meanwhile, and the key typed is read; h2:
# once out, the chooser opens
wait h1
key ctrl-alt-f12
sleep 3
screen s27
key a
wait h2
until VFD A:
key esc
gone VFD A:
key x
# k2, w9: no hotkey (the BIOS does not call INT 15h AH=4Fh, not an XT):
# FG gets Ctrl+Alt+F12 itself
wait k2
key a up f12 kp_enter a up kp_enter b
wait w9
key ctrl-alt-f12
EOS
BASE=choose.base.img KEYS=$work/choose/keys.txt bootc choose
rm -f choose.base.img
cd choose || exit 2
rc 1 2
says 1 "no floppy images (160K to 2.88M) in 'C:\\CAT0'"
rc 2 0
says 2 "A: is C:\\CAT65\\I00.IMG, 320 sectors"
says 2 "A: chooses from 'C:\\CAT65': 64 images (1 more not listed), Ctrl+Alt+F12"
says 3 "A: chooses from 'C:\\CAT65': 64 images"
# the list, sorted, from the top, the image in the drive selected
check "chooser: its title" grep -q "VFD A: C:.CAT65" s1
check "chooser: I00 selected and marked as in the drive" grep -q '^S|.*| \* I00      IMG    160K' s1
check "chooser: I14 is the last line shown" sh -c "grep -q 'I14      IMG' s1 && ! grep -q 'I15' s1"
check "chooser: End shows I49 to I63, I63 selected" \
    sh -c "grep -q '^S|.*I63      IMG' s2 && grep -q 'I49      IMG' s2 && ! grep -q 'I48 ' s2 && ! grep -q I64 s2"
check "chooser: the help line" grep -q "read-only = ^v Enter Esc" s1
says 4 "key 2D"
says 4 "screen kept"
says 4 "cursor kept"
says 4 "cursor shape kept"
says 5 "A: is C:\\CAT65\\I63.IMG"
check "chooser: Home, Up, Down x3 selects I03" grep -q '^S|.*I03      IMG' s3
says 6 "key 2D"
says 7 "A: is C:\\CAT65\\I03.IMG"
check "chooser: from I03, PgDn, PgDn, PgUp, Down selects I19" grep -q '^S|.*I19      IMG' s4
says 9 "A: is C:\\CAT65\\I19.IMG"
says 10 "key 2D"
says 10 "screen kept"
says 11 "A: is C:\\CAT65\\I19.IMG"
# an installer: disk 1, the chooser, disk 2
rc 12 0
says 12 "A: chooses from 'C:\\CAT2': 2 images"
check "chooser: D1 and D2 listed" sh -c "grep -q '^S|.*\* D1       IMG    360K' s5 && grep -q 'D2       IMG    360K' s5"
says 13 "read: DISK1"
says 13 "key 1C"
says 13 "screen kept"
says 13 "cursor kept"
says 13 "read: DISK2"
# REFRESH
rc 14 0
says 14 "A: chooses from 'C:\\CAT2': 3 images"
check "chooser: D3 listed after REFRESH" grep -q 'D3       IMG' s6
says 15 "key 2D"
says 16 "A: is C:\\CAT2\\D3.IMG"
# one image among other files; graphics
rc 17 0
says 17 "A: chooses from 'C:\\CAT1': 1 image,"
says 18 "key 2D"
says 18 "video kept"
says 18 "mode kept"
says 19 "A: is C:\\CAT1\\A1.IMG"
says 20 "key 2D"
check "chooser: the hotkey in graphics mode does not open it later" sh -c "! grep -q 'VFD A:' s7"
says 22 "key 2D"
says 22 "screen kept"
check "chooser: a held hotkey opens it once" sh -c "! grep -q 'VFD A:' s8"
# keys: as without VFD, with a catalog or not; KBSPY's calls unchanged
for k in 24 27 28 46; do
    for e in "10h: 1E61" "10h: 48E0" "10h: 8600" "10h: E00D" "00h: 1E61" "00h: 4800" "00h: 1C0D" "00h: 3062"; do
        says $k "$e"
    done
done
says 24 "registers kept"
check "keys: no line has a register changed" sh -c "! grep -q 'registers changed' O24.TXT O27.TXT O28.TXT O46.TXT"
check "keys: VFD with no catalog reads them as without it" cmp -s O24.TXT O27.TXT
check "keys: VFD with a catalog reads them as without it" cmp -s O24.TXT O28.TXT
check "keys: VFD with no hotkey reads them as without it" cmp -s O24.TXT O46.TXT
for k in 25 36; do
    says $k "int9: called, flags changed 0"
    says $k "int15: called, flags changed 0"
    says $k "int16: called, flags changed 0"
    says $k "int15 4Fh: called"
    says $k "int15 E9h, flags set: flags kept, registers kept"
    says $k "int15 E9h, flags clear: flags kept, registers kept"
done
says 36 "2D AD"
# the image put in by a lowercase name
says 30 "A: is c:\\cat2\\d2.img"
check "chooser: D2, put in by a lowercase name, marked and selected" grep -q '^S|.*\* D2       IMG' s9
says 31 "screen kept"
# a screen or page it does not fit
n=11
for k in 32 33 34 35; do
    says $k "key 2D"
    says $k "screen kept"
    says $k "cursor kept"
    says $k "cursor shape kept"
    check "chooser: declined (s$n)" sh -c "! grep -q 'VFD A:' s$n"
    n=$((n + 1))
done
# the adapter's memory and the page, as the BIOS data says
for k in 50 51 52 53 54 55; do
    says $k "key 2D"
    says $k "screen kept"
    says $k "cursor kept"
    says $k "cursor shape kept"
done
check "chooser: on a CGA's page 3" grep -q 'VFD A:' s21
check "chooser: on an MDA" grep -q 'VFD A:' s23
for n in 22 24 25 26; do
    check "chooser: declined (s$n)" sh -c "! grep -q 'VFD A:' s$n"
done
# held off: asleep, not polling; the key read; then the chooser
says 56 "held: key 1E61"
says 56 "then: key 2D"
check "chooser: held off while VFD is busy" sh -c "! grep -q 'VFD A:' s27"
check "chooser: a wait held off sleeps (a peek a tick or so)" sh -c '
    l=$(tr -d "\r" < O56.TXT | grep "^held:")
    p=$(echo "$l" | sed "s/.*peeks \([0-9]*\).*/\1/")
    t=$(echo "$l" | sed "s/.*ticks \([0-9]*\).*/\1/")
    [ "$t" -ge 40 ] && [ "$p" -le $((t * 3 + 20)) ]'
# a directory that cannot be read: nothing changes
rc 37 0
rc 38 2
says 38 "cannot list the directory 'C:\\CATX' (DOS error 3)"
says 39 "A: chooses from 'C:\\CATX': 2 images"
says 39 "A: is C:\\EXTRA\\D3.IMG"
rc 40 0
rc 41 2
says 41 "cannot list the directory 'C:\\CAT65' (DOS error 31)"
rc 42 2
says 42 "cannot list the directory 'C:\\CAT65' (DOS error 5)"
rc 43 2
says 43 "cannot list the directory 'C:\\CAT2' (DOS error 31)"
says 44 "A: chooses from 'C:\\CAT65': 64 images (1 more not listed)"
says 44 "A: is C:\\CAT65\\I00.IMG"
rc 21 0
# no hotkey
rc 45 0
says 45 "no hotkey"
says 47 "key 8C"
says 49 "hotkey Ctrl+Alt+F12"
says 49 "vfd: no hotkey (the keyboard BIOS offers no safe way to take it)"
says 47 "screen kept"
rc 48 0
cd ..

# ------------------------------------------------------------------
# The hotkey and the program's state (M6).  VFD HOTKEY says the hotkey
# and makes it another (combinations refused: no Ctrl or Alt, an unknown
# key, two keys, a modifier twice, no key); the old hotkey then reaches
# the program; the new one opens the chooser, only with exactly its
# modifiers down; a letter works.  Keys typed ahead before the hotkey
# reach the program after the chooser, not the chooser; the lock and
# Insert toggles pressed in the chooser are put back.  The chooser on
# page 1, in 40 columns and in 50 rows: the screen, cursor and video
# state kept.
cp before.img hotkey.base.img
hb="hotkey.base.img@@$HD_OFFSET"
mmd -i "$hb" ::HK || exit 2
for n in H1 H2 H3; do
    mformat -C -f 160 -v $n -i hk.img :: && mcopy -i "$hb" hk.img ::HK/$n.IMG || exit 2
done
mkdir -p hotkey
cat > hotkey/steps.txt <<'EOS'
vfd hotkey >c:\o1.txt
call rc 1
vfd mount a: c:\hk >c:\o2.txt
call rc 2
vfd hotkey >c:\o3.txt
call rc 3
vfd hotkey f5 >c:\o4.txt
call rc 4
vfd hotkey ctrl+alt+del >c:\o5.txt
call rc 5
vfd hotkey ctrl+alt+f5+f6 >c:\o6.txt
call rc 6
vfd hotkey ctrl+ctrl+f5 >c:\o7.txt
call rc 7
vfd hotkey ctrl+ >c:\o8.txt
call rc 8
vfd hotkey ctrl++f5 >c:\o30.txt
call rc 30
vfd hotkey +f5 >c:\o31.txt
call rc 31
vfd hotkey ctrl+a+b >c:\o32.txt
call rc 32
vfd hotkey ctrl+f13 >c:\o33.txt
call rc 33
vfd hotkey ctrl+f0 >c:\o34.txt
call rc 34
vfd hotkey ctrl+aa >c:\o35.txt
call rc 35
vfd hotkey alt+shift+shift+f1 >c:\o36.txt
call rc 36
vfd hotkey ctrl+alt >c:\o37.txt
call rc 37
vfd hotkey shift+f5 >c:\o38.txt
call rc 38
vfd hotkey >c:\o39.txt
vfd hotkey ctrl+f1 >>c:\o40.txt
vfd hotkey ctrl+f2 >>c:\o40.txt
vfd hotkey ctrl+f3 >>c:\o40.txt
vfd hotkey ctrl+f4 >>c:\o40.txt
vfd hotkey ctrl+f5 >>c:\o40.txt
vfd hotkey ctrl+f6 >>c:\o40.txt
vfd hotkey ctrl+f7 >>c:\o40.txt
vfd hotkey ctrl+f8 >>c:\o40.txt
vfd hotkey ctrl+f9 >>c:\o40.txt
vfd hotkey ctrl+f10 >>c:\o40.txt
vfd hotkey ctrl+f11 >>c:\o40.txt
vfd hotkey ctrl+f12 >>c:\o40.txt
vfd hotkey ctrl+a >>c:\o40.txt
vfd hotkey ctrl+b >>c:\o40.txt
vfd hotkey ctrl+c >>c:\o40.txt
vfd hotkey ctrl+d >>c:\o40.txt
vfd hotkey ctrl+e >>c:\o40.txt
vfd hotkey ctrl+f >>c:\o40.txt
vfd hotkey ctrl+g >>c:\o40.txt
vfd hotkey ctrl+h >>c:\o40.txt
vfd hotkey ctrl+i >>c:\o40.txt
vfd hotkey ctrl+j >>c:\o40.txt
vfd hotkey ctrl+k >>c:\o40.txt
vfd hotkey ctrl+l >>c:\o40.txt
vfd hotkey ctrl+m >>c:\o40.txt
vfd hotkey ctrl+n >>c:\o40.txt
vfd hotkey ctrl+o >>c:\o40.txt
vfd hotkey ctrl+p >>c:\o40.txt
vfd hotkey ctrl+q >>c:\o40.txt
vfd hotkey ctrl+r >>c:\o40.txt
vfd hotkey ctrl+s >>c:\o40.txt
vfd hotkey ctrl+t >>c:\o40.txt
vfd hotkey ctrl+u >>c:\o40.txt
vfd hotkey ctrl+v >>c:\o40.txt
vfd hotkey ctrl+w >>c:\o40.txt
vfd hotkey ctrl+x >>c:\o40.txt
vfd hotkey ctrl+y >>c:\o40.txt
vfd hotkey ctrl+z >>c:\o40.txt
vfd hotkey ctrl+0 >>c:\o40.txt
vfd hotkey ctrl+1 >>c:\o40.txt
vfd hotkey ctrl+2 >>c:\o40.txt
vfd hotkey ctrl+3 >>c:\o40.txt
vfd hotkey ctrl+4 >>c:\o40.txt
vfd hotkey ctrl+5 >>c:\o40.txt
vfd hotkey ctrl+6 >>c:\o40.txt
vfd hotkey ctrl+7 >>c:\o40.txt
vfd hotkey ctrl+8 >>c:\o40.txt
vfd hotkey ctrl+9 >>c:\o40.txt
vfd hotkey F5+ShIfT+cTrL >c:\o41.txt
vfd hotkey ALT+CTRL+SHIFT+z >c:\o42.txt
vfd hotkey a+Alt >c:\o43.txt
vfd hotkey ctrl+shift+f5 >c:\o9.txt
call rc 9
vfd >c:\o10.txt
fg wait w1 >c:\o11.txt
fg wait w2 >c:\o12.txt
fg wait w3 >c:\o13.txt
vfd >c:\o14.txt
vfd hotkey alt+v >c:\o15.txt
call rc 15
fg wait w4 >c:\o16.txt
fg wait w6 >c:\o44.txt
fg wait w7 >c:\o45.txt
fg wait w8 >c:\o46.txt
vfd hotkey ctrl+alt+f12 >nul
fg ahead a1 >c:\o17.txt
vfd >c:\o18.txt
fg locks w5 >c:\o19.txt
fg bda p1 p1 >c:\o20.txt
fg bda m1 m1 >c:\o21.txt
fg bda r1 r50 >c:\o22.txt
vfd unload >c:\o23.txt
call rc 23
kbflag 0 >c:\o47.txt
vfd mount a: c:\hk >c:\o48.txt
vfd hotkey ctrl+alt+f11 >c:\o49.txt
call rc 49
vfd hotkey ctrl+alt+f10 >c:\o50.txt
vfd unload >nul
kbflag 1 >c:\o51.txt
EOS
cat > hotkey/keys.txt <<'EOS'
# w1: the old hotkey goes to the program
wait w1
key ctrl-alt-f12
# w2: the new one with a modifier more: to the program too
wait w2
key ctrl-alt-shift-f5
# w3: the new one: Down, Enter
wait w3
key ctrl-shift-f5
until VFD A:
screen s3
key down ret
key x
# w4: Alt+V
wait w4
key alt-v
until VFD A:
key esc
gone VFD A:
key x
# w6: Alt+V, Alt let go before V, V repeating: V still taken, until
# its release
wait w6
down alt v
until VFD A:
key esc
gone VFD A:
up alt
down v
down v
up v
key x
# w7: V alone: the program's
wait w7
key v
# w8: Alt+V pressed afresh: the chooser
wait w8
key alt-v
until VFD A:
key esc
gone VFD A:
key x
# a1: a and Enter typed ahead, then the hotkey; Down, Esc in the chooser
wait a1
key a ret
key ctrl-alt-f12
until VFD A:
key down esc
gone VFD A:
key x
# w5: Caps, Num and Scroll Lock and Insert pressed in the chooser;
# then, the program's again, each pressed, and keys they change
wait w5
key ctrl-alt-f12
until VFD A:
key caps_lock num_lock scroll_lock insert
sleep 1
key esc
gone VFD A:
key x
key caps_lock a kp_8
key num_lock kp_8
key scroll_lock a
key insert
key caps_lock num_lock scroll_lock insert
key a esc
# p1: page 1 active
wait p1
at b9000
key ctrl-alt-f12
until VFD A:
screen s5
key esc
gone VFD A:
at b8000
key x
# m1: 40 columns
wait m1
key ctrl-alt-f12
until VFD A:
screen s6
key esc
gone VFD A:
key x
# r1: 50 rows
wait r1
key ctrl-alt-f12
until VFD A:
screen s7
key esc
gone VFD A:
key x
EOS
BASE=hotkey.base.img KEYS=$work/hotkey/keys.txt bootc hotkey
cd hotkey || exit 2
rc 1 2
says 1 "VFD is not installed"
rc 2 0
says 2 "A: chooses from 'C:\\HK': 3 images, Ctrl+Alt+F12"
rc 3 0
says 3 "hotkey Ctrl+Alt+F12"
rc 4 1
says 4 "a hotkey needs Ctrl or Alt, or it would take ordinary typing: 'F5'"
for k in 5 6 7 8; do
    rc $k 1
    says $k "not a hotkey (Ctrl, Alt, Shift and one of F1-F12, A-Z, 0-9, joined by +):"
done
rc 9 0
says 9 "hotkey Ctrl+Shift+F5"
says 10 "A: chooses from 'C:\\HK': 3 images, Ctrl+Shift+F5"
says 11 "key 8C"
says 11 "screen kept"
says 12 "screen kept"
check "hotkey: the new one opens the chooser" grep -q '^S|.*\* H1       IMG    160K' s3
says 13 "key 2D"
says 13 "screen kept"
says 14 "A: is C:\\HK\\H2.IMG"
rc 15 0
says 15 "hotkey Alt+V"
says 16 "key 2D"
says 16 "screen kept"
says 17 "keys 1E 1C 2D"
says 18 "A: is C:\\HK\\H2.IMG"
says 19 "key 2D"
says 19 "screen kept"
says 19 "toggles kept"
for l in "lights agree" "1E41 40 lights agree" "4800 40 lights agree" \
         "4838 60 lights agree" "1E41 70 lights agree" "52E0 70 lights agree" \
         "52E0 00 lights agree" "1E61 00 lights agree" "011B 00 lights agree"; do
    says 19 "$l"
done
check "hotkey: the lock keys, in order, after the chooser" sh -c \
    "tr -d '\r' <O19.TXT | grep -A9 'toggles kept' | tail -8 | cut -c1-7 | tr '\n' ' ' |
     grep -qx '1E41 40 4800 40 4838 60 1E41 70 52E0 70 52E0 00 1E61 00 011B 00 '"
# F4: a hotkey once taken is taken until released
says 44 "key 2D"
says 44 "screen kept"
says 45 "key 2F"
says 46 "key 2D"
says 46 "screen kept"
# the grammar: refused, the hotkey unchanged; every key; any case, any
# order
for k in 30 31 32 33 34 35 36 37; do
    rc $k 1
    says $k "not a hotkey (Ctrl, Alt, Shift and one of F1-F12, A-Z, 0-9, joined by +):"
done
rc 38 1
says 38 "a hotkey needs Ctrl or Alt, or it would take ordinary typing: 'SHIFT+F5'"
says 39 "hotkey Ctrl+Alt+F12"
for n in F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 A B C D E F G H I J K L M \
         N O P Q R S T U V W X Y Z 0 1 2 3 4 5 6 7 8 9; do
    says 40 "hotkey Ctrl+$n"
done
check "hotkey: 48 key names" [ "$(grep -c '^hotkey Ctrl+' O40.TXT)" -eq 48 ]
says 41 "hotkey Ctrl+Shift+F5"
says 42 "hotkey Ctrl+Alt+Shift+Z"
says 43 "hotkey Alt+A"
check "chooser: on page 1" grep -q 'VFD A:' s5
check "chooser: in 40 columns" grep -q 'VFD A:' s6
check "chooser: in 50 rows" grep -q 'VFD A:' s7
for k in 20 21 22; do
    says $k "key 2D"
    says $k "screen kept"
    says $k "cursor kept"
    says $k "cursor shape kept"
    says $k "video state kept"
    says $k "toggles kept"
done
rc 23 0
# a BIOS that reports no enhanced keyboard (phaistos's, with one that
# has F12): F10 the default; F11 or F12 set, with the way back
says 47 "kbflag 0"
says 48 "A: chooses from 'C:\\HK': 3 images, Ctrl+Alt+F10"
rc 49 0
says 49 "vfd: the BIOS reports no enhanced keyboard, but many send F11 and F12 anyway:"
says 49 "     if this hotkey does nothing, choose one without them (Ctrl+Alt+F10)"
says 49 "hotkey Ctrl+Alt+F11"
lacks 50 "enhanced keyboard"
says 50 "hotkey Ctrl+Alt+F10"
says 51 "kbflag 1"
cd ..

# ------------------------------------------------------------------
# The BIOS's keyboard buffer (M6 review).  FG RING makes it another
# while the hotkey is pressed: where VFD cannot be sure of it (odd, a
# head or tail outside it or off a key, too small, over the BIOS's or
# DOS's data, one of BDA 480h and 482h 0, more than 32 keys in it) the
# chooser does not open and nothing changes; where it can (the PC's
# buffer wrapped, empty or full; one of 40 places at FG's, holding 32
# keys) the chooser opens and the keys are back as they were.  FG TEAR:
# keys a keyboard TSR puts in the buffer as the chooser closes come
# after those typed ahead, the newest dropped if they do not fit, and
# none of the keys typed ahead are in the buffer until the screen is
# back.
mkdir -p kbring
cat > kbring/steps.txt <<'EOS'
vfd mount a: c:\hk >c:\o1.txt
call rc 1
fg ring d1 d +1 +41 +1 +1 >c:\o2.txt
fg ring d2 d +0 +40 +40 +0 >c:\o3.txt
fg ring d3 d 1e 3e 1f 1e >c:\o4.txt
fg ring d4 d 1e 3e 1e 50 >c:\o5.txt
fg ring d5 d +0 +1e +0 +4 >c:\o6.txt
fg ring d6 d 1e 60 1e 22 >c:\o7.txt
fg ring d7 d 0 3e 1e 1e >c:\o8.txt
fg ring d8 d +0 +50 +0 +42 >c:\o9.txt
fg ring d9 d 100 140 100 104 >c:\o10.txt
fg ring k1 k 1e 3e 3a 22 >c:\o11.txt
fg ring k2 k 1e 3e 2a 2a >c:\o12.txt
fg ring k3 k 1e 3e 20 1e >c:\o13.txt
fg ring k4 k +0 +50 +40 +30 >c:\o14.txt
fg tear t1 4 >c:\o15.txt
fg tear t2 3 >c:\o16.txt
vfd unload >c:\o17.txt
call rc 17
EOS
{
    for m in d1 d2 d3 d4 d5 d6 d7 d8 d9; do
        printf 'wait %s\nkey ctrl-alt-f12\nsleep 4\nkey x\n' $m
    done
    for m in k1 k2 k3 k4; do
        printf 'wait %s\nkey ctrl-alt-f12\nuntil VFD A:\nkey esc\ngone VFD A:\nkey x\n' $m
    done
    printf 'wait t1\nkey a b c d e f g h i j k l m\nkey ctrl-alt-f12\nuntil VFD A:\nkey esc\ngone VFD A:\n'
    # (no "gone" at the end: QEMU may be off by then)
    printf 'wait t2\nkey a ret\nkey ctrl-alt-f12\nuntil VFD A:\nkey down esc\n'
} > kbring/keys.txt
BASE=hotkey.base.img KEYS=$work/kbring/keys.txt bootc kbring
rm -f hotkey.base.img
cd kbring || exit 2
rc 1 0
for k in 2 3 4 5 6 7 8 9 10 11 12 13 14; do
    says $k "key 2D"
    says $k "screen kept"
    says $k "cursor kept"
    says $k "cursor shape kept"
    says $k "video state kept"
    says $k "toggles kept"
    says $k "ring kept"
done
says 15 "keys 1E 30 2E 20 12 21 22 23 17 24 25 26 32 30 31"
check "kbring: typed ahead first, then 2 of the 4 put as it closes" sh -c \
    "tr -d '\r' <O15.TXT | grep -qx 'keys 1E 30 2E 20 12 21 22 23 17 24 25 26 32 30 31 '"
check "kbring: typed ahead first, then the 3 put as it closes" sh -c \
    "tr -d '\r' <O16.TXT | grep -qx 'keys 1E 1C 30 31 32 '"
says 15 "teardown saw 00 keys"
says 16 "keys 1E 1C 30 31 32"
says 16 "teardown saw 00 keys"
rc 17 0
cd ..

# ------------------------------------------------------------------
# Read-write mounts (M7; design.md, D7, D11, "Writable media").  Every
# image written is a scratch copy made here.  RW holds W1 (1.44M, as
# DISK1), W2 (360K), WF (for the host's write failure), NW (never
# written), RO (read-only attribute); RWD two 360K images for the
# chooser; RW\SRC the files copied in.  The images' dates are 2000-01-01,
# so that a written one's new date shows.  BUFFERS=60, so that DOS's
# buffers would keep image sectors if MOUNT did not drop them (S5).
head -c 30000 /dev/urandom > n1.dat
head -c 7000 /dev/urandom > n2.dat
head -c 1536 /dev/urandom > secs.bin
head -c 32768 /dev/urandom > frag.bin
mformat -C -f 1440 -v W1 -i w1.img :: &&
mcopy -i w1.img one.dat ::ONE.DAT &&
mmd -i w1.img ::DIR &&
mcopy -i w1.img two.dat ::DIR/TWO.DAT || exit 2
mformat -C -f 360 -v W2 -i w2.img :: &&
mcopy -i w2.img only2.dat ::ONLY2.DAT || exit 2
mformat -C -f 1440 -v WF -i wf.img :: || exit 2
mformat -C -f 720 -v NW -i nw.img :: &&
mcopy -i nw.img two.dat ::TWO.DAT || exit 2
cp w2.img ro.img
mformat -C -f 360 -v D1 -i d1.img :: &&
mformat -C -f 360 -v D2 -i d2.img :: || exit 2
touch -d '2000-01-01 12:00' w1.img w2.img wf.img nw.img ro.img d1.img d2.img
cp before.img rw.base.img
rb="rw.base.img@@$HD_OFFSET"
mmd -i "$rb" ::RW ::RW/SRC ::RWD || exit 2
for f in W1 W2 WF NW RO; do
    mcopy -m -i "$rb" "$(echo $f | tr A-Z a-z).img" "::RW/$f.IMG" || exit 2
done
mattrib -i "$rb" +r ::RW/RO.IMG || exit 2
# answers to VFD's question (rwconf)
printf 'y\r\n' > yes.txt
printf 'n\r\n' > no.txt
: > empty.txt
mcopy -i "$rb" yes.txt ::RW/YES.TXT && mcopy -i "$rb" no.txt ::RW/NO.TXT &&
mcopy -i "$rb" empty.txt ::RW/EMPTY.TXT || exit 2
mcopy -m -i "$rb" d1.img ::RWD/D1.IMG && mcopy -m -i "$rb" d2.img ::RWD/D2.IMG &&
mcopy -i "$rb" n1.dat ::RW/SRC/N1.DAT && mcopy -i "$rb" n2.dat ::RW/SRC/N2.DAT &&
mcopy -i "$rb" secs.bin ::RW/SRC/SECS.BIN && mcopy -i "$rb" frag.bin ::RW/SRC/FRAG.BIN || exit 2
printf 'FILES=30\r\nBUFFERS=60\r\n' > rwconfig.sys
mcopy -o -i "$rb" rwconfig.sys ::CONFIG.SYS || exit 2

# rwimg BOOT NAME: the image ::RW/NAME.IMG of BOOT's disk, to got.img
rwimg() { rm -f got.img; mcopy -n -i "$1/hd.img@@$HD_OFFSET" "::RW/$2.IMG" got.img; }

# The rw boot: refusals; DOS writes (create, copy, delete, rename,
# directory) and INT 26h on a --rw W1; host access to it refused
# (S4); a swap to W2 and back, EJECT and MOUNT again; DIRTY's disk
# changes with a file open to write (refused with no yes, a stale one,
# one replaced, one reused; with a yes, to W2 and back to W1: they go
# on, as a floppy's do, DOS's buffers written to W1 first; the file closed
# with W1 back in gets its size there, and W2 nothing), then with a
# buffer of W1's directory dirty in DOS, renaming DIRTY.TX2 to DIRTY.TX3
# (it goes to W1, not W2); INT 26h across FRAG.IMG's extents; the
# host's writes failing (WF); NW mounted --rw and ejected unwritten;
# W1 put in by an insertion (at the safe point), with no buffer of
# DOS's holding one of its sectors after its checks (S5), then
# written; W1, ejected, copied through DOS (S5), and first read in
# part through DOS, so that BUFS shows it would see such a buffer.  PWRITE: a write the
# host fails part way, inside one run of W1's sectors on C: and across
# two of FRAG's, a track at a time (as IO.SYS writes): the count VFD
# returns is what is on the host.  STACKS: VFD's stacks never filled,
# after all that (DIRTY's dirty buffer written from inside the safe
# point, WFAIL's critical errors).
pw1=$(python3 "$top/tests/pwplan.py" rw.base.img $HD_OFFSET RW/W1.IMG one 1900) || exit 2
pw2=$(python3 "$top/tests/pwplan.py" rw.base.img $HD_OFFSET IMAGES/FRAG.IMG cross 200) || exit 2
pwc=$(python3 "$top/tests/pwplan.py" rw.base.img $HD_OFFSET RW/SRC/FRAG.BIN host) || exit 2
w1range=$(python3 "$top/tests/pwplan.py" rw.base.img $HD_OFFSET RW/W1.IMG range) || exit 2
echo "rw: PWRITE in W1: $pw1; in FRAG: $pw2; on C: $pwc; W1 on C: $w1range"
mkdir -p rw
cat > rw/steps.txt <<'EOS'
vfd mount a: c:\rw\ro.img --rw >c:\o1.txt
call rc 1
vfd mount a: c:\rw\w1.img --rw --rw >c:\o2.txt
call rc 2
vfd mount a: c:\rw\w1.img >c:\o3.txt
call rc 3
wrtest a:\x.txt >c:\o4.txt
vfd eject a: >nul
vfd mount a: c:\rw\w1.img --rw >c:\o5.txt
call rc 5
vfd >c:\o6.txt
hostop O c:\rw\w1.img >c:\o7.txt
hostop W c:\rw\w1.img >c:\o8.txt
hostop D c:\rw\w1.img >c:\o9.txt
hostop R c:\rw\w1.img c:\rw\x.img >c:\o10.txt
copy c:\rw\src\n1.dat a:\n1.dat >c:\o11.txt
md a:\sub
copy c:\rw\src\n2.dat a:\sub\n2.dat >c:\o12.txt
del a:\one.dat
ren a:\dir\two.dat three.dat
echo hello>a:\hello.txt
dir a: >c:\o13.txt
copy a:\n1.dat c:\out\n1back.dat >c:\o14.txt
copy a:\sub\n2.dat c:\out\n2back.dat >c:\o15.txt
wrsecs a: 2870 c:\rw\src\secs.bin >c:\o16.txt
call rc 16
pwrite a: @PW1@ >c:\o35.txt
vfd mount a: c:\rw\w2.img --rw >c:\o17.txt
call rc 17
copy c:\rw\src\n2.dat a:\n2.dat >c:\o18.txt
vfd mount a: c:\rw\w1.img --rw >c:\o19.txt
copy a:\n1.dat c:\out\n1again.dat >c:\o20.txt
vfd eject a: >c:\o21.txt
call rc 21
vfd mount a: c:\rw\w1.img --rw >c:\o22.txt
dir a: >c:\o23.txt
dirty a:\dirty.txt C:\RW\W2.IMG C:\RW\W1.IMG >c:\o24.txt
vfd >c:\o25.txt
vfd mount a: c:\images\frag.img --rw >c:\o26.txt
call rc 26
wrsecs a: 100 c:\rw\src\frag.bin >c:\o27.txt
call rc 27
rdsecs a: 1440 c:\out\fragback.bin >c:\o28.txt
pwrite a: @PW2@ >c:\o36.txt
pwrite c: @PWC@ >c:\o42.txt
vfd mount a: c:\rw\wf.img --rw >c:\o29.txt
wfail a:\fail.dat >c:\o30.txt
vfd mount a: c:\rw\nw.img --rw >c:\o31.txt
vfd eject a: >c:\o32.txt
vfd mount a: c:\rw\w2.img --rw >c:\o37.txt
call rc 37
vfd insert a: c:\rw\w1.img >c:\o38.txt
call rc 38
bufs c: @W1RANGE@ >c:\o39.txt
copy c:\rw\src\n2.dat a:\n2ins.dat >c:\o40.txt
copy a:\n2ins.dat c:\out\n2ins.dat >nul
stacks >c:\o41.txt
vfd eject a: >nul
hostop P c:\rw\w1.img >nul
bufs c: @W1RANGE@ >c:\o43.txt
copy c:\rw\w1.img c:\out\w1copy.img >c:\o33.txt
vfd unload >c:\o34.txt
call rc 34
EOS
sed -i "s/@PW1@/${pw1% *}/; s/@PW2@/${pw2% *}/; s/@PWC@/${pwc% *}/; s/@W1RANGE@/$w1range/g" rw/steps.txt
BASE=rw.base.img bootc rw
cd rw || exit 2
rc 1 2
says 1 "cannot open the image to write (read-only, or open elsewhere) 'C:\\RW\\RO.IMG'"
rc 2 1
says 2 "unrecognized option"
rc 3 0
says 3 ", read-only"
says 4 "refused"
rc 5 0
says 5 "A: is C:\\RW\\W1.IMG, 2880 sectors in"
says 5 ", read-write"
says 6 ", read-write"
for k in 7 8 9 10; do
    says $k "error"
done
says 13 "N1       DAT     30000"
says 13 "SUB          <DIR>"
says 13 "HELLO    TXT"
lacks 13 "ONE      DAT"
check "rw: N1.DAT read back through VFD" cmp -s OUT/N1BACK.DAT ../n1.dat
check "rw: SUB\\N2.DAT read back through VFD" cmp -s OUT/N2BACK.DAT ../n2.dat
says 16 "wrote 3"
rc 17 0
says 17 "A: is C:\\RW\\W2.IMG"
check "rw: N1.DAT kept across a swap" cmp -s OUT/N1AGAIN.DAT ../n1.dat
rc 21 0
says 23 "N1       DAT     30000"
says 23 "HELLO    TXT"
says 24 "open: reason 14 pending 0 files 0"
says 24 "stale: reason 14 pending 0 files 0"
says 24 "replaced: reason 14 pending 0 files 0"
says 24 "yes: reason 00 pending 0 files 1"
says 24 "back: reason 00 pending 0 files 1"
says 24 "reuse: reason 14 pending 0 files 0"
says 24 "marked 01"
says 24 "dirty 01"
says 24 "closed: reason 00 pending 0 files 0"
says 25 "A: is C:\\RW\\W2.IMG"
rc 26 0
says 27 "wrote 64"
says 28 "read 1440"
says 30 "critical 00"
lacks 30 "failed 00"
says 32 "A: ejected"
rc 34 0
says 34 "VFD unloaded"
echo "rw: DIRTY:"
tr -d '\r' < O24.TXT | sed 's/^/    /'
echo "rw: WFAIL:"
tr -d '\r' < O30.TXT | sed 's/^/    /'
for k in 35 36 42 39 41; do
    echo "rw: O$k: $(tr -d '\r' < O$k.TXT)"
done
rc 37 0
rc 38 0
says 38 "A: is C:\\RW\\W1.IMG"
says 38 ", read-write"
says 39 "buffers for C: 0"
# BUFS sees a buffer of W1's when there is one: W1 ejected, read in
# part through DOS (HOSTOP P)
says 43 "buffers for C: 1"
check "rw: N2INS.DAT, written after the insertion, read back" cmp -s OUT/N2INS.DAT ../n2.dat
# STACKS: at least 128 bytes of each never used
stk=$(tr -d '\r' < O41.TXT)
check "rw: VFD's stacks kept room ($stk)" \
    sh -c "echo '$stk' | awk '/^stacks/ { exit !(\$3 >= 128 && \$5 >= 128 && \$7 >= 128) } END { exit NR == 0 }'"
# PWRITE: the count VFD returns is the sectors of the host requests
# done, and what the host driver vouches for of the one that failed:
# as IO.SYS returns for the same failure on C: itself (O42: none, on
# GR-DOS, though the BIOS wrote some).  The sectors written are on the
# host (below): never fewer than the count says.
pwcount() { tr -d '\r' < O$1.TXT | sed -n 's/.* count \([0-9]*\) .*/\1/p'; }
c1=$(pwcount 35)
c2=$(pwcount 36)
cio=$(pwcount 42)
d1=${pw1##* }
d2=${pw2##* }
says 35 "status 81"
says 36 "status 81"
says 42 "status 81"
check "rw: PWRITE in one run of W1: count $c1, IO.SYS's for the same failure ($cio)" \
    [ -n "$c1" ] && [ "$c1" = "$cio" ]
check "rw: PWRITE across two runs of FRAG: count $c2, the first run's $((d2 - 4)) and IO.SYS's $cio" \
    [ -n "$c2" ] && [ "$c2" = $((d2 - 4 + cio)) ]

# W1: what DOS and INT 26h wrote, and nothing else (an mtools reference
# made from the same image by the same changes)
rwimg . W1
cp got.img w1got.img
check "rw: W1 passes fsck.fat" fsck.fat -n w1got.img >w1fsck.log 2>&1
cp ../w1.img ref.img
mdel -i ref.img ::ONE.DAT &&
mcopy -i ref.img ../n1.dat ::N1.DAT &&
mmd -i ref.img ::SUB &&
mcopy -i ref.img ../n2.dat ::SUB/N2.DAT &&
mren -i ref.img ::DIR/TWO.DAT ::DIR/THREE.DAT &&
printf 'hello\r\n' > hello.txt &&
mcopy -i ref.img hello.txt ::HELLO.TXT &&
mcopy -i ref.img ../n2.dat ::N2INS.DAT || exit 2
rm -rf wgot wref
mkdir wgot wref
mcopy -s -n -i w1got.img '::*' wgot/ 2>/dev/null
mcopy -s -n -i ref.img '::*' wref/ 2>/dev/null
check "rw: W1 has DIRTY.TX3 (DOS's dirty buffer, written before the swap), DIRTY's 100 bytes" \
    sh -c "[ \$(wc -c < wgot/DIRTY.TX3) -eq 100 ] && head -c 10 wgot/DIRTY.TX3 | grep -q 'DIRTY DATA'"
check "rw: W1 has no DIRTY.TX2" [ ! -e wgot/DIRTY.TX2 ]
rm -f wgot/DIRTY.TX3
check "rw: W1's files are the reference's" diff -r wgot wref
check "rw: INT 26h's sectors in W1" \
    sh -c "dd if=w1got.img bs=512 skip=2870 count=3 2>/dev/null | cmp -s - ../secs.bin"
set -- $pw1
cp ../w1.img pwref.img
python3 "$top/tests/pwplan.py" apply pwref.img $1 "$d1" || exit 2
dd if=pwref.img bs=512 skip=$1 count=$2 of=pwwin.bin 2>/dev/null
check "rw: W1 has PWRITE's sectors before the bad one ($d1), and its others as they were" \
    sh -c "dd if=w1got.img bs=512 skip=$1 count=$2 2>/dev/null | cmp -s - pwwin.bin"
check "rw: W1 copied through DOS after EJECT is W1 (S5)" cmp -s OUT/W1COPY.IMG w1got.img
check "rw: W1 is as long as it was" [ "$(wc -c < w1got.img)" -eq 1474560 ]
for f in W1 W2 WF NW RO; do
    a=$(mshowfat -i "../rw.base.img@@$HD_OFFSET" "::RW/$f.IMG")
    b=$(mshowfat -i "hd.img@@$HD_OFFSET" "::RW/$f.IMG")
    check "rw: $f.IMG keeps its clusters" [ "$a" = "$b" ]
done
check "rw: W1's date is when it was written, not 2000-01-01" \
    sh -c "! mdir -i 'hd.img@@$HD_OFFSET' ::RW/W1.IMG | grep -q '2000-01-01'"
# W2: N2.DAT, and none of DIRTY's data: it was for W1
rwimg . W2
check "rw: W2 passes fsck.fat" fsck.fat -n got.img >w2fsck.log 2>&1
rm -rf w2got
mkdir w2got
mcopy -s -n -i got.img '::*' w2got/ 2>/dev/null
check "rw: W2 has N2.DAT" cmp -s w2got/N2.DAT ../n2.dat
check "rw: W2 has ONLY2.DAT" cmp -s w2got/ONLY2.DAT ../only2.dat
check "rw: W2 has nothing of DIRTY's" sh -c "! ls w2got | grep -q DIRTY && ! grep -q 'DIRTY DATA' got.img"
# FRAG: the 64 sectors INT 26h wrote across its extents, the rest as it was
rm -f got.img
mcopy -n -i "hd.img@@$HD_OFFSET" ::IMAGES/FRAG.IMG got.img
cp ../frag.img fragref.img
dd if=../frag.bin of=fragref.img bs=512 seek=100 conv=notrunc 2>/dev/null
check "rw: FRAG.IMG read back through INT 25h" cmp -s OUT/FRAGBACK.BIN fragref.img
set -- $pw2
python3 "$top/tests/pwplan.py" apply fragref.img $1 "$d2" || exit 2
check "rw: FRAG.IMG has INT 26h's sectors and PWRITE's before the bad one ($d2), the rest unchanged" \
    cmp -s got.img fragref.img
# NW and RO: never written: byte for byte, and their dates
rwimg . NW
check "rw: NW.IMG, mounted --rw, not written: unchanged" cmp -s got.img ../nw.img
check "rw: NW.IMG's date unchanged" sh -c "mdir -i 'hd.img@@$HD_OFFSET' ::RW/NW.IMG | grep -q '2000-01-01'"
rwimg . RO
check "rw: RO.IMG unchanged" cmp -s got.img ../ro.img
for f in DISK1 DISK2 PRE160; do
    rm -f got.img
    mcopy -n -i "hd.img@@$HD_OFFSET" "::IMAGES/$f.IMG" got.img
    check "rw: $f.IMG unchanged" cmp -s got.img ../$(echo $f | tr 'A-Z' 'a-z').img
done
dd if=hd.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "rw: C: passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1
cd ..

# The rwconf boot: the supported configuration's checks.  S2, before
# VFD is installed: with DRVSTUB's layer in every DPB on IO.SYS's
# driver, the first one's too, --rw is refused (VFD finds IO.SYS's
# driver in DOS's device chain, not in a DPB).  S1: with
# FAULT making DOS say 5.00, --rw is refused (a read-only MOUNT is
# not).  S2: with DRVSTUB's layer in C:'s DPB, --rw is refused; put
# there after a --rw MOUNT, writes fail with write protect while reads
# go on, and STATUS says why; taken away, writes work again.  The
# date and time of a written image that DOS will not set (FAULT
# 8192): EJECT goes on and says so, status 2, and the image is free;
# an insertion goes on, INSERT and STATUS say so; both images keep
# what was written to them, and their old dates.  The count VFD
# returns for a request the host driver fails (DRVSTUB over C: failing
# reads of FRAG, read-only: writes go only to IO.SYS's driver, which
# reports none done, the rw boot): the driver's own if it is fewer than
# asked (3), 0 if it left the count as asked, or says more; after a
# first request done, its sectors and the driver's 3.  S5 at an
# insertion: FAULT 16384 reads an image through DOS as the safe point
# opens it (an on-access scanner), leaving a sector of it in DOS's
# buffers; a read-only drive's insertion keeps that buffer (BUFS sees
# it), a --rw drive's drops it after its checks.  Files open for
# writing (HOLD X): INSERT, MOUNT and EJECT ask, with their answer on
# standard input (n, an empty file: refused; y: they go on, and say
# so), and EJECT --force does not.  Then, with VFD's writes failing (DRVSTUB
# over C:), each in RUNDIRTY, with a file open to write on A: and a
# buffer of A:'s dirty in DOS: an insertion, MOUNT and EJECT are
# refused (DOS's buffers cannot be written to W2), W2 stays in A:, and
# neither they, STATUS nor the query (ASK) say the disk changed with
# files open.
rd=$(python3 "$top/tests/pwplan.py" rw.base.img $HD_OFFSET IMAGES/FRAG.IMG read 50) || exit 2
nwrange=$(python3 "$top/tests/pwplan.py" rw.base.img $HD_OFFSET RW/NW.IMG range) || exit 2
set -- $rd
mkdir -p rwconf
cat > rwconf/steps.txt <<'EOS'
drvstub on * >c:\o25.txt
vfd mount a: c:\rw\w1.img --rw >c:\o26.txt
call rc 26
drvstub off * >c:\o27.txt
fault 4096 >c:\o1.txt
vfd mount a: c:\rw\w1.img --rw >c:\o2.txt
call rc 2
vfd mount a: c:\rw\w1.img >c:\o3.txt
call rc 3
fault 0 >c:\o4.txt
drvstub on c: >c:\o5.txt
vfd eject a: >nul
vfd mount a: c:\rw\w1.img --rw >c:\o6.txt
call rc 6
drvstub off c: >c:\o7.txt
vfd mount a: c:\rw\w1.img --rw >c:\o8.txt
call rc 8
drvstub on c: >c:\o9.txt
wrtest a:\x.txt >c:\o10.txt
copy a:\one.dat c:\out\one.dat >c:\o11.txt
vfd >c:\o12.txt
drvstub off c: >c:\o13.txt
wrtest a:\y.txt >c:\o14.txt
vfd unload >c:\o15.txt
call rc 15
vfd mount a: c:\rw\w2.img --rw >c:\o16.txt
call rc 16
echo one>a:\stamp1.txt
fault 8192 >c:\o17.txt
vfd eject a: >c:\o18.txt
call rc 18
vfd mount a: c:\rw\w2.img --rw >c:\o19.txt
call rc 19
echo two>a:\stamp2.txt
vfd insert a: c:\rw\nw.img >c:\o20.txt
call rc 20
vfd >c:\o21.txt
hostop W c:\rw\w2.img >c:\o22.txt
fault 0 >c:\o23.txt
vfd unload >c:\o24.txt
call rc 24
vfd mount a: c:\images\frag.img >c:\o28.txt
drvstub on c: @V1@ P 3 >c:\o29.txt
pwrite a: @S1@ 16 0 R >c:\o30.txt
drvstub off c: >nul
drvstub on c: @V1@ U 0 >nul
pwrite a: @S1@ 16 0 R >c:\o31.txt
drvstub off c: >nul
drvstub on c: @V1@ O 5 >nul
pwrite a: @S1@ 16 0 R >c:\o32.txt
drvstub off c: >nul
drvstub on c: @V2@ P 3 >nul
pwrite a: @S2@ 32 0 R >c:\o33.txt
drvstub off c: >c:\o34.txt
vfd unload >c:\o35.txt
vfd mount a: c:\rw\w2.img >c:\o36.txt
fault 16384 >c:\o37.txt
vfd insert a: c:\rw\nw.img >c:\o38.txt
bufs c: @NWRANGE@ >c:\o39.txt
fault 0 >nul
vfd eject a: >nul
vfd mount a: c:\rw\w2.img --rw >c:\o40.txt
fault 16384 >nul
vfd insert a: c:\rw\w1.img >c:\o41.txt
bufs c: @W1RANGE@ >c:\o42.txt
fault 0 >nul
vfd >c:\o43.txt
vfd unload >c:\o44.txt
call rc 44
vfd mount a: c:\rw\w2.img --rw >c:\o45.txt
hold X a:\stamp1.txt >c:\o46.txt
vfd insert a: c:\rw\nw.img <c:\rw\no.txt >c:\o47.txt
call rc 47
vfd >c:\o48.txt
vfd insert a: c:\rw\nw.img <c:\rw\empty.txt >c:\o62.txt
call rc 62
vfd insert a: c:\rw\nw.img <c:\rw\yes.txt >c:\o63.txt
call rc 63
vfd >c:\o64.txt
vfd mount a: c:\rw\w2.img --rw <c:\rw\no.txt >c:\o49.txt
call rc 49
vfd mount a: c:\rw\w2.img --rw <c:\rw\yes.txt >c:\o65.txt
call rc 65
vfd eject a: <c:\rw\no.txt >c:\o66.txt
call rc 66
vfd eject a: --force >c:\o50.txt
call rc 50
vfd mount a: c:\rw\w2.img --rw >c:\o51.txt
call rc 51
echo one>a:\dirty1.txt
echo two>a:\dirty2.txt
echo three>a:\dirty3.txt
drvstub on c: >c:\o53.txt
rundirty a:\dirty1.txt vfd insert a: c:\rw\nw.img --force >c:\o54.txt
ask a: >c:\o55.txt
vfd >c:\o56.txt
rundirty a:\dirty2.txt vfd mount a: c:\rw\nw.img --force >c:\o57.txt
rundirty a:\dirty3.txt vfd eject a: --force >c:\o58.txt
vfd >c:\o59.txt
ask a: >c:\o60.txt
drvstub off c: >c:\o61.txt
EOS
sed -i "s/@V1@/$2/; s/@S1@/$1/; s/@V2@/$5/; s/@S2@/$3/; s/@NWRANGE@/$nwrange/; s/@W1RANGE@/$w1range/" rwconf/steps.txt
BASE=rw.base.img bootc rwconf
cd rwconf || exit 2
says 25 "stub on"
rc 26 2
says 26 "read-write mounts need the host drive on IO.SYS's own driver 'C:\\RW\\W1.IMG'"
says 27 "stub off"
rc 2 2
says 2 "read-write mounts need a DOS version VFD has been tested on (4.00) 'C:\\RW\\W1.IMG'"
rc 3 0
says 3 ", read-only"
says 5 "stub on"
rc 6 2
says 6 "read-write mounts need the host drive on IO.SYS's own driver 'C:\\RW\\W1.IMG'"
says 7 "stub off"
lacks 7 "stub off 0000"
rc 8 0
says 8 ", read-write"
says 10 "refused"
check "rwconf: reads go on through the layer" cmp -s OUT/ONE.DAT ../one.dat
says 12 "writes refused: the host drive is no longer on IO.SYS's own driver"
says 14 "created"
rc 15 0
rwimg . W1
check "rwconf: W1 passes fsck.fat" fsck.fat -n got.img >w1fsck.log 2>&1
check "rwconf: W1 has Y.TXT, not X.TXT" \
    sh -c "mdir -i got.img ::Y.TXT >/dev/null 2>&1 && ! mdir -i got.img ::X.TXT >/dev/null 2>&1"
rc 16 0
says 17 "fault 8192"
rc 18 2
says 18 "A: ejected"
says 18 "vfd: could not set the date and time of 'C:\\RW\\W2.IMG' (DOS error 5)"
rc 19 0
rc 20 2
says 20 "A: could not set the date and time of the image it last gave up (DOS error 5)"
says 20 "A: is C:\\RW\\NW.IMG"
says 21 "A: could not set the date and time of the image it last gave up (DOS error 5)"
says 22 "ok"
rc 24 0
rwimg . W2
check "rwconf: W2 passes fsck.fat" fsck.fat -n got.img >w2fsck.log 2>&1
check "rwconf: W2 has STAMP1.TXT and STAMP2.TXT, written before its dates failed" \
    sh -c "mdir -i got.img ::STAMP1.TXT >/dev/null 2>&1 && mdir -i got.img ::STAMP2.TXT >/dev/null 2>&1"
check "rwconf: W2's date, never set, still 2000-01-01" \
    sh -c "mdir -i 'hd.img@@$HD_OFFSET' ::RW/W2.IMG | grep -q '2000-01-01'"
says 29 "stub on"
says 30 "status 810B count 3 "
says 31 "status 810B count 0 "
says 32 "status 810B count 0 "
says 33 "status 810B count $(($4 + 3)) "
lacks 34 "stub off 0000"
says 37 "fault 16384"
says 38 "A: is C:\\RW\\NW.IMG"
says 39 "buffers for C: 1"
says 41 "A: is C:\\RW\\W1.IMG"
says 42 "buffers for C: 0"
says 43 "A: is C:\\RW\\W1.IMG"
rc 44 0
# Files open for writing (HOLD X): a change only with a yes, or --force
says 46 "held"
q="Change the disk anyway (y/N)?"
wf="vfd: files are open for writing on the drive"
cw="A: changed its disk with files open for writing on it"
rc 47 2
says 47 "vfd: files are open for writing on A:."
says 47 "$q"
says 47 "$wf"
says 48 "A: is C:\\RW\\W2.IMG"
rc 62 2
says 62 "$q"
says 62 "$wf"
rc 63 0
says 63 "$q"
says 63 "A: is C:\\RW\\NW.IMG"
says 63 "$cw"
says 64 "A: is C:\\RW\\NW.IMG"
says 64 "$cw"
rc 49 2
says 49 "$q"
says 49 "$wf"
rc 65 0
says 65 "vfd: $cw"
says 65 "A: is C:\\RW\\W2.IMG"
rc 66 2
says 66 "$wf"
rc 50 0
lacks 50 "$q"
says 50 "vfd: $cw"
says 50 "A: ejected"
for k in 47 48 62 49 66; do
    lacks $k "changed its disk"
done
rc 51 0
says 53 "stub on"
for k in 54 57 58; do
    says $k "dirty 0"
    lacks $k "dirty 00"
done
says 54 "vfd: DOS's buffers could not be written to the disk in the drive"
says 55 "reason 15 pending 0 image 1 files 0"
says 56 "A: is C:\\RW\\W2.IMG"
says 56 "A: kept its disk: DOS's buffers could not be written to the disk in the drive"
says 57 "vfd: a disk error was ignored; nothing was changed"
says 58 "vfd: a disk error was ignored; nothing was changed"
says 59 "A: is C:\\RW\\W2.IMG"
says 60 "image 1 files 0"
for k in 54 56 57 58 59; do
    lacks $k "changed its disk"
done
dd if=hd.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "rwconf: C: passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1
cd ..

# The rwcache boot (S3): WBCACHE, a write-back INT 13h cache, below
# IO.SYS.  VFD's writes to W1 and DOS's to C: are all held in it; VFD
# and DOS read them back through it; a MOUNT again compares W1 through
# DOS and through the extents, both through the cache.  Flushed at the
# end, the host has everything.
mkdir -p rwcache
cat > rwcache/steps.txt <<'EOS'
wbcache >c:\o1.txt
vfd mount a: c:\rw\w1.img --rw >c:\o2.txt
call rc 2
copy c:\rw\src\n1.dat a:\n1.dat >c:\o3.txt
copy c:\rw\src\n2.dat c:\out\n2c.dat >c:\o4.txt
copy a:\n1.dat c:\out\n1c.dat >c:\o5.txt
vfd eject a: >c:\o6.txt
vfd mount a: c:\rw\w1.img --rw >c:\o7.txt
call rc 7
copy a:\n1.dat c:\out\n1d.dat >c:\o8.txt
vfd unload >c:\o9.txt
call rc 9
wbcache flush >c:\o10.txt
wbcache flush >nul
EOS
BASE=rw.base.img bootc rwcache
cd rwcache || exit 2
says 1 "cache on"
rc 2 0
rc 7 0
says 7 ", read-write"
rc 9 0
says 10 "flushed"
lacks 10 "writes 0000"
lacks 10 "hits 0000"
check "rwcache: N1.DAT read back through VFD and the cache" cmp -s OUT/N1C.DAT ../n1.dat
check "rwcache: N1.DAT after MOUNT again" cmp -s OUT/N1D.DAT ../n1.dat
check "rwcache: C:'s file" cmp -s OUT/N2C.DAT ../n2.dat
rwimg . W1
check "rwcache: W1 passes fsck.fat" fsck.fat -n got.img >w1fsck.log 2>&1
rm -f n1got.dat
mcopy -n -i got.img ::N1.DAT n1got.dat 2>/dev/null
check "rwcache: W1 has N1.DAT" cmp -s n1got.dat ../n1.dat
dd if=hd.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "rwcache: C: passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1
cd ..
echo "rwcache: $(tr -d '\r' < rwcache/O10.TXT 2>/dev/null)"

# The rwxl boot: a --rw image's clusters must be its own (design.md,
# D11, "Clusters of its own").  On a copy of the disk, XA.IMG is
# cross-linked with RW\X1\X2\XAO.DAT, whose entry starts in XA's third
# cluster, and XB.IMG with XBO.DAT, whose chain runs on into XB's;
# XC.IMG is not.  --rw is refused for XA and XB, by MOUNT and by an
# insertion (the drive left empty, STATUS saying why), and allowed
# read-only; XC, on the same disk, is mounted --rw and written.  The
# files sharing clusters are unchanged.
cp rw.base.img rwxl.base.img
xb="rwxl.base.img@@$HD_OFFSET"
head -c 1000 /dev/urandom > xao.dat
head -c 4096 /dev/urandom > xbo.dat
mmd -i "$xb" ::RW/X1 ::RW/X1/X2 &&
mcopy -i "$xb" w2.img ::RW/XA.IMG && mcopy -i "$xb" w2.img ::RW/XB.IMG &&
mcopy -i "$xb" w2.img ::RW/XC.IMG &&
mcopy -i "$xb" xao.dat ::RW/X1/X2/XAO.DAT && mcopy -i "$xb" xbo.dat ::RW/XBO.DAT || exit 2
python3 "$top/tests/xlink.py" rwxl.base.img $HD_OFFSET head RW/XA.IMG RW/X1/X2/XAO.DAT >/dev/null &&
python3 "$top/tests/xlink.py" rwxl.base.img $HD_OFFSET merge RW/XB.IMG RW/XBO.DAT >/dev/null || exit 2
mkdir -p rwxl
for f in RW/XA.IMG RW/XB.IMG RW/X1/X2/XAO.DAT RW/XBO.DAT; do
    mcopy -n -i "$xb" "::$f" "rwxl/$(basename $f).before" || exit 2
done
cat > rwxl/steps.txt <<'EOS'
vfd mount a: c:\rw\xa.img --rw >c:\o1.txt
call rc 1
vfd mount a: c:\rw\xb.img --rw >c:\o2.txt
call rc 2
vfd mount a: c:\rw\xa.img >c:\o3.txt
call rc 3
vfd eject a: >nul
vfd mount a: c:\rw\xc.img --rw >c:\o4.txt
call rc 4
echo hi>a:\hi.txt
vfd insert a: c:\rw\xb.img >c:\o5.txt
call rc 5
vfd >c:\o6.txt
vfd insert a: c:\rw\xc.img >c:\o7.txt
call rc 7
vfd unload >c:\o8.txt
call rc 8
EOS
BASE=rwxl.base.img bootc rwxl
rm -f rwxl.base.img
cd rwxl || exit 2
xmsg="another file or directory on its disk shares its clusters (cross-linked: run CHKDSK)"
rc 1 2
says 1 "$xmsg 'C:\\RW\\XA.IMG'"
rc 2 2
says 2 "$xmsg 'C:\\RW\\XB.IMG'"
rc 3 0
says 3 ", read-only"
rc 4 0
says 4 ", read-write"
rc 5 2
says 5 "$xmsg 'C:\\RW\\XB.IMG'"
says 6 "A: is empty: $xmsg 'C:\\RW\\XB.IMG'"
rc 7 0
says 7 "A: is C:\\RW\\XC.IMG"
rc 8 0
for f in RW/XA.IMG RW/XB.IMG RW/X1/X2/XAO.DAT RW/XBO.DAT; do
    rm -f got.bin
    mcopy -n -i "hd.img@@$HD_OFFSET" "::$f" got.bin
    check "rwxl: $f unchanged" cmp -s got.bin "$(basename $f).before"
done
rwimg . XC
check "rwxl: XC.IMG has HI.TXT" sh -c "mdir -i got.img ::HI.TXT >/dev/null 2>&1"
check "rwxl: XC.IMG passes fsck.fat" fsck.fat -n got.img >xcfsck.log 2>&1
cd ..

# The rwboot boot: the rw boot's disk booted again.  W1 has what was
# written to it.  B: --rw on RWD: the chooser says read-write, and D2,
# chosen, takes a file; D1 stays as it was.  Then, HOLD X keeping a
# file open to write on B:, the chooser asks before each change.
mkdir -p rwboot
cat > rwboot/steps.txt <<'EOS'
vfd mount a: c:\rw\w1.img --rw >c:\o1.txt
call rc 1
copy a:\n1.dat c:\out\n1r.dat >c:\o2.txt
copy a:\hello.txt c:\out\hellor.txt >c:\o3.txt
vfd mount b: c:\rwd --rw >c:\o4.txt
call rc 4
fg wait r1 >c:\o5.txt
copy c:\rw\src\n2.dat b:\n2.dat >c:\o6.txt
vfd >c:\o7.txt
stacks >c:\o9.txt
vfd unload >c:\o8.txt
call rc 8
vfd mount b: c:\rwd --rw >c:\o10.txt
call rc 10
vfd insert b: c:\rwd\d2.img >c:\o11.txt
echo held>b:\held.txt
hold X b:\held.txt >c:\o12.txt
fg wait r2 >c:\o13.txt
vfd >c:\o14.txt
fg wait r3 >c:\o15.txt
vfd >c:\o16.txt
fg wait r4 >c:\o17.txt
vfd >c:\o18.txt
vfd unload >c:\o19.txt
call rc 19
EOS
cat > rwboot/keys.txt <<'EOS'
wait r1
key ctrl-alt-f12
until VFD B:
screen s1
key down ret
gone VFD B:
key x
wait r2
key ctrl-alt-f12
until VFD B:
key up ret
until Change the disk anyway?
screen s2
key esc
gone Change the disk anyway?
screen s2b
key ret
until Change the disk anyway?
key n
gone Change the disk anyway?
key ret
until Change the disk anyway?
key ret
gone Change the disk anyway?
key esc
gone VFD B:
key x
wait r3
key ctrl-alt-f12
until VFD B:
key up ret
until Change the disk anyway?
key y
gone VFD B:
key x
wait r4
key ctrl-alt-f12
until VFD B:
key down ret
until Change the disk anyway?
screen s4
key esc
gone Change the disk anyway?
key esc
gone VFD B:
key x
EOS
BASE=rw/hd.img KEYS=$work/rwboot/keys.txt bootc rwboot
rm -f rw.base.img
cd rwboot || exit 2
rc 1 0
check "rwboot: N1.DAT kept after a reboot" cmp -s OUT/N1R.DAT ../n1.dat
check "rwboot: HELLO.TXT kept after a reboot" sh -c "tr -d '\r' < OUT/HELLOR.TXT | grep -qx hello"
rc 4 0
check "rwboot: the chooser says read-write" grep -q 'read-write' s1
says 5 "key 2D"
says 5 "screen kept"
says 7 "B: is C:\\RWD\\D2.IMG"
says 7 ", read-write"
stk=$(tr -d '\r' < O9.TXT)
check "rwboot: VFD's stacks kept room, the chooser's too ($stk)" \
    sh -c "echo '$stk' | awk '/^stacks/ { exit !(\$3 >= 128 && \$5 >= 128 && \$7 >= 128 && \$7 < 512) } END { exit NR == 0 }'"
rc 8 0
# A file open for writing on B: (HOLD X): the chooser asks before a
# change; Esc, N and Enter say no, back to the list; Y yes; the next
# change asks again.  UNLOAD still refuses.
rc 10 0
says 11 "B: is C:\\RWD\\D2.IMG"
says 12 "held"
check "rwboot: no question at a change with no file open" sh -c "! grep -q 'anyway' s1"
check "rwboot: the chooser asks, files open" \
    sh -c "grep -q 'Files are open for writing on' s2 && grep -q 'Change the disk anyway?' s2 && grep -q 'Y yes      N, Esc, Enter no' s2"
check "rwboot: Esc, back to the list" sh -c "grep -q 'VFD B:' s2b && ! grep -q 'anyway' s2b"
for k in 13 15 17; do
    says $k "key 2D"
    says $k "screen kept"
done
says 14 "B: is C:\\RWD\\D2.IMG"
lacks 14 "changed its disk"
says 16 "B: is C:\\RWD\\D1.IMG"
says 16 "B: changed its disk with files open for writing on it"
check "rwboot: the next change asks again" grep -q 'Change the disk anyway?' s4
says 18 "B: is C:\\RWD\\D1.IMG"
rc 19 2
rm -f got.img
mcopy -n -i "hd.img@@$HD_OFFSET" ::RWD/D2.IMG got.img
rm -f n2got.dat
mcopy -n -i got.img ::N2.DAT n2got.dat 2>/dev/null
check "rwboot: D2, chosen, has N2.DAT" cmp -s n2got.dat ../n2.dat
rm -f got.img
mcopy -n -i "hd.img@@$HD_OFFSET" ::RWD/D1.IMG got.img
check "rwboot: D1 unchanged" cmp -s got.img ../d1.img
dd if=hd.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "rwboot: C: passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1
cd ..

# ------------------------------------------------------------------
# Protecting a mounted image on the host (design.md, "Protecting the
# image for the life of the mount").  The facts M2 builds on, about
# DOS rather than VFD: HOLD keeps a copy of an image open, resident, as
# VFD will (W deny write, A deny all, C compatibility); HOSTOP then
# tries what could free or move its clusters.  Without SHARE, DOS
# ignores the sharing modes and every operation succeeds; with SHARE,
# every one is refused and the image is untouched.
#
#   H1 W delete    H2 W rename    H3 W create over (truncate)
#   H4 W open for writing         H5 W make read-only
#   H6 W open for reading (compatibility mode)
#   H7 A open for reading         H8 C delete    H9 W FCB delete

head -c 368640 /dev/urandom > held.img
for v in noshare share; do
    mkdir -p $v
    {
        for h in 1:W 2:W 3:W 4:W 5:W 6:W 7:A 8:C 9:W; do
            echo "hold ${h#*:} c:\\images\\h${h%:*}.img >c:\\o${h%:*}.txt"
        done
        echo 'hostop D c:\images\h1.img >c:\o11.txt'
        echo 'hostop R c:\images\h2.img c:\images\h2x.img >c:\o12.txt'
        echo 'hostop T c:\images\h3.img >c:\o13.txt'
        echo 'hostop W c:\images\h4.img >c:\o14.txt'
        echo 'hostop X c:\images\h5.img >c:\o15.txt'
        echo 'hostop O c:\images\h6.img >c:\o16.txt'
        echo 'hostop O c:\images\h7.img >c:\o17.txt'
        echo 'hostop D c:\images\h8.img >c:\o18.txt'
        echo 'hostop F c:\images\h9.img >c:\o19.txt'
        # VFD refuses to mount without SHARE
        echo 'vfd mount a: c:\images\disk1.img >c:\o20.txt'
        echo 'call rc 20'
        echo 'vfd >c:\o21.txt'
        # (F1) only a sharing violation shows that sharing is enforced,
        # and only with SHARE installed (FAULT fakes the rest)
        if [ $v = noshare ]; then
            echo 'fault 3 >nul'
            echo 'vfd mount a: c:\images\disk1.img >c:\o22.txt'
            echo 'call rc 22'
            echo 'fault 1 >nul'
            echo 'vfd mount a: c:\images\disk1.img >c:\o23.txt'
            echo 'call rc 23'
            echo 'fault 2 >nul'
            echo 'vfd mount a: c:\images\disk1.img >c:\o24.txt'
            echo 'call rc 24'
            echo 'fault 0 >nul'
            echo 'vfd >c:\o25.txt'
        else
            echo 'fault 2 >nul'
            echo 'vfd mount a: c:\images\disk2.img >c:\o22.txt'
            echo 'call rc 22'
            echo 'fault 0 >nul'
            echo 'vfd >c:\o23.txt'
            # (F1) an insertion checks sharing as MOUNT does
            echo 'fault 2 >nul'
            echo 'vfd insert a: c:\images\disk2.img >c:\o24.txt'
            echo 'call rc 24'
            echo 'vfd >c:\o25.txt'
            echo 'fault 256 >nul'
            echo 'vfd insert a: c:\images\disk2.img >c:\o26.txt'
            echo 'call rc 26'
            echo 'fault 1024 >nul'
            echo 'vfd insert a: c:\images\disk2.img >c:\o27.txt'
            echo 'call rc 27'
            echo 'fault 0 >nul'
            echo 'vfd >c:\o28.txt'
            echo 'hostop W c:\images\disk2.img >c:\o29.txt'
            echo 'vfd insert a: c:\images\disk2.img >c:\o30.txt'
            echo 'call rc 30'
        fi
    } > $v/steps.txt
    cp before.img $v.base.img
    i=1
    while [ $i -le 9 ]; do
        mcopy -o -i "$v.base.img@@$HD_OFFSET" held.img "::IMAGES/H$i.IMG" || exit 2
        i=$((i + 1))
    done
    ns=0
    [ $v = noshare ] && ns=1
    BASE=$v.base.img NOSHARE=$ns bootc $v
    rm -f $v.base.img
    cd $v || exit 2
    i=1
    while [ $i -le 9 ]; do
        says $i "held"
        i=$((i + 1))
    done
    present() { mdir -i "hd.img@@$HD_OFFSET" "::IMAGES/$1" >/dev/null 2>&1; }
    same() {
        rm -f got.img
        mcopy -n -i "hd.img@@$HD_OFFSET" "::IMAGES/$1" got.img 2>/dev/null &&
            cmp -s got.img ../held.img
    }
    readonly_() { mattrib -i "hd.img@@$HD_OFFSET" "::IMAGES/$1" | grep -q '^ *A* *R'; }
    if [ $v = noshare ]; then
        # the hazard: an open file is no protection
        says 11 "ok"
        check "no SHARE: a held image is deleted" sh -c "! mdir -i 'hd.img@@$HD_OFFSET' ::IMAGES/H1.IMG 2>/dev/null"
        says 12 "ok"
        check "no SHARE: a held image is renamed" present H2X.IMG
        says 13 "ok"
        check "no SHARE: a held image is truncated" \
            sh -c "mdir -i 'hd.img@@$HD_OFFSET' ::IMAGES/H3.IMG | grep -q ' 0 '"
        says 14 "ok"
        says 15 "ok"
        check "no SHARE: a held image is made read-only" readonly_ H5.IMG
        check "no SHARE: a held image is deleted through an FCB" sh -c "! mdir -i 'hd.img@@$HD_OFFSET' ::IMAGES/H9.IMG 2>/dev/null"
        # so VFD refuses to mount, and does not go resident
        rc 20 2
        says 20 "file sharing is not enforced: load SHARE first"
        says 21 "VFD is not installed"
        # "SHARE" installed, and an open refused, but not by SHARE
        rc 22 2
        says 22 "cannot check that file sharing is enforced"
        # "SHARE" installed, but the second open is not refused
        rc 23 2
        says 23 "file sharing is not enforced: load SHARE first"
        # an open refused, but no SHARE installed
        rc 24 2
        says 24 "file sharing is not enforced: load SHARE first"
        says 25 "VFD is not installed"
    else
        # (SHARE says nothing when it loads; the refusals show it did)
        n=11
        while [ $n -le 19 ]; do
            says $n "error"
            n=$((n + 1))
        done
        i=1
        while [ $i -le 9 ]; do
            check "SHARE: H$i.IMG is there and unchanged" same "H$i.IMG"
            i=$((i + 1))
        done
        check "SHARE: H5.IMG is not made read-only" sh -c "! mattrib -i 'hd.img@@$HD_OFFSET' ::IMAGES/H5.IMG | grep -q '^ *A* *R'"
        check "SHARE: no H2X.IMG" sh -c "! mdir -i 'hd.img@@$HD_OFFSET' ::IMAGES/H2X.IMG 2>/dev/null"
        rc 20 0
        # with SHARE, an open refused for another reason still counts
        # for nothing, and the image in the drive stays
        rc 22 2
        says 22 "cannot check that file sharing is enforced"
        says 23 "A: is C:\\IMAGES\\DISK1.IMG"
        # (F1) and an insertion is refused the same three ways (the
        # drive is left empty), then goes in with sharing enforced; the
        # probe's own handle, opened when sharing seemed off, is closed
        rc 24 2
        says 24 "cannot check that file sharing is enforced 'C:\\IMAGES\\DISK2.IMG'"
        says 25 "A: is empty: cannot check that file sharing is enforced"
        rc 26 2
        says 26 "file sharing is not enforced: load SHARE first 'C:\\IMAGES\\DISK2.IMG'"
        rc 27 2
        says 27 "file sharing is not enforced: load SHARE first 'C:\\IMAGES\\DISK2.IMG'"
        says 28 "A: is empty: file sharing is not enforced"
        says 29 "ok"
        rc 30 0
        says 30 "A: is C:\\IMAGES\\DISK2.IMG"
    fi
    cd ..
done

# ------------------------------------------------------------------
# VFD protecting what it mounts (D9): while an image is mounted,
# nothing through DOS can delete, rename, truncate, open for writing,
# change the attributes of, or even COPY it; a replaced or ejected
# image is free again at once; a second MOUNT, from a new VFD process
# that then exits, leaves the resident copy holding the new image; and
# 40 MOUNTs leak no handle (FILES=30, and the resident copy's PSP has
# 20).  COPY itself would stop at a sharing violation's critical error
# prompt, so HOSTOP O stands in for it: the same open, failed.

mkdir -p protect
{
    echo 'vfd mount a: c:\images\disk1.img >c:\o1.txt'
    echo 'call rc 1'
    n=2
    for op in D F R T W X O; do
        if [ $op = R ]; then
            echo "hostop R c:\\images\\disk1.img c:\\images\\d1x.img >c:\\o$n.txt"
        else
            echo "hostop $op c:\\images\\disk1.img >c:\\o$n.txt"
        fi
        n=$((n + 1))
    done
    echo 'dir a: >c:\o9.txt'
    echo 'vfd mount a: c:\images\disk2.img >c:\o10.txt'
    echo 'call rc 10'
    echo 'hostop D c:\images\disk2.img >c:\o11.txt'
    echo 'hostop R c:\images\disk1.img c:\images\d1x.img >c:\o12.txt'
    echo 'hostop R c:\images\d1x.img c:\images\disk1.img >c:\o13.txt'
    echo 'dir a: >c:\o14.txt'
    echo 'vfd eject a: >c:\o15.txt'
    echo 'hostop W c:\images\disk2.img >c:\o16.txt'
    echo 'for %%i in (1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20) do vfd mount a: c:\images\disk2.img >nul'
    echo 'for %%i in (1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20) do vfd mount a: c:\images\disk1.img >nul'
    echo 'vfd mount a: c:\images\pre160.img >c:\o17.txt'
    echo 'call rc 17'
    echo 'dir a: >c:\o18.txt'
    echo 'hostop D c:\images\pre160.img >c:\o19.txt'
    echo 'hostop O c:\images\disk1.img >c:\o20.txt'
    echo 'hostop O c:\images\disk2.img >c:\o21.txt'
} > protect/steps.txt
bootc protect
cd protect || exit 2
rc 1 0
n=2
for op in delete FCB-delete rename truncate open-for-writing make-read-only open-like-COPY; do
    says $n "error"
    n=$((n + 1))
done
says 9 "ONE      DAT"
rc 10 0
says 11 "error"
says 12 "ok"
says 13 "ok"
says 14 "ONLY2    DAT"
says 15 "A: ejected"
says 16 "ok"
rc 17 0
says 18 "TWO      DAT"
says 19 "error"
says 20 "ok"
says 21 "ok"
for f in DISK1 DISK2 PRE160; do
    rm -f got.img
    mcopy -n -i "hd.img@@$HD_OFFSET" "::IMAGES/$f.IMG" got.img
    check "protect: $f.IMG is unchanged" cmp -s got.img ../$(echo $f | tr 'A-Z' 'a-z').img
done
check "protect: DISK1.IMG is not read-only" \
    sh -c "! mattrib -i 'hd.img@@$HD_OFFSET' ::IMAGES/DISK1.IMG | grep -q '^ *A* *R'"
dd if=hd.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "protect: C: passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1
cd ..

# ------------------------------------------------------------------
# Critical errors (F4): FAULT makes VFD's 4096-byte reads of the image
# raise a critical error first, one that may only be ignored (4) or
# one that may be failed (8), and then go ahead as if nothing were
# wrong.  A MOUNT that saw one changes nothing: not installed, the
# image not left open; or, installed, the image in the drive stays,
# still protected, and the refused one is free.

mkdir -p crit
cat > crit/steps.txt <<'EOS'
fault 4 >nul
vfd mount a: c:\images\disk1.img >c:\o1.txt
call rc 1
vfd >c:\o2.txt
hostop R c:\images\disk1.img c:\images\d1x.img >c:\o3.txt
hostop R c:\images\d1x.img c:\images\disk1.img >c:\o4.txt
fault 0 >nul
vfd mount a: c:\images\disk1.img >c:\o5.txt
call rc 5
fault 4 >nul
vfd mount a: c:\images\disk2.img >c:\o6.txt
call rc 6
vfd >c:\o7.txt
hostop D c:\images\disk1.img >c:\o8.txt
hostop R c:\images\disk2.img c:\images\d2x.img >c:\o9.txt
hostop R c:\images\d2x.img c:\images\disk2.img >c:\o10.txt
dir a: >c:\o11.txt
fault 8 >nul
vfd mount a: c:\images\disk2.img >c:\o12.txt
call rc 12
vfd >c:\o13.txt
fault 0 >nul
vfd mount a: c:\images\disk2.img >c:\o14.txt
call rc 14
vfd eject a: >c:\o15.txt
call rc 15
EOS
bootc crit
cd crit || exit 2
rc 1 2
says 1 "a disk error was ignored; nothing was changed"
says 2 "VFD is not installed"
says 3 "ok"
says 4 "ok"
rc 5 0
rc 6 2
says 6 "a disk error was ignored; nothing was changed"
says 7 "A: is C:\\IMAGES\\DISK1.IMG"
says 8 "error"
says 9 "ok"
says 10 "ok"
says 11 "ONE      DAT"
rc 12 2
says 12 "cannot read"
says 13 "A: is C:\\IMAGES\\DISK1.IMG"
rc 14 0
says 14 "A: is C:\\IMAGES\\DISK2.IMG"
rc 15 0
for f in DISK1 DISK2; do
    rm -f got.img
    mcopy -n -i "hd.img@@$HD_OFFSET" "::IMAGES/$f.IMG" got.img
    check "crit: $f.IMG is unchanged" cmp -s got.img ../$(echo $f | tr 'A-Z' 'a-z').img
done
cd ..

# ------------------------------------------------------------------
# Extents (INT 25h): every sector of images in 1, 2, 7, 64 and 65
# pieces, read with INT 25h in runs of 1 to 19 sectors, so that runs
# start and end everywhere across the pieces, must be the image; 65
# pieces is refused.

mkdir -p ext
cat > ext/steps.txt <<'EOS'
vfd mount a: c:\images\disk1.img >c:\o1.txt
rdsecs a: 2880 c:\out\disk1.bin >c:\o2.txt
vfd mount a: c:\images\ext2.img >c:\o3.txt
rdsecs a: 720 c:\out\ext2.bin >c:\o4.txt
vfd mount a: c:\images\frag.img >c:\o5.txt
rdsecs a: 1440 c:\out\frag.bin >c:\o6.txt
vfd mount a: c:\images\ext64.img >c:\o7.txt
rdsecs a: 720 c:\out\ext64.bin >c:\o8.txt
copy a:\ext.dat c:\out\ext.dat >c:\o9.txt
vfd mount a: c:\images\ext65.img >c:\o10.txt
call rc 10
rdsecs a: 721 c:\out\past.bin >c:\o11.txt
call rc 11
EOS
bootc ext
cd ext || exit 2
for x in 1:DISK1:2880:1:disk1 3:EXT2:720:2:ext 5:FRAG:1440:$pieces:frag 7:EXT64:720:64:ext; do
    st=${x%%:*} r=${x#*:}
    f=${r%%:*} r=${r#*:}
    secs=${r%%:*} r=${r#*:}
    n=${r%%:*} img=${r#*:}
    says $st "A: is C:\\IMAGES\\$f.IMG, $secs sectors in $n extents on C:"
    says $((st + 1)) "read $secs"
    check "INT 25h: every sector of $f.IMG" cmp -s "OUT/$f.BIN" "../$img.img"
done
check "COPY from the image in 64 pieces" cmp -s OUT/EXT.DAT ../ext.dat
rc 10 2
says 10 "too fragmented (more than 64 pieces)"
# the image in 64 pieces is still in the drive, and a sector past its
# end is not found (error 8, through INT 25h's AL)
rc 11 2
says 11 "error at"
cd ..

# ------------------------------------------------------------------
# Other hosts, with a second hard disk as D:: FAT12, and FAT16 bigger
# than 32 MB with the images beyond its first 65536 sectors, so that
# VFD asks IO.SYS for them with 32-bit sector numbers (DOS 4's "huge"
# requests).  The images of every standard size, and the DOS 1 disks
# with no BPB, are on the big disk.

D2_ARGS='-global isa-fdc.fdtypeA=none -global isa-fdc.fdtypeB=none'
# d2boot DIR: bootc with DIR/hd2.img as the second hard disk
d2boot() {
    # shellcheck disable=SC2086
    bootc "$1" $D2_ARGS \
        -drive "file=$1/hd2.img,if=none,format=raw,id=hd1" \
        -device "ide-hd,drive=hd1,bus=ide.0,unit=1,cyls=$2,heads=$HD_HEADS,secs=$HD_SECTORS"
}

mkdir -p fat12
mkdisk fat12/hd2.img 16 12 FAT12 || exit 2
d2p="fat12/hd2.img@@$HD_OFFSET"
mmd -i "$d2p" ::IMAGES || exit 2
mcopy -i "$d2p" disk1.img ::IMAGES/DISK1.IMG &&
mcopy -i "$d2p" frag.img ::IMAGES/FRAG.IMG || exit 2
cat > fat12/steps.txt <<'EOS'
vfd mount a: d:\images\disk1.img >c:\o1.txt
call rc 1
rdsecs a: 2880 c:\out\disk1.bin >c:\o2.txt
vfd mount a: d:\images\frag.img >c:\o3.txt
call rc 3
rdsecs a: 1440 c:\out\frag.bin >c:\o4.txt
copy a:\big.dat c:\out\big.dat >c:\o5.txt
EOS
d2boot fat12 16
cd fat12 || exit 2
rc 1 0
says 1 "A: is D:\\IMAGES\\DISK1.IMG, 2880 sectors in 1 extents on D:"
check "FAT12 host: every sector of DISK1.IMG" cmp -s OUT/DISK1.BIN ../disk1.img
rc 3 0
check "FAT12 host: every sector of FRAG.IMG" cmp -s OUT/FRAG.BIN ../frag.img
check "FAT12 host: COPY" cmp -s OUT/BIG.DAT ../big.dat
cd ..

BIG_CYLINDERS=130
mkdir -p big
mkdisk big/hd2.img $BIG_CYLINDERS 16 BIG || exit 2
d2p="big/hd2.img@@$HD_OFFSET"
head -c 36000000 /dev/zero > fill.dat
mcopy -i "$d2p" fill.dat ::FILL.DAT || exit 2
rm -f fill.dat
mmd -i "$d2p" ::IMAGES ::OUT || exit 2
formats="160 180 320 360 720 1200 1440 2880"
for k in $formats; do
    head -c 9000 /dev/urandom > "f$k.dat"
    mformat -C -f $k -v "F$k" -i "f$k.img" :: &&
    mcopy -i "f$k.img" "f$k.dat" ::F.DAT &&
    mcopy -i "$d2p" "f$k.img" "::IMAGES/F$k.IMG" || exit 2
done
for k in 160 180 320 360; do
    mformat -C -f $k -v "D$k" -i "d$k.img" :: &&
    mcopy -i "d$k.img" "f$k.dat" ::F.DAT || exit 2
    poke "d$k.img" 11 '\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000'
    mcopy -i "$d2p" "d$k.img" "::IMAGES/D$k.IMG" || exit 2
done
# the first sector of F160.IMG, on the disk: past sector 65535?
clus=$(mshowfat -i "$d2p" ::IMAGES/F160.IMG | sed 's/^[^<]*<\([0-9]*\).*/\1/')
# FAT16, 1 reserved sector, 2 FATs, 512 root entries: the data area
fatsecs=$(od -An -tu2 -j $((HD_OFFSET + 22)) -N2 big/hd2.img | tr -d ' ')
first=$(( 1 + 2 * fatsecs + 32 + (clus - 2) * 4 ))
check "the images on the big disk are past its sector 65535 ($first)" [ "$first" -gt 65535 ]
{
    n=1
    for k in $formats; do
        secs=$((k * 2))
        printf '%s\n' "vfd mount a: d:\\images\\f$k.img >c:\\o$n.txt"
        printf '%s\n' "call rc $n"
        printf '%s\n' "rdsecs a: $secs d:\\out\\f$k.bin >c:\\o$((n + 1)).txt"
        printf '%s\n' "copy a:\\f.dat d:\\out\\f$k.dat >c:\\o$((n + 2)).txt"
        n=$((n + 3))
    done
    for k in 160 180 320 360; do
        secs=$((k * 2))
        printf '%s\n' "vfd mount a: d:\\images\\d$k.img >c:\\o$n.txt"
        printf '%s\n' "call rc $n"
        printf '%s\n' "rdsecs a: $secs d:\\out\\d$k.bin >c:\\o$((n + 1)).txt"
        printf '%s\n' "copy a:\\f.dat d:\\out\\d$k.dat >c:\\o$((n + 2)).txt"
        n=$((n + 3))
    done
} > big/steps.txt
d2boot big $BIG_CYLINDERS
cd big || exit 2
rm -rf OUT2
mkdir OUT2
mcopy -s -n -i "hd2.img@@$HD_OFFSET" '::OUT/*' OUT2/ 2>/dev/null
n=1
for k in $formats; do
    rc $n 0
    says $n "A: is D:\\IMAGES\\F$k.IMG, $((k * 2)) sectors in 1 extents on D:"
    check "big host: every sector of F$k.IMG" cmp -s "OUT2/F$k.BIN" "../f$k.img"
    check "big host: COPY from F$k.IMG" cmp -s "OUT2/F$k.DAT" "../f$k.dat"
    n=$((n + 3))
done
for k in 160 180 320 360; do
    rc $n 0
    says $n "A: is D:\\IMAGES\\D$k.IMG, $((k * 2)) sectors"
    check "DOS 1 $k K disk: every sector" cmp -s "OUT2/D$k.BIN" "../d$k.img"
    check "DOS 1 $k K disk: COPY" cmp -s "OUT2/D$k.DAT" "../f$k.dat"
    n=$((n + 3))
done
dd if=hd2.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "big host passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1
rm -f part.img
cd ..

# ------------------------------------------------------------------
# VFDBENCH (M8's measuring tool; the review's F3): a real run on VFD's
# A:; /CALC's report for counts a run could meet, its arithmetic in 48
# bits checked against Python's: a run that crosses midnight (the tick
# count back to 0 after 1800B0h), 65535 passes of 65535 sectors in a
# tick and in almost a day, no time at all; pass counts it refuses.
# (F4) Run with 8K free (LOWMEM): not enough memory for its buffer;
# with 40K, it runs.  A drive DOS does not have; a DPB saying 1024-byte
# sectors (FAULT 32768): refused.

bench_line() {  # sectors passes start stop: the line VFDBENCH prints
    python3 - "$@" <<'EOS'
import sys
t, p, a, b = map(int, sys.argv[1:])
e = (b - a) % 2**32
if b < a:
    e = (e + 0x1800B0) % 2**32
e = e or 1
ten = e * 100 // 182
print("?: %d sectors, %d %s, %d ticks (%d.%d s), %d KB/s"
      % (t, p, "pass" if p == 1 else "passes", e, ten // 10, ten % 10,
         t * p * 91 // (10 * e)))
EOS
}
calcs="2880:1:100:123 2880:1:1572992:16 65535:65535:0:1 65535:65535:0:1573039 1440:1:5:5 1:1:4294967295:0"
mkdir -p bench
{
    printf '%s\n' 'vfd mount a: c:\images\disk1.img >c:\o1.txt' 'vfdbench a: 2 >c:\o2.txt' 'call rc 2'
    n=3
    for c in $calcs; do
        printf '%s\n' "vfdbench /calc $(echo $c | tr : ' ') >c:\\o$n.txt" "call rc $n"
        n=$((n + 1))
    done
    for bad in 'a: 0' 'a: 65536' 'a: 5x' 'a: 99999999999' 'a: 1 2' '/calc 1 1 0 4294967296'; do
        printf '%s\n' "vfdbench $bad >c:\\o$n.txt" "call rc $n"
        n=$((n + 1))
    done
    printf '%s\n' 'lowmem 8 c:\vfdbench.com a: >c:\o30.txt' 'call rc 30' \
        'lowmem 40 c:\vfdbench.com a: >c:\o31.txt' 'call rc 31' \
        'vfdbench q: >c:\o32.txt' 'call rc 32' \
        'fault 32768 >c:\o33.txt' 'vfdbench a: >c:\o34.txt' 'call rc 34' \
        'fault 0 >nul' 'vfdbench a: >c:\o35.txt' 'call rc 35'
} > bench/steps.txt
bootc bench
cd bench || exit 2
rc 2 0
says 2 "A: 2880 sectors, 2 passes, "
n=3
for c in $calcs; do
    rc $n 0
    says $n "$(bench_line $(echo $c | tr : ' '))"
    n=$((n + 1))
done
for bad in 1 2 3 4 5 6; do
    rc $n 1
    says $n "usage: VFDBENCH"
    n=$((n + 1))
done
rc 30 2
says 30 "error: not enough memory"
rc 31 0
says 31 "A: 2880 sectors, 1 pass, "
rc 32 2
says 32 "error: Q: is not a drive DOS has"
says 33 "fault 32768"
rc 34 2
says 34 "error: A: has 1024-byte sectors (VFDBENCH reads 512-byte ones)"
rc 35 0
says 35 "A: 2880 sectors, 1 pass, "
cd ..

# ------------------------------------------------------------------
# Damaged chains in the host's FAT (F2), on a FAT12 and a FAT16 second
# disk: a 360K image, each copy with its chain damaged (tests/fatpoke.py)
# in a way DOS reading the file would not notice, or would follow just
# as VFD does.  Every one is refused, and the good one stays in the
# drive.  (These disks are damaged: no fsck.)

damages="free one rsvd bad loop cycle short long copy sums"
for fb in 12:16 16:$HD_CYLINDERS; do
    bits=${fb%%:*} cyls=${fb#*:}
    bd=chain$bits
    mkdir -p $bd
    mkdisk $bd/hd2.img "$cyls" "$bits" CHAIN || exit 2
    d2p="$bd/hd2.img@@$HD_OFFSET"
    mmd -i "$d2p" ::IMAGES || exit 2
    mcopy -i "$d2p" ext.img ::IMAGES/C_OK.IMG || exit 2
    # every file first: mtools refuses a damaged FAT
    firsts=
    for d in $damages; do
        u=$(echo $d | tr a-z A-Z)
        mcopy -i "$d2p" ext.img "::IMAGES/C_$u.IMG" || exit 2
        clus=$(mshowfat -i "$d2p" "::IMAGES/C_$u.IMG" | sed 's/^[^<]*<\([0-9]*\).*/\1/')
        firsts="$firsts $d:$clus"
    done
    for x in $firsts; do
        python3 "$top/tests/fatpoke.py" $bd/hd2.img $HD_OFFSET "${x#*:}" "${x%:*}" || exit 2
    done
    {
        # (printf, not echo: dash's echo stops at the \c of \c_)
        printf '%s\n' 'vfd mount a: d:\images\c_ok.img >c:\o1.txt' 'call rc 1'
        n=2
        for d in $damages; do
            printf '%s\n' "vfd mount a: d:\\images\\c_$d.img >c:\\o$n.txt" "call rc $n"
            n=$((n + 1))
        done
        printf '%s\n' "vfd >c:\\o$n.txt" "rdsecs a: 720 c:\\out\\ok.bin >c:\\o$((n + 1)).txt"
    } > $bd/steps.txt
    d2boot $bd "$cyls"
    cd $bd || exit 2
    rc 1 0
    says 1 "A: is D:\\IMAGES\\C_OK.IMG"
    n=2
    for d in $damages; do
        rc $n 2
        if [ $d = copy ] || [ $d = sums ]; then
            says $n "the copies of the FAT disagree on the disk holding"
        else
            says $n "its clusters in the FAT do not match its size"
        fi
        n=$((n + 1))
    done
    says $n "A: is D:\\IMAGES\\C_OK.IMG"
    says $((n + 1)) "read 720"
    check "FAT$bits chains: every sector of C_OK.IMG" cmp -s OUT/OK.BIN ../ext.img
    cd ..
done

# ------------------------------------------------------------------
# An 8086: the same GR-DOS disk booted in DOSBox-X with cputype=8086,
# where an instruction newer than the 8086 is an illegal opcode.  Its
# BIOS reports a floppy drive, so A: is real and VFD refuses it; D:, a
# new letter, is used.  DOSBox-X has no exit port: it runs for a fixed
# time (-time-limit, which writes the disk out), and the steps' last
# output says they all ran.

if [ "$DOSBOX" != none ]; then
    mkdir -p i8086
    cat > i8086/steps.txt <<'EOS'
vfd mount a: c:\images\disk1.img >c:\o1.txt
call rc 1
vfd mount d: c:\images\frag.img >c:\o2.txt
call rc 2
dir d: >c:\o3.txt
copy d:\big.dat c:\out\big.dat >c:\o4.txt
rdsecs d: 1440 c:\out\frag.bin >c:\o5.txt
vfd mount d: c:\images\ext64.img >c:\o6.txt
rdsecs d: 720 c:\out\ext64.bin >c:\o7.txt
vfd mount d: c:\images\b_spc3.img >c:\o8.txt
call rc 8
vfd eject d: >c:\o9.txt
vfd mount d: c:\images\pre160.img >c:\o10.txt
dir d: >c:\o11.txt
echo done >c:\o12.txt
EOS
    cp before.img i8086/hd.img
    crlf < i8086/steps.txt > i8086/steps.bat
    mcopy -o -i "i8086/hd.img@@$HD_OFFSET" i8086/steps.bat :: || exit 2
    (
        cd i8086 || exit 2
        SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy timeout 300 \
            "$DOSBOX" -defaultconf -nogui -nomenu -fastlaunch -time-limit 90 \
            -set cputype=8086 -set core=normal -set "cpu cycles=max" \
            -set "dos hard drive data rate limit=0" \
            -c "imgmount 2 hd.img -size 512,$HD_SECTORS,$HD_HEADS,$HD_CYLINDERS -fs none" \
            -c "boot c:" >dosbox.log 2>&1
        mcopy -n -i "hd.img@@$HD_OFFSET" '::R*.TXT' '::O*.TXT' . 2>/dev/null
        rm -rf OUT
        mcopy -s -n -i "hd.img@@$HD_OFFSET" ::OUT . 2>/dev/null
    )
    cd i8086 || exit 2
    says 12 "done"
    check "8086: DOSBox-X emulates an 8086" grep -q '8086 cpu type' dosbox.log
    rc 1 2
    says 1 "drive is in use by DOS"
    rc 2 0
    says 2 "D: is C:\\IMAGES\\FRAG.IMG, 1440 sectors in $pieces extents on C:"
    says 3 "BIG      DAT"
    check "8086: COPY" cmp -s OUT/BIG.DAT ../big.dat
    says 5 "read 1440"
    check "8086: every sector of FRAG.IMG" cmp -s OUT/FRAG.BIN ../frag.img
    says 6 "720 sectors in 64 extents"
    check "8086: every sector of EXT64.IMG" cmp -s OUT/EXT64.BIN ../ext.img
    rc 8 2
    says 9 "D: ejected"
    says 11 "TWO      DAT"
    cd ..
fi

# ------------------------------------------------------------------
# VFDTRACE on a real floppy drive: DOS's own access to A: reaches the
# BIOS from IO.SYS; BIOS13's goes direct, and is logged with its
# return address; INT 25h and the INT 21h file calls on A: are counted.

cp disk1.img fl.img
mkdir -p trace
cat > trace/steps.txt <<'EOS'
vfdtrace on >c:\o1.txt
dir a: >c:\o2.txt
copy a:\one.dat c:\out\one.dat >c:\o3.txt
bios13 >c:\o4.txt
vfdtrace dump >c:\o5.txt
EOS
bootc trace -drive "file=fl.img,if=floppy,index=0,format=raw"
cd trace || exit 2
says 1 "VFDTRACE on"
says 2 "ONE      DAT"
check "trace: COPY from the real floppy" cmp -s OUT/ONE.DAT ../one.dat
says 4 "int13 ok"
says 4 "int25 ok"
check "trace: reads from IO.SYS counted" \
    sh -c "tr -d '\r' < O5.TXT | grep -q 'from IO.SYS: read [1-9]'"
says 5 "INT 13h floppy, direct: read 1 write 0"
says 5 "INT 25h 1 INT 26h 0"
check "trace: INT 21h file calls on A: counted" \
    sh -c "tr -d '\r' < O5.TXT | grep -q 'INT 21h on A:/B: [1-9]'"
says 5 "B AH=02 AL=01 DL=00 CX=0001 DX=0000 from"
echo "VFDTRACE on a real floppy:"
tr -d '\r' < O5.TXT 2>/dev/null | sed 's/^/    /' | head -8
cd ..

# ------------------------------------------------------------------

finish
