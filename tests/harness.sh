#!/bin/sh
#
# harness.sh - the parts of VFD's DOS tests that every script shares:
# sourced (". tests/harness.sh") by tests/grdos.sh, tests/otherdos.sh
# and tests/silpheed.sh, after they set top (the repository).
#
# fetch_grdos            the GR-DOS release floppy, downloaded once into
#                        build/grdos and checked; sets grdos_img
# start_work PREFIX      a new work directory, made current; the counts
# ok, not_ok, check, rc, says, lacks: results (below)
# mkdisk, mkhdd          hard disk images
# crlf, rc_bat           DOS text, and RC.BAT, which records a status
# sysboot HD BOOT TEXT   boots the floppy image BOOT with the hard disk
#                        image HD, its AUTOEXEC.BAT TEXT (printf escapes,
#                        lines ended with \r\n), then OFF.COM; checks
#                        that QEMU ended through OFF.COM and that SYS
#                        made HD bootable
# bootc DIR [ARGS...]    boots a copy of a prepared hard disk (below)
# finish                 the counts, and the status to exit with
#
# Environment: QEMU (default qemu-system-i386), KEEP=1 keeps the work
# directory.

QEMU=${QEMU:-qemu-system-i386}

GRDOS_VERSION=0.08
GRDOS_IMAGE=gr-dos-$GRDOS_VERSION-1440k.img
GRDOS_SHA256=337994926c7794c48cf6fc7340800c63dae7db0711f2507277571c099396a0a1
GRDOS_URL=https://github.com/gr-dos/gr-dos/releases/download/v$GRDOS_VERSION/$GRDOS_IMAGE

fetch_grdos() {
    cache=$top/build/grdos
    mkdir -p "$cache"
    if ! echo "$GRDOS_SHA256  $cache/$GRDOS_IMAGE" | sha256sum -c --status 2>/dev/null; then
        curl -fsSL -o "$cache/$GRDOS_IMAGE.tmp" "$GRDOS_URL" || exit 2
        echo "$GRDOS_SHA256  $cache/$GRDOS_IMAGE.tmp" | sha256sum -c --quiet || exit 2
        mv "$cache/$GRDOS_IMAGE.tmp" "$cache/$GRDOS_IMAGE"
    fi
    grdos_img=$cache/$GRDOS_IMAGE
}

# start_work PREFIX: a new work directory, made current
start_work() {
    work=$(mktemp -d "${TMPDIR:-/tmp}/$1.XXXXXX")
    pass=0
    fail=0
    LC_ALL=C
    TZ=UTC
    export LC_ALL TZ
    cd "$work" || exit 2
    printf '\260\000\346\364\315\040' > off.com
}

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

# mkdisk IMAGE CYLINDERS FAT-BITS LABEL [TYPE]: a hard disk image of CYLINDERS
# cylinders (16 heads, 63 sectors a track), with one active primary
# partition filling it, FAT12 (type 01h) or FAT16 (type 06h), of 4
# sectors a cluster (as gr-dos/fdimg16's tests make it)
mkdisk() {
    rm -f "$1"
    total=$(($2 * HD_HEADS * HD_SECTORS))
    size=$((total - HD_SECTORS))
    last=$(($2 - 1))
    ptype=6
    [ "$3" = 12 ] && ptype=1
    [ -n "${5:-}" ] && ptype=$5
    truncate -s $((total * 512)) "$1"
    entry="\\200\\001\\001\\000$(bytes 1 $ptype)$(bytes 1 $((HD_HEADS - 1)))"
    entry="$entry$(bytes 1 $((HD_SECTORS | (last / 256) * 64)))$(bytes 1 $((last % 256)))"
    entry="$entry$(bytes 4 $HD_SECTORS)$(bytes 4 $size)"
    # shellcheck disable=SC2059
    printf "$entry" | dd of="$1" bs=1 seek=446 conv=notrunc 2>/dev/null
    printf '\125\252' | dd of="$1" bs=1 seek=510 conv=notrunc 2>/dev/null
    # one reserved sector and no alignment, as DOS FORMAT lays it out:
    # MS-DOS 4.00 hangs on mkfs.fat's default, aligned layout
    mkfs.fat -F "$3" -s 4 -a -R 1 -g $HD_HEADS/$HD_SECTORS -h $HD_SECTORS \
        -n "$4" --offset $HD_SECTORS "$1" $((size / 2)) >/dev/null
    # MS-DOS 4.00's IO.SYS believes a hard disk's boot sector only if
    # its OEM name starts with MSDOS, IBM or OS2
    printf 'MSDOS5.0' | dd of="$1" bs=1 seek=$((HD_OFFSET + 3)) conv=notrunc 2>/dev/null
}

# mkhdd IMAGE [TYPE]: C:, 32 MB, FAT16 (sector numbers fit in 16 bits);
# its partition type 06h, or TYPE (04h for DOS 3, which knows no 06h)
mkhdd() { mkdisk "$1" $HD_CYLINDERS 16 VFDTEST "${2:-}"; }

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

# sysboot HD BOOT TEXT: boot the floppy image BOOT (a copy) with HD as
# C:, AUTOEXEC.BAT TEXT (printf escapes), then OFF.COM; HD must be
# bootable after (IO.SYS and COMMAND.COM)
sysboot() {
    cp "$2" boot.img
    chmod u+w boot.img
    # shellcheck disable=SC2059
    printf "$3" > autoexec.bat
    printf 'off\r\n' >> autoexec.bat
    mcopy -o -i boot.img autoexec.bat off.com :: || exit 2
    timeout 300 "$QEMU" -display none -no-reboot -m 4 \
        -device isa-debug-exit,iobase=0xf4,iosize=0x01 \
        -drive "file=boot.img,if=floppy,index=0,format=raw" \
        -drive "file=$1,if=none,format=raw,id=hd0" \
        -device "ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=$HD_CYLINDERS,heads=$HD_HEADS,secs=$HD_SECTORS" \
        -boot a >qemu1.log 2>&1
    status=$?
    check "first boot: QEMU exit status $status, expected 1 (OFF.COM)" [ "$status" -eq 1 ]
    check "first boot: SYS made C: bootable" \
        sh -c "mdir -a -i '$1@@$HD_OFFSET' ::IO.SYS && mdir -i '$1@@$HD_OFFSET' ::COMMAND.COM" >/dev/null 2>&1
}

# bootc DIR [QEMU-ARGS...]: boot a copy of the second boot's disk
# (before.img, or $BASE) from C:, with DIR/steps.txt as its steps; then
# fetch the results into DIR.  With no QEMU arguments, QEMU has no
# floppy drive.  NOSHARE=1: without SHARE.  The caller's checks then
# run in DIR.
bootc() {
    bd=$1
    shift
    [ $# -gt 0 ] || set -- -global isa-fdc.fdtypeA=none -global isa-fdc.fdtypeB=none
    mkdir -p "$bd"
    cp "${BASE:-before.img}" "$bd/hd.img"
    crlf < "$bd/steps.txt" > "$bd/steps.bat"
    mcopy -o -i "$bd/hd.img@@$HD_OFFSET" "$bd/steps.bat" :: || exit 2
    if [ "${NOSHARE:-0}" = 1 ]; then
        echo x > "$bd/noshare.flg"
        mcopy -o -i "$bd/hd.img@@$HD_OFFSET" "$bd/noshare.flg" :: || exit 2
    fi
    kpid=
    if [ -n "${KEYS:-}" ]; then
        rm -f "$bd/mon.sock" "$bd/dbg.log" "$bd/keys.ok" "$bd/keys.err"
        set -- "$@" -debugcon "file:$bd/dbg.log" -qmp "unix:$bd/mon.sock,server,nowait"
        python3 "$top/tests/keys.py" "$bd/mon.sock" "$bd/dbg.log" "$KEYS" "$bd" &
        kpid=$!
    fi
    timeout 300 "$QEMU" -display none -no-reboot -m 4 \
        -device isa-debug-exit,iobase=0xf4,iosize=0x01 \
        "$@" \
        -drive "file=$bd/hd.img,if=none,format=raw,id=hd0" \
        -device "ide-hd,drive=hd0,bus=ide.0,unit=0,cyls=$HD_CYLINDERS,heads=$HD_HEADS,secs=$HD_SECTORS" \
        -boot c >"$bd/qemu.log" 2>&1
    status=$?
    check "$bd: QEMU exit status $status, expected 1 (OFF.COM)" [ "$status" -eq 1 ]
    if [ -n "$kpid" ]; then
        wait "$kpid"
        check "$bd: every keystroke typed ($(cat "$bd/keys.err" 2>/dev/null))" [ -f "$bd/keys.ok" ]
    fi
    (
        cd "$bd" || exit 2
        mcopy -n -i "hd.img@@$HD_OFFSET" '::R*.TXT' '::O*.TXT' . 2>/dev/null
        rm -rf OUT
        mcopy -s -n -i "hd.img@@$HD_OFFSET" ::OUT . 2>/dev/null
    )
}


# finish: the counts; the work directory removed unless something
# failed or KEEP=1; returns the status to exit with
finish() {
    echo "$pass passed, $fail failed"
    if [ "$fail" -ne 0 ] || [ "${KEEP:-0}" = 1 ]; then
        echo "work directory: $work"
    else
        rm -rf "$work"
    fi
    [ "$fail" -eq 0 ]
}
