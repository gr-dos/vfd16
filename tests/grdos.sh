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
# Usage: tests/grdos.sh [path/to/vfd.com [build-dir]]
#   build-dir holds mbr.bin and the helpers (wrtest, hold, hostop,
#   bios13) and the tool vfdtrace, as .com files (default: build).
# Environment: QEMU (default qemu-system-i386), KEEP=1 to keep the work
#              directory.

set -u

GRDOS_VERSION=0.08
GRDOS_IMAGE=gr-dos-$GRDOS_VERSION-1440k.img
GRDOS_SHA256=337994926c7794c48cf6fc7340800c63dae7db0711f2507277571c099396a0a1
GRDOS_URL=https://github.com/gr-dos/gr-dos/releases/download/v$GRDOS_VERSION/$GRDOS_IMAGE

top=$(cd "$(dirname "$0")/.." && pwd)
com=${1:-$top/vfd.com}
bld=${2:-$top/build}
mbr=$bld/mbr.bin
QEMU=${QEMU:-qemu-system-i386}

for t in "$QEMU" curl mformat mcopy mdir mdel mmd mlabel mshowfat mkfs.fat fsck.fat; do
    command -v "$t" >/dev/null || { echo "$t not found" >&2; exit 2; }
done
for f in "$com" "$mbr" "$bld/wrtest.com" "$bld/hold.com" "$bld/hostop.com" \
         "$bld/bios13.com" "$bld/vfdtrace.com"; do
    [ -f "$f" ] || { echo "$f not found" >&2; exit 2; }
done

cache=$top/build/grdos
mkdir -p "$cache"
if ! echo "$GRDOS_SHA256  $cache/$GRDOS_IMAGE" | sha256sum -c --status 2>/dev/null; then
    curl -fsSL -o "$cache/$GRDOS_IMAGE.tmp" "$GRDOS_URL" || exit 2
    echo "$GRDOS_SHA256  $cache/$GRDOS_IMAGE.tmp" | sha256sum -c --quiet || exit 2
    mv "$cache/$GRDOS_IMAGE.tmp" "$cache/$GRDOS_IMAGE"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/grdosvfd.XXXXXX")
pass=0
fail=0
LC_ALL=C
TZ=UTC
export LC_ALL TZ

ok()     { pass=$((pass + 1)); }
not_ok() { echo "FAIL: $*"; fail=$((fail + 1)); }

# check NAME COMMAND...
check() {
    name=$1
    shift
    if "$@"; then ok; else not_ok "$name"; fi
}

# rc STEP EXPECTED-STATUS
rc() {
    got=$(tr -d ' \r' < "R$1.TXT" 2>/dev/null | sed 's/^rc//')
    if [ "$got" = "$2" ]; then
        ok
    else
        not_ok "step $1: exit status ${got:-missing}, expected $2"
        sed 's/^/    /' "O$1.TXT" 2>/dev/null
    fi
}

# says STEP TEXT: the step's output has a line containing TEXT
says() {
    if tr -d '\r' < "O$1.TXT" 2>/dev/null | grep -qF -- "$2"; then
        ok
    else
        not_ok "step $1: output lacks '$2'"
        sed 's/^/    /' "O$1.TXT" 2>/dev/null
    fi
}

# lacks STEP TEXT: the step's output has no line containing TEXT
lacks() {
    if tr -d '\r' < "O$1.TXT" 2>/dev/null | grep -qF -- "$2"; then
        not_ok "step $1: output has '$2'"
        sed 's/^/    /' "O$1.TXT" 2>/dev/null
    else
        ok
    fi
}

# ------------------------------------------------------------------
# the hard disk

HD_CYLINDERS=65
HD_HEADS=16
HD_SECTORS=63
HD_OFFSET=$((HD_SECTORS * 512))

# bytes N VALUE: VALUE as N little-endian bytes, as printf escapes
bytes() {
    n=$1 v=$2 r=
    while [ "$n" -gt 0 ]; do
        r="$r\\$(printf '%03o' $((v % 256)))"
        v=$((v / 256))
        n=$((n - 1))
    done
    printf '%s' "$r"
}

# mkhdd IMAGE: a 32 MB hard disk image with one active FAT16 primary
# partition filling it (as gr-dos/fdimg16's tests make it)
mkhdd() {
    rm -f "$1"
    total=$((HD_CYLINDERS * HD_HEADS * HD_SECTORS))
    size=$((total - HD_SECTORS))
    last=$((HD_CYLINDERS - 1))
    truncate -s $((total * 512)) "$1"
    entry="\\200\\001\\001\\000\\006$(bytes 1 $((HD_HEADS - 1)))"
    entry="$entry$(bytes 1 $((HD_SECTORS | (last / 256) * 64)))$(bytes 1 $((last % 256)))"
    entry="$entry$(bytes 4 $HD_SECTORS)$(bytes 4 $size)"
    # shellcheck disable=SC2059
    printf "$entry" | dd of="$1" bs=1 seek=446 conv=notrunc 2>/dev/null
    printf '\125\252' | dd of="$1" bs=1 seek=510 conv=notrunc 2>/dev/null
    # one reserved sector and no alignment, as DOS FORMAT lays it out:
    # MS-DOS 4.00 hangs on mkfs.fat's default, aligned layout
    mkfs.fat -F 16 -s 4 -a -R 1 -g $HD_HEADS/$HD_SECTORS -h $HD_SECTORS \
        -n VFDTEST --offset $HD_SECTORS "$1" $((size / 2)) >/dev/null
    # MS-DOS 4.00's IO.SYS believes a hard disk's boot sector only if
    # its OEM name starts with MSDOS, IBM or OS2
    printf 'MSDOS5.0' | dd of="$1" bs=1 seek=$((HD_OFFSET + 3)) conv=notrunc 2>/dev/null
}

crlf() { sed 's/$/\r/'; }

rc_bat() {
    cat <<'EOS'
@echo off
if errorlevel 3 goto rc3
if errorlevel 2 goto rc2
if errorlevel 1 goto rc1
echo rc0 >c:\r%1.txt
goto end
:rc1
echo rc1 >c:\r%1.txt
goto end
:rc2
echo rc2 >c:\r%1.txt
goto end
:rc3
echo rc3 >c:\r%1.txt
:end
EOS
}

cd "$work" || exit 2
hd=hd.img
hdp="$hd@@$HD_OFFSET"
mkhdd $hd
# SYS wants the root's first entries for the system files
mlabel -c -i "$hdp" :: || exit 2
dd if="$mbr" of=$hd bs=446 count=1 conv=notrunc 2>/dev/null

# the first boot: from the GR-DOS floppy, to make C: bootable
cp "$cache/$GRDOS_IMAGE" boot.img
chmod u+w boot.img
printf '@echo off\r\na:\\sys c: >c:\\sys.txt\r\ncopy a:\\command.com c:\\ >nul\r\ncopy a:\\mem.exe c:\\ >nul\r\ncopy a:\\share.exe c:\\ >nul\r\noff\r\n' > autoexec.bat
printf '\260\000\346\364\315\040' > off.com
mcopy -o -i boot.img autoexec.bat off.com :: || exit 2
timeout 300 "$QEMU" -display none -no-reboot -m 4 \
    -device isa-debug-exit,iobase=0xf4,iosize=0x01 \
    -drive "file=boot.img,if=floppy,index=0,format=raw" \
    -drive "file=$hd,if=none,format=raw,id=hd0" \
    -device "ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=$HD_CYLINDERS,heads=$HD_HEADS,secs=$HD_SECTORS" \
    -boot a >qemu1.log 2>&1
status=$?
check "first boot: QEMU exit status $status, expected 1 (OFF.COM)" [ "$status" -eq 1 ]
check "first boot: SYS made C: bootable" \
    sh -c "mdir -a -i '$hdp' ::IO.SYS && mdir -i '$hdp' ::COMMAND.COM" >/dev/null 2>&1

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
pieces=$(mshowfat -i "$hdp" ::IMAGES/FRAG.IMG | tr ' ' '\n' | grep -c '<')
check "FRAG.IMG is in pieces on C: ($pieces)" [ "$pieces" -gt 1 ]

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
rc_bat | crlf > rc.bat
crlf < steps.txt > steps.bat
printf '@echo off\r\npath c:\\\r\ncall steps.bat\r\noff\r\n' > autoexec.bat
# FILES=30: the default 8 runs out when files are held open (below)
printf 'FILES=30\r\n' > config.sys
mcopy -o -i "$hdp" "$com" ::VFD.COM || exit 2
for h in wrtest hold hostop bios13 vfdtrace; do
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
# a change after the refused write: DOS kept no dirty buffer for A:,
# which would make it refuse the change ("invalid disk change")
rc 28 0
says 29 "ONLY2    DAT"
# one drive at a time; bad usage
rc 25 2
rc 26 1
says 26 "unrecognized command"
# the memory it takes, as MEM sees it
says 27 "VFD          000840     Program"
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
# bootc DIR [QEMU-FLOPPY-ARGS...]: boot a copy of the second boot's
# disk (before.img) from C:, with DIR/steps.txt as its steps; then
# fetch the results into DIR.  With no floppy arguments, QEMU has no
# floppy drive.  The caller's checks then run in DIR.
bootc() {
    bd=$1
    shift
    [ $# -gt 0 ] || set -- -global isa-fdc.fdtypeA=none -global isa-fdc.fdtypeB=none
    mkdir -p "$bd"
    cp before.img "$bd/hd.img"
    crlf < "$bd/steps.txt" > "$bd/steps.bat"
    mcopy -o -i "$bd/hd.img@@$HD_OFFSET" "$bd/steps.bat" :: || exit 2
    timeout 300 "$QEMU" -display none -no-reboot -m 4 \
        -device isa-debug-exit,iobase=0xf4,iosize=0x01 \
        "$@" \
        -drive "file=$bd/hd.img,if=none,format=raw,id=hd0" \
        -device "ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=$HD_CYLINDERS,heads=$HD_HEADS,secs=$HD_SECTORS" \
        -boot c >"$bd/qemu.log" 2>&1
    status=$?
    check "$bd: QEMU exit status $status, expected 1 (OFF.COM)" [ "$status" -eq 1 ]
    (
        cd "$bd" || exit 2
        mcopy -n -i "hd.img@@$HD_OFFSET" '::R*.TXT' '::O*.TXT' . 2>/dev/null
        rm -rf OUT
        mcopy -s -n -i "hd.img@@$HD_OFFSET" ::OUT . 2>/dev/null
    )
}

# ------------------------------------------------------------------
# Other drive letters, a boot each: B:, GR-DOS's other phantom floppy
# (IO.SYS's unit 1), and D:, a letter DOS has no drive for, which VFD
# adds at the end of DOS's chain of drives.

for d in B D; do
    mkdir -p drv$d
    cat > drv$d/steps.txt <<EOS
vfd mount $d: c:\\images\\disk1.img >c:\\o1.txt
call rc 1
dir $d: >c:\\o2.txt
copy $d:\\dir\\two.dat c:\\out\\two.dat >c:\\o3.txt
vfd mount $d: c:\\images\\disk2.img >c:\\o4.txt
call rc 4
dir $d: >c:\\o5.txt
EOS
    bootc drv$d
    cd drv$d || exit 2
    rc 1 0
    says 1 "$d: is C:\\IMAGES\\DISK1.IMG"
    says 2 "DIR          <DIR>"
    check "$d: COPY from a subdirectory" cmp -s OUT/TWO.DAT ../two.dat
    rc 4 0
    says 5 "ONLY2    DAT"
    cd ..
done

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
        [ $v = share ] && echo 'share >c:\o0.txt'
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
    } > $v/steps.txt
    cp before.img $v.base.img
    i=1
    while [ $i -le 9 ]; do
        mcopy -o -i "$v.base.img@@$HD_OFFSET" held.img "::IMAGES/H$i.IMG" || exit 2
        i=$((i + 1))
    done
    mv before.img before.keep && mv $v.base.img before.img
    bootc $v
    mv before.keep before.img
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
    fi
    cd ..
done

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

echo "$pass passed, $fail failed"
if [ "$fail" -ne 0 ] || [ "${KEEP:-0}" = 1 ]; then
    echo "work directory: $work"
else
    rm -rf "$work"
fi
[ "$fail" -eq 0 ]
