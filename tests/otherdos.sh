#!/bin/sh
#
# VFD on MS-DOS 3.30 and 5.00 (test-plan.md, M8), in headless QEMU,
# booted from a hard disk with no floppy drive, as tests/grdos.sh does
# for GR-DOS (4.00).  Not part of `make test`: the DOS disks are
# licensed, never in this repository.  The steps are the read-only
# core of grdos.sh's (DIRTY, BUFS and the like read DOS 4's own tables);
# --rw is refused (D11, S1: 4.00 only).
#
# Usage: tests/otherdos.sh 330 DISK01.IMG DISK02.IMG [vfd.com [build-dir]]
#        tests/otherdos.sh 500 DISK01.IMG DISK03.IMG [vfd.com [build-dir]]
#   330: MS-DOS 3.30's two 360K disks (disk 1 boots, and has SYS; disk
#        2 has SHARE).  500: MS-DOS 5.00's 720K setup disks 1 (it boots;
#        SYS, SHARE and MEM compressed) and 3 (CHKDSK compressed), which
#        tests/szdd.py expands.
#
# Environment: QEMU, KEEP=1 (tests/harness.sh).

set -u

top=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 3 ] || { echo "usage: $0 330|500 DISK DISK [vfd.com [build-dir]]" >&2; exit 2; }
ver=$1
da=$(realpath "$2")
db=$(realpath "$3")
com=$(realpath "${4:-$top/vfd.com}")
bld=$(realpath "${5:-$top/build}")
mbr=$bld/mbr.bin
for f in "$da" "$db" "$com" "$mbr" "$bld/dosdump.com"; do
    [ -f "$f" ] || { echo "$f not found" >&2; exit 2; }
done
case $ver in
330) ptype=4 key='Strike a key when ready' ;;
500) ptype=6 key='Press any key to continue' ;;
*) echo "330 or 500, not $ver" >&2; exit 2 ;;
esac

. "$top/tests/harness.sh"
start_work otherdos$ver

hd=hd.img
hdp="$hd@@$HD_OFFSET"
mkhdd $hd $ptype
mlabel -c -i "$hdp" :: || exit 2
dd if="$mbr" of=$hd bs=446 count=1 conv=notrunc 2>/dev/null

# the DOS's own tools, onto C: (MS-DOS 5.00's expanded)
mkdir -p dos
if [ $ver = 330 ]; then
    boot=$da
    mcopy -n -i "$db" ::SHARE.EXE dos/ || exit 2
else
    boot=$da
    for f in SHARE.EX_:SHARE.EXE MEM.EX_:MEM.EXE; do
        mcopy -n -i "$da" "::${f%%:*}" dos/x || exit 2
        python3 "$top/tests/szdd.py" dos/x "dos/${f##*:}" || exit 2
    done
    mcopy -n -i "$db" ::CHKDSK.EX_ dos/x || exit 2
    python3 "$top/tests/szdd.py" dos/x dos/CHKDSK.EXE || exit 2
    rm -f dos/x
fi
# SYS from the boot disk (MS-DOS 5.00's expanded onto C: first)
if [ $ver = 500 ]; then
    mcopy -n -i "$da" ::SYS.CO_ dos/x || exit 2
    python3 "$top/tests/szdd.py" dos/x sys.com || exit 2
    rm -f dos/x
    mcopy -o -i "$hdp" sys.com ::SYS.COM || exit 2
    sysboot $hd "$boot" '@echo off\r\nc:\\sys a: c: >c:\\sys.txt\r\ncopy a:\\command.com c:\\ >nul\r\n'
else
    # MS-DOS 3.30's SYS copies the system files but writes no boot
    # sector (mkfs.fat's says "not a bootable disk"): FORMAT /S does
    sysboot $hd "$boot" '@echo off\r\necho y| a:\\format c: /s >nul\r\ncopy a:\\chkdsk.com c:\\ >nul\r\n'
fi
for f in dos/*; do
    [ -e "$f" ] && { mcopy -o -i "$hdp" "$f" "::$(basename "$f")" || exit 2; }
done

# the images: disk1 1.44M with a subdirectory, disk2 360K, disk3 720K;
# C:\CHO, a directory for the chooser: X1 and X2
head -c 30000 /dev/urandom > one.dat
head -c 5000 /dev/urandom > two.dat
head -c 12345 /dev/urandom > only2.dat
head -c 7000 /dev/urandom > three.dat
head -c 9000 /dev/urandom > x2.dat
mformat -C -f 1440 -v DISK1 -i disk1.img :: &&
mcopy -i disk1.img one.dat ::ONE.DAT &&
mmd -i disk1.img ::DIR &&
mcopy -i disk1.img two.dat ::DIR/TWO.DAT || exit 2
mformat -C -f 360 -v DISK2 -i disk2.img :: &&
mcopy -i disk2.img only2.dat ::ONLY2.DAT || exit 2
mformat -C -f 720 -v DISK3 -i disk3.img :: &&
mcopy -i disk3.img three.dat ::THREE.DAT || exit 2
mformat -C -f 1440 -v X1 -i x1.img :: &&
mcopy -i x1.img one.dat ::ONE.DAT || exit 2
mformat -C -f 720 -v X2 -i x2.img :: &&
mcopy -i x2.img x2.dat ::X2.DAT || exit 2
mmd -i "$hdp" ::IMAGES ::CHO ::OUT || exit 2
for f in disk1 disk2 disk3; do
    mcopy -i "$hdp" $f.img "::IMAGES/$(echo $f | tr a-z A-Z).IMG" || exit 2
done
mcopy -i "$hdp" x1.img ::CHO/X1.IMG &&
mcopy -i "$hdp" x2.img ::CHO/X2.IMG || exit 2
mcopy -o -i "$hdp" "$com" ::VFD.COM &&
mcopy -o -i "$hdp" "$bld/dosdump.com" ::DOSDUMP.COM || exit 2
rc_bat | crlf > rc.bat
printf '@echo off\r\npath c:\\\r\nshare\r\ncall steps.bat\r\noff\r\n' > autoexec.bat
printf 'FILES=30\r\n' > config.sys
mcopy -o -i "$hdp" config.sys rc.bat autoexec.bat off.com :: || exit 2
cp $hd before.img

mkdir -p run
cat > run/steps.txt <<'EOS'
dosdump c:\out\d0.txt
vfd mount a: c:\images\disk1.img >c:\o1.txt
call rc 1
dir a: >c:\o2.txt
copy a:\dir\two.dat c:\out\two.dat >c:\o3.txt
vfd mount b: c:\images\disk2.img >c:\o4.txt
call rc 4
copy b:\only2.dat c:\out\only2.dat >c:\o5.txt
vfd insert a: c:\images\disk3.img >c:\o6.txt
call rc 6
dir a: >c:\o7.txt
copy a:\three.dat c:\out\three.dat >c:\o8.txt
vfd eject b: >c:\o9.txt
call rc 9
vfd >c:\o10.txt
vfd mount b: c:\images\disk2.img --rw >c:\o11.txt
call rc 11
vfd mount a: c:\cho >c:\o12.txt
call rc 12
pause
copy a:\x2.dat c:\out\x2.dat >c:\o13.txt
vfd >c:\o14.txt
if exist c:\mem.exe mem /c >c:\o15.txt
vfd unload >c:\o16.txt
call rc 16
dosdump c:\out\d1.txt
EOS
cat > run/keys.txt <<EOS
until $key
key ctrl-alt-f12
until VFD A: C:\\CHO
key down ret
sleep 1
key spc
EOS
KEYS=$work/run/keys.txt bootc run

cd run || exit 2
rc 1 0
says 1 "A: is C:\\IMAGES\\DISK1.IMG"
says 2 "DIR          <DIR>"
check "A:\\DIR\\TWO.DAT copied" cmp -s OUT/TWO.DAT ../two.dat
rc 4 0
says 4 "B: is C:\\IMAGES\\DISK2.IMG"
check "B:\\ONLY2.DAT copied" cmp -s OUT/ONLY2.DAT ../only2.dat
rc 6 0
says 6 "A: is C:\\IMAGES\\DISK3.IMG"
says 7 "THREE    DAT"
check "A:\\THREE.DAT copied, after the insertion" cmp -s OUT/THREE.DAT ../three.dat
rc 9 0
says 9 "B: ejected"
says 10 "A: is C:\\IMAGES\\DISK3.IMG"
says 10 "B: is empty"
rc 11 2
says 11 "read-write mounts need a DOS version VFD has been tested on (4.00)"
rc 12 0
check "A:\\X2.DAT copied, X2 chosen at a PAUSE" cmp -s OUT/X2.DAT ../x2.dat
says 14 "A: is C:\\CHO\\X2.IMG"
rc 16 0
check "DOS's drive tables as before VFD, after UNLOAD" cmp -s OUT/D0.TXT OUT/D1.TXT
tr -d '\r' < O15.TXT 2>/dev/null | grep -i ' VFD ' | sed 's/^ */MEM: /'
tr -d '\r' < O1.TXT 2>/dev/null | grep -i resident | sed 's/^/VFD: /'
cd ..

# nothing written to the images, or to the host but the steps' files
for f in disk1 disk2 disk3; do
    rm -f got.img
    mcopy -n -i "run/hd.img@@$HD_OFFSET" "::IMAGES/$(echo $f | tr a-z A-Z).IMG" got.img
    check "$f unchanged" cmp -s got.img $f.img
done
# fsck.fat finds nothing on C: it did not find before the steps (on
# MS-DOS 5.00's SYS leaves a lost cluster)
for f in before run/hd; do
    dd if=$f.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
    fsck.fat -n part.img 2>&1 | grep -v '^part.img: ' > $(basename $f).fsck
done
check "fsck.fat finds nothing new on C: ($(sed -n 2p hd.fsck))" cmp -s before.fsck hd.fsck
finish
