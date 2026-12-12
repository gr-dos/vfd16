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
# Usage: tests/grdos.sh [path/to/vfd.com [path/to/wrtest.com
#                       [path/to/mbr.bin]]]
# Environment: QEMU (default qemu-system-i386), KEEP=1 to keep the work
#              directory.

set -u

GRDOS_VERSION=0.08
GRDOS_IMAGE=gr-dos-$GRDOS_VERSION-1440k.img
GRDOS_SHA256=337994926c7794c48cf6fc7340800c63dae7db0711f2507277571c099396a0a1
GRDOS_URL=https://github.com/gr-dos/gr-dos/releases/download/v$GRDOS_VERSION/$GRDOS_IMAGE

top=$(cd "$(dirname "$0")/.." && pwd)
com=${1:-$top/vfd.com}
wrtest=${2:-$top/build/wrtest.com}
mbr=${3:-$top/build/mbr.bin}
QEMU=${QEMU:-qemu-system-i386}

for t in "$QEMU" curl mformat mcopy mdir mdel mmd mlabel mshowfat mkfs.fat fsck.fat; do
    command -v "$t" >/dev/null || { echo "$t not found" >&2; exit 2; }
done
for f in "$com" "$wrtest" "$mbr"; do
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
printf '@echo off\r\na:\\sys c: >c:\\sys.txt\r\ncopy a:\\command.com c:\\ >nul\r\ncopy a:\\mem.exe c:\\ >nul\r\noff\r\n' > autoexec.bat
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
# frag: 720K, stored on C: in pieces; bad: not a floppy size.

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

mmd -i "$hdp" ::IMAGES ::OUT || exit 2
mcopy -i "$hdp" disk1.img ::IMAGES/DISK1.IMG &&
mcopy -i "$hdp" disk2.img ::IMAGES/DISK2.IMG &&
mcopy -i "$hdp" bad.img ::IMAGES/BAD.IMG || exit 2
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
EOS
rc_bat | crlf > rc.bat
crlf < steps.txt > steps.bat
printf '@echo off\r\npath c:\\\r\ncall steps.bat\r\noff\r\n' > autoexec.bat
mcopy -o -i "$hdp" "$com" ::VFD.COM &&
mcopy -o -i "$hdp" "$wrtest" ::WRTEST.COM &&
mcopy -o -i "$hdp" rc.bat steps.bat autoexec.bat off.com :: || exit 2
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
# Other drive letters, a boot each: B:, GR-DOS's other phantom floppy
# (IO.SYS's unit 1), and D:, a letter DOS has no drive for, which VFD
# adds at the end of DOS's chain of drives.

for d in B D; do
    mkdir -p drv$d
    cp before.img drv$d/hd.img
    cat > drv$d/steps.txt <<EOS
vfd mount $d: c:\\images\\disk1.img >c:\\o1.txt
call rc 1
dir $d: >c:\\o2.txt
copy $d:\\dir\\two.dat c:\\out\\two.dat >c:\\o3.txt
vfd mount $d: c:\\images\\disk2.img >c:\\o4.txt
call rc 4
dir $d: >c:\\o5.txt
EOS
    crlf < drv$d/steps.txt > drv$d/steps.bat
    mcopy -o -i "drv$d/hd.img@@$HD_OFFSET" drv$d/steps.bat :: || exit 2
    timeout 300 "$QEMU" -display none -no-reboot -m 4 \
        -device isa-debug-exit,iobase=0xf4,iosize=0x01 \
        -global isa-fdc.fdtypeA=none -global isa-fdc.fdtypeB=none \
        -drive "file=drv$d/hd.img,if=none,format=raw,id=hd0" \
        -device "ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=$HD_CYLINDERS,heads=$HD_HEADS,secs=$HD_SECTORS" \
        -boot c >drv$d/qemu.log 2>&1
    status=$?
    check "$d: QEMU exit status $status, expected 1 (OFF.COM)" [ "$status" -eq 1 ]
    (
        cd drv$d || exit 2
        mcopy -n -i "hd.img@@$HD_OFFSET" '::R*.TXT' '::O*.TXT' . 2>/dev/null
        mcopy -n -i "hd.img@@$HD_OFFSET" ::OUT/TWO.DAT . 2>/dev/null
    )
    cd drv$d || exit 2
    rc 1 0
    says 1 "$d: is C:\\IMAGES\\DISK1.IMG"
    says 2 "DIR          <DIR>"
    check "$d: COPY from a subdirectory" cmp -s TWO.DAT ../two.dat
    rc 4 0
    says 5 "ONLY2    DAT"
    cd ..
done

# ------------------------------------------------------------------

echo "$pass passed, $fail failed"
if [ "$fail" -ne 0 ] || [ "${KEEP:-0}" = 1 ]; then
    echo "work directory: $work"
else
    rm -rf "$work"
fi
[ "$fail" -eq 0 ]
