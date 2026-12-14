#!/bin/sh
#
# Silpheed's original installer on VFD's writable A:, against an install
# from a real (emulated) floppy drive (design.md, "Direct BIOS access";
# test-plan.md, M8).  Not part of `make test`: the disks are licensed
# media, never in this repository.  Working copies only: the originals
# are never written.
#
# Usage: tests/silpheed.sh DISK1.IMG DISK2.IMG [path/to/vfd.com]
#   the two 720K disks of Silpheed version 2.2 for MS-DOS (Sierra/Game
#   Arts, 1989)
#
# Two boots of GR-DOS in QEMU, keys typed as a person would (keys.py):
#
#   floppy  a floppy drive holding disk 1: A:INSTALL, EGA, the PC's
#           speaker, no joystick, a hard disk install to C:; at "insert
#           Disk 2" the drive's disk is changed through QEMU's monitor
#   vfd     no floppy drive: VFD MOUNT A: C:\SILPH --rw (both disks'
#           working copies); the same answers; at "insert Disk 2" the
#           chooser (Ctrl+Alt+F12, Down, Enter) puts disk 2 in.
#           INSTALL.EXE keeps RESOURCE.CFG open for writing on disk 1
#           while its batch file asks for disk 2: the chooser asks
#           whether to change the disk anyway, Y says yes, and the
#           change goes on, as a floppy's does; STATUS says files were
#           open
#
# Then on the host: every file needed out of both boots' disks (each
# copy checked); C:\SIERRA complete after each install, by itself:
# for the disks below, exactly the files of tests/silpheed.sha256 (the
# install's 42, made with these answers from the original disks;
# names and digests only), SIERRA.EXE and S.EXE among them, and that
# check shown to refuse a tree missing a file; then the same after
# both; RESOURCE.CFG on VFD's disk 1 the floppy's; disk 1 changed only
# in RESOURCE.CFG's directory sector and data; disk 2 not changed at
# all; fsck.fat finds nothing on disk 1 it does not find on the
# original, and C: passes.  Other disks are tried, but with no manifest
# (unless MANIFEST names one) the result is only that VFD's install is
# the floppy's, not that either is complete: the script says so, and
# exits 3 if every check passed.
#
# Environment: QEMU, KEEP=1 (tests/harness.sh), MANIFEST (a sha256sum
# list of C:\SIERRA's files, for other disks).

set -u

top=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 2 ] || { echo "usage: $0 DISK1.IMG DISK2.IMG [vfd.com]" >&2; exit 2; }
d1=$(realpath "$1")
d2=$(realpath "$2")
com=$(realpath "${3:-$top/vfd.com}")
mbr=$top/build/mbr.bin
for f in "$d1" "$d2" "$com" "$mbr"; do
    [ -f "$f" ] || { echo "$f not found" >&2; exit 2; }
done

# the disks the procedure was written for (design.md); others are
# tried, with a warning
D1_SHA256=b99b0ea09a2e6f7e0501b9286511db909b4437bd512e1bf79fa5aa2b37439233
D2_SHA256=1e12248b53aa2e7d22f755dad339362dd8918f44daf6d7ae2fdea90de38aabe8
known=1
echo "$D1_SHA256  $d1" | sha256sum -c --status || { known=0; echo "warning: $d1 is not the disk 1 these steps were written for" >&2; }
echo "$D2_SHA256  $d2" | sha256sum -c --status || { known=0; echo "warning: $d2 is not the disk 2 these steps were written for" >&2; }
manifest=
if [ -n "${MANIFEST:-}" ]; then
    manifest=$(realpath "$MANIFEST")
elif [ $known = 1 ]; then
    manifest=$top/tests/silpheed.sha256
fi

. "$top/tests/harness.sh"
fetch_grdos
start_work silpheed

hd=hd.img
hdp="$hd@@$HD_OFFSET"
mkhdd $hd
mlabel -c -i "$hdp" :: || exit 2
dd if="$mbr" of=$hd bs=446 count=1 conv=notrunc 2>/dev/null
sysboot $hd "$grdos_img" '@echo off\r\na:\\sys c: >c:\\sys.txt\r\ncopy a:\\command.com c:\\ >nul\r\ncopy a:\\share.exe c:\\ >nul\r\n'

cp "$d1" s1.img
cp "$d2" s2.img
chmod u+w s1.img s2.img
mmd -i "$hdp" ::SILPH ::OUT || exit 2
mcopy -i "$hdp" s1.img ::SILPH/DISK1.IMG &&
mcopy -i "$hdp" s2.img ::SILPH/DISK2.IMG &&
mcopy -i "$hdp" "$com" ::VFD.COM || exit 2
rc_bat | crlf > rc.bat
printf '@echo off\r\npath c:\\\r\nshare\r\ncall steps.bat\r\noff\r\n' > autoexec.bat
printf 'FILES=30\r\n' > config.sys
mcopy -o -i "$hdp" config.sys rc.bat autoexec.bat off.com :: || exit 2
cp $hd before.img

# keys SWAP...: the installer's answers, then SWAP's lines at "insert
# Disk 2", then the end
keys() {
    cat <<'EOS'
until ENTER to continue
key ret
until Monitor/Graphics
key ret
until music/sound
key ret
until joystick
key down ret
until type of drive
key ret
until type the letter
key c
until named,
key ret
until Press any key
EOS
    printf '%s\n' "$@"
    cat <<'EOS'
sleep 1
key spc
until To run SILPHEED
key spc
EOS
}

# the floppy boot: disk 1's copy in a real drive, disk 2's put in
cp s1.img fl1.img
cp s2.img fl2.img
mkdir -p floppy
printf 'a:\ninstall\nc:\n' > floppy/steps.txt
keys "monitor change fd0 \"$work/fl2.img\" raw" > floppy/keys.txt
KEYS=$work/floppy/keys.txt bootc floppy \
    -drive "file=fl1.img,if=floppy,index=0,format=raw,id=fd0"

# the VFD boot: no floppy drive; disk 2 chosen with the chooser
mkdir -p vfd
cat > vfd/steps.txt <<'EOS'
vfd mount a: c:\silph --rw >c:\o1.txt
call rc 1
a:
install
c:
vfd >c:\o2.txt
vfd unload >c:\o3.txt
call rc 3
EOS
keys 'key ctrl-alt-f12' 'until read-write = ^v' 'key down ret' \
    'until Change the disk anyway?' 'screen ask' 'key y' > vfd/keys.txt
KEYS=$work/vfd/keys.txt bootc vfd

cd vfd || exit 2
rc 1 0
says 1 "A: chooses from 'C:\\SILPH': 2 images"
says 2 "A: is C:\\SILPH\\DISK2.IMG"
says 2 "A: changed its disk with files open for writing on it"
rc 3 0
check "the chooser asked first, files open on disk 1" grep -q 'Files are open for writing on' ask
cd ..
rm -rf sf sv
mkdir sf sv
check "C:\\SIERRA copied out after the floppy install" \
    mcopy -s -n -i "floppy/hd.img@@$HD_OFFSET" ::SIERRA sf/
check "C:\\SIERRA copied out after VFD's install" \
    mcopy -s -n -i "vfd/hd.img@@$HD_OFFSET" ::SIERRA sv/
rm -f v1.img v2.img rv.cfg rf.cfg
check "disk 1 and 2 copied out after VFD's install" \
    sh -c "mcopy -n -i 'vfd/hd.img@@$HD_OFFSET' ::SILPH/DISK1.IMG v1.img && mcopy -n -i 'vfd/hd.img@@$HD_OFFSET' ::SILPH/DISK2.IMG v2.img"
check "RESOURCE.CFG copied out of both disk 1s" \
    sh -c "mcopy -n -i v1.img ::RESOURCE.CFG rv.cfg && mcopy -n -i fl1.img ::RESOURCE.CFG rf.cfg"

# complete: exactly the manifest's files, each as it lists it
complete() {  # DIR
    [ -n "$manifest" ] || return 1
    (cd "$1" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$1.files"
    awk '{ print $2 }' "$manifest" | LC_ALL=C sort | cmp -s - "$1.files" &&
        (cd "$1" && sha256sum -c --quiet "$manifest" >/dev/null 2>&1)
}
incomplete() { ! complete "$1"; }
if [ -n "$manifest" ]; then
    m=$(wc -l < "$manifest")
    check "the floppy install is complete: the manifest's $m files" complete sf
    check "VFD's install is complete: the manifest's $m files" complete sv
    for x in SIERRA.EXE S.EXE; do
        check "VFD's install has SILPHEED\\$x" [ -s "sv/SIERRA/SILPHEED/$x" ]
    done
    rm -rf sn
    cp -r sv sn
    rm -f sn/SIERRA/SILPHEED/RESOURCE.022
    check "the completeness check refuses a tree missing RESOURCE.022" incomplete sn
fi
n=$(find sv -type f | wc -l)
check "C:\\SIERRA after VFD's install is the floppy install's ($n files)" \
    sh -c "[ $n -gt 0 ] && [ -s sf/SIERRA/SILPHEED/SIERRA.EXE ] && diff -r sf sv"
check "disk 2 unchanged (VFD)" cmp -s v2.img s2.img
check "disk 2 unchanged (floppy)" cmp -s fl2.img s2.img
check "RESOURCE.CFG on disk 1 is the floppy install's" cmp -s rv.cfg rf.cfg
# disk 1's changed sectors: RESOURCE.CFG's directory sector and data
# (DOS writes the whole of each, so the bytes after its 31 may differ)
allowed=$(python3 - v1.img <<'EOS'
import sys
d = open(sys.argv[1], 'rb').read()
bps = d[11] | d[12] << 8
spc = d[13]
res = d[14] | d[15] << 8
nfat = d[16]
rootn = d[17] | d[18] << 8
spf = d[22] | d[23] << 8
root = res + nfat * spf
data = root + rootn * 32 // bps
for i in range(rootn):
    e = d[root * bps + i * 32:root * bps + i * 32 + 32]
    if e[:11] == b'RESOURCECFG':
        print(root + i * 32 // bps)
        c = e[26] | e[27] << 8
        for s in range(spc):
            print(data + (c - 2) * spc + s)
EOS
)
changed=$(cmp -l s1.img v1.img | awk '{print int(($1 - 1) / 512)}' | uniq)
extra=$(for s in $changed; do echo "$allowed" | grep -qx "$s" || echo "$s"; done)
check "disk 1 changed only in RESOURCE.CFG's directory sector and data (changed: $(echo $changed); allowed: $(echo $allowed))" \
    sh -c "[ -n '$(echo $changed)' ] && [ -z '$(echo $extra)' ]"
# fsck.fat says of disk 1 what it says of the original (whose boot
# sector's volume label it finds invalid), and finds nothing else
fsck.fat -n s1.img 2>&1 | sed 's/s1\.img/IMG/' | grep -v '^IMG: ' > s1fsck.log
fsck.fat -n v1.img 2>&1 | sed 's/v1\.img/IMG/' | grep -v '^IMG: ' > v1fsck.log
check "fsck.fat finds nothing new on disk 1" cmp -s s1fsck.log v1fsck.log
dd if=vfd/hd.img of=part.img bs=512 skip=$HD_SECTORS 2>/dev/null
check "C: passes fsck.fat" fsck.fat -n part.img >fsck.log 2>&1
if [ -z "$manifest" ]; then
    echo "NOTE: not the Silpheed 2.2 disks this script knows, and no MANIFEST:"
    echo "      VFD's install matches the floppy's, but neither is checked complete."
    [ "$fail" -eq 0 ] && { finish; exit 3; }
fi
finish
