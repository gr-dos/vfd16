; vfd.asm - VFD.COM, vfd16's virtual floppy drive (M3: read-only)
;
; A resident, read-only virtual floppy drive for real-mode DOS, backed by
; a raw floppy image file on a local FAT12/FAT16 hard disk (see
; docs/design.md):
;
;   * Up to two drive letters, including A: and B: on a machine with
;     no floppy drive: the program goes resident and points each
;     drive's entry in DOS's
;     current directory structure (CDS) at a drive parameter block (DPB)
;     whose driver is VFD's own block device driver.  The DPB also goes
;     in DOS's chain of DPBs, where DOS looks drives up by number.  A
;     letter DOS has no drive for is added; a "phantom" floppy (A: or B:
;     on IO.SYS's driver with no such drive in the BIOS, which MS-DOS 4
;     keeps on a machine with no floppy drive, and B: beside a single
;     real A:) is replaced; a real floppy drive only when told
;     (--replace); any other drive DOS uses is refused.  UNLOAD puts
;     everything back as it was and frees the memory.
;
;   * Backing-file access without re-entering DOS: MOUNT, an ordinary
;     program running at the prompt, finds the image's clusters (the
;     file's first cluster from its system file table entry, then the
;     host drive's FAT) and records them as runs of host sectors
;     ("extents").  It then reads the whole image both ways, through DOS
;     and through the extents, and mounts nothing unless they agree.
;     After that the driver serves a sector by calling the host drive's
;     own block device driver: no INT 21h, INT 25h or INT 13h from
;     inside a DOS request.
;
;   * The image stays where the extents say for as long as it is
;     mounted (design.md, D9): VFD keeps it open, from the resident
;     copy's PSP, denying others write access, and MOUNT refuses unless
;     DOS enforces that (SHARE).  Then nothing that goes through DOS can
;     delete, truncate, rename or rewrite it, so its clusters can't be
;     given to another file.
;
;   * Media change: MOUNT of another image on the same drive, and EJECT,
;     make the next media check answer "changed", so DOS drops its
;     buffers and asks for the new BPB, which may be of another format.
;
; Writes are refused with "write protect".  There is no hotkey and no
; chooser: those are later milestones.  Needs DOS 3.10 or later (the CDS) and SHARE; tested on
; GR-DOS (MS-DOS 4.00).
;
; Build: nasm -f bin -DVERSION='"0.01"' -o vfd.com vfd.asm
;
; Usage: VFD MOUNT d: image [--replace] | VFD EJECT d: | VFD STATUS |
;        VFD UNLOAD | VFD --help
;
; Every message goes to standard output, so that the tests can check it.
; Exit status: 0 done, 1 bad usage, 2 the operation failed.

        cpu 8086
        org 100h

%ifndef VERSION
%define VERSION "unknown"
%endif

MAXEXT  equ 64                  ; most extents an image may have
NSLOT   equ 2                   ; drives VFD serves
MPX_ID  equ 0D6h                ; INT 2Fh multiplex number

; One drive VFD serves, a "slot": first what MOUNT sets (S.mounted up to
; S.mend: a MOUNT on a resident VFD copies just that into the slot, with
; interrupts off), then what attaching the drive to DOS changed, for
; UNLOAD to put back, and the drive's DPB.  The driver's unit number is
; the slot's.
struc S
.mounted:   resb 1              ; 1: an image is in the drive
.changed:   resb 1              ; 1: the next media check says "changed"
.drive:     resb 1              ; the drive (0 = A:)
.hostdrv:   resb 1              ; the drive the image is on
.hostunit:  resb 1              ; its unit on its driver
            resb 1
.hostdpb:   resd 1              ; its DPB, where the driver is looked up
                                ; at every request (design.md, D11 S2)
.dpbdrv:    resw 1              ; dpb_driver_addr's offset in a DPB
.imghandle: resw 1              ; the image, open in the resident PSP
.imgsecs:   resw 1              ; sectors in the image
.nextent:   resw 1
.extents:   resb MAXEXT * 6     ; dword host sector, word count
.bpb:       resb 26             ; the image's BPB, as BUILD BPB returns it
.imgpath:   resb 128
.mend:
.order:     resb 1              ; 0: free; else 1, 2: the order attached
.oldnumio:  resb 1              ; the number of block drives before
.setnumio:  resb 1              ; and after attaching
            resb 1
.olddpb:    resd 1              ; the DPB ours replaced in the chain, or 0
.oldlink:   resd 1              ; the link in the chain pointing at ours
.oldcds:    resb 58h            ; DOS's CDS entry for the drive
.dpb:       resb 40             ; the drive's DPB (DOS keeps it up to date)
endstruc

        jmp main

; ======================================================================
; Resident part: everything up to resident_end stays in memory.
; ======================================================================

        align 2
devhdr: dw -1, -1               ; not in the device chain
        dw 2040h                ; block device; the driver, not the FAT,
                                ; gives the media byte (no FAT read for
                                ; BUILD BPB); generic IOCTL (CHKDSK asks
                                ; for the device parameters)
        dw strategy
        dw interrupt
        db NSLOT                ; units
        db 'VFD16  '

reqptr:   dd 0                  ; DOS's request header
old2f:    dd 0
iosysdrv: dd 0                  ; IO.SYS's block driver (the first DPB's
                                ; when VFD was installed)
savess:   dw 0
savesp:   dw 0
rd_sec:   dw 0
rd_left:  dw 0
rd_done:  dw 0
hostpkt:  times 32 db 0         ; request header for the host driver
hstrat:   dd 0                  ; the host driver's entries, for one call
hintr:    dd 0

slots:    times NSLOT * S_size db 0

; ----------------------------------------------------------------------
; INT 2Fh: AH=MPX_ID AL=0 is the installation check.  Answers AL=FFh,
; BX:CX = 'VF','D1', ES = the resident segment.

int2f:  cmp ah, MPX_ID
        jne .chain
        cmp al, 0
        jne .chain
        mov al, 0FFh
        mov bx, 'VF'
        mov cx, 'D1'
        push cs
        pop es
        iret
.chain: jmp far [cs:old2f]

; ----------------------------------------------------------------------
; The block device driver.  BP = the unit's slot; SS = DS = CS.

strategy:
        mov [cs:reqptr], bx
        mov [cs:reqptr + 2], es
        retf

interrupt:
        pushf
        cli
        mov [cs:savess], ss
        mov [cs:savesp], sp
        push cs
        pop ss
        mov sp, stacktop
        sti
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push bp
        push ds
        push es
        cld
        push cs
        pop ds
        les bx, [reqptr]
        mov ax, 8101h                   ; unknown unit
        mov bp, slots
%if NSLOT != 2
%error "the unit's slot below assumes two"
%endif
        cmp byte [es:bx + 1], 1
        ja .done
        jb .unit0
        add bp, S_size
.unit0: mov al, [es:bx + 2]
        cmp al, 1
        je .media
        cmp al, 2
        je .bpb
        cmp al, 4
        je .read
        cmp al, 8
        je .write
        cmp al, 9
        je .write
        cmp al, 13h
        je .ioctl
        cmp al, 17h                     ; get, set logical drive map
        je .map
        cmp al, 18h
        je .map
        mov ax, 8103h                   ; unknown command
        jmp .done

.map:   mov byte [es:bx + 1], 0         ; no other letter for the unit
        mov ax, 0100h
        jmp .done

; generic IOCTL: only GET DEVICE PARAMETERS (category 08h, 60h), with
; the image's BPB, whatever the special functions ask
.ioctl: mov ax, 8103h
        cmp word [es:bx + 0Dh], 6008h
        jne .done
        mov ax, 8102h
        cmp byte [bp + S.mounted], 0
        je .done
        mov ax, [bp + S.bpb + 13]       ; cylinders: sectors / (sectors a
        mul word [bp + S.bpb + 15]      ; track * heads); MOUNT allows only
        mov cx, ax                      ; a format's own geometry, but a
        mov ax, 810Ch                   ; bad one fails here (general
        test dx, dx                     ; failure), never divides by 0
        jnz .gfail
        jcxz .gfail
        mov ax, [bp + S.imgsecs]
        div cx
        mov si, ax
        les di, [es:bx + 13h]
        mov ax, [bp + S.imgsecs]        ; the device type, by its size
        mov dl, 0                       ; 160K to 360K
        cmp ax, 720
        jbe .type
        mov dl, 1                       ; 1.2M
        cmp ax, 2400
        je .type
        mov dl, 2                       ; 720K
        cmp ax, 1440
        je .type
        mov dl, 7                       ; 1.44M
        cmp ax, 2880
        je .type
        mov dl, 9                       ; 2.88M
.type:  mov [es:di + 1], dl
        mov word [es:di + 2], 0         ; removable, no change line
        mov [es:di + 4], si             ; cylinders
        mov byte [es:di + 6], 0         ; media type
        add di, 7
        lea si, [bp + S.bpb]
        mov cx, 25
        rep movsb
        xor ax, ax
        mov cx, 3
        rep stosw
        mov ax, 0100h
.gfail: jmp .done

.media: mov ah, 1                       ; not changed
        cmp byte [bp + S.mounted], 0
        je .mchg
        cmp byte [bp + S.changed], 0
        je .mset
.mchg:  mov byte [bp + S.changed], 0
        mov ah, 0FFh                    ; changed
.mset:  mov [es:bx + 0Eh], ah
        mov ax, 0100h
        jmp .done

.bpb:   mov ax, 8102h                   ; not ready
        cmp byte [bp + S.mounted], 0
        je .done
        lea ax, [bp + S.bpb]
        mov [es:bx + 12h], ax
        mov [es:bx + 14h], cs
        mov ax, 0100h
        jmp .done

.write: mov word [es:bx + 12h], 0
        mov ax, 8102h
        cmp byte [bp + S.mounted], 0
        je .done
        mov ax, 8100h                   ; write protect
        jmp .done

.read:  mov ax, 8102h
        cmp byte [bp + S.mounted], 0
        jne .rd
        mov word [es:bx + 12h], 0
        jmp .done
.rd:    mov cx, [es:bx + 12h]
        mov dx, [es:bx + 14h]
        les di, [es:bx + 0Eh]
        call img_read
        les bx, [reqptr]
        mov [es:bx + 12h], cx
        mov ah, 81h
        jc .done
        mov ax, 0100h

.done:  les bx, [reqptr]
        mov [es:bx + 3], ax
        pop es
        pop ds
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        cli
        mov ss, [cs:savess]
        mov sp, [cs:savesp]
        popf
        retf

; ----------------------------------------------------------------------
; img_read: read CX image sectors from sector DX to ES:DI, through the
; extents of slot BP.  DS = SS = CS.  Returns CX = sectors read; CF and
; AL = device error code on failure.  Destroys AX, BX, DX, SI, DI, ES.

img_read:
        mov [rd_sec], dx
        mov [rd_left], cx
        mov word [rd_done], 0
        mov ax, dx
        add ax, cx
        jc .nf
        cmp ax, [bp + S.imgsecs]
        ja .nf
.loop:  cmp word [rd_left], 0
        je .ok
        lea si, [bp + S.extents]
        mov cx, [bp + S.nextent]
        mov ax, [rd_sec]
.find:  jcxz .nf
        cmp ax, [si + 4]
        jb .found
        sub ax, [si + 4]
        add si, 6
        dec cx
        jmp .find
.found: mov cx, [si + 4]                ; sectors left in this extent
        sub cx, ax
        cmp cx, [rd_left]
        jbe .c1
        mov cx, [rd_left]
.c1:    cmp cx, 64                      ; at most 32 KB a call
        jbe .c2
        mov cx, 64
.c2:    mov bx, ax
        mov ax, [si]
        mov dx, [si + 2]
        add ax, bx
        adc dx, 0
        push cx                         ; ES:DI with DI < 16
        mov bx, di
        mov cl, 4
        shr bx, cl
        mov cx, es
        add cx, bx
        mov es, cx
        and di, 0Fh
        pop cx
        call host_read
        jc .err
        add [rd_done], cx
        add [rd_sec], cx
        sub [rd_left], cx
        mov bx, cx
        push cx
        mov cl, 9
        shl bx, cl
        pop cx
        add di, bx
        jmp .loop
.ok:    mov cx, [rd_done]
        clc
        ret
.nf:    mov al, 8                       ; sector not found
.err:   mov cx, [rd_done]
        stc
        ret

; ----------------------------------------------------------------------
; host_read: read CX sectors from host sector DX:AX to ES:DI by calling
; the host drive (slot BP's) device driver, looked up in its DPB now.
; DS = SS = CS.  CF and AL = error code on failure.  Preserves BX, CX,
; DX, SI, DI, BP, ES.

host_read:
        push bx
        push cx
        push dx
        push si
        push di
        push bp
        push es
        mov byte [hostpkt], 1Eh
        mov bl, [bp + S.hostunit]
        mov [hostpkt + 1], bl
        mov byte [hostpkt + 2], 4       ; INPUT
        mov word [hostpkt + 3], 0
        mov [hostpkt + 0Eh], di
        mov [hostpkt + 10h], es
        mov [hostpkt + 12h], cx
        mov word [hostpkt + 16h], 0
        mov word [hostpkt + 18h], 0
        mov [hostpkt + 1Ah], ax
        mov [hostpkt + 1Ch], dx
        mov bx, [bp + S.dpbdrv]
        les si, [bp + S.hostdpb]
        mov cl, [es:si + bx + 4]        ; dpb_media
        mov [hostpkt + 0Dh], cl
        les si, [es:si + bx]            ; the driver's header
        mov cx, [es:si + 6]
        mov [hstrat], cx
        mov [hstrat + 2], es
        mov cx, [es:si + 8]
        mov [hintr], cx
        mov [hintr + 2], es
        test dx, dx
        jnz .huge
        cmp ax, 0FFFFh
        je .huge
        mov [hostpkt + 14h], ax
        jmp .call
.huge:  test word [es:si + 4], 2        ; 32-bit sector numbers
        jz .nf
        mov word [hostpkt + 14h], 0FFFFh
.call:  push ds
        push cs
        pop es
        mov bx, hostpkt
        call far [cs:hstrat]
        call far [cs:hintr]
        pop ds
        mov ax, [hostpkt + 3]
        test ah, 80h
        jnz .fail
        pop es
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        mov ax, [hostpkt + 12h]
        cmp ax, cx
        jne .short
        clc
        ret
.short: mov al, 0Bh                     ; read fault
        stc
        ret
.nf:    mov al, 8
.fail:  pop es
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        stc
        ret

          align 2
          times 512 db 0                ; the driver's stack
stacktop:
resident_end:

; The transient program works on slot 0 of its own copy (which becomes
; the resident one's slot 0 when it installs), by these names.
stg       equ slots
mounted   equ stg + S.mounted
changed   equ stg + S.changed
drive     equ stg + S.drive
hostdrv   equ stg + S.hostdrv
hostunit  equ stg + S.hostunit
hostdpb   equ stg + S.hostdpb
dpbdrv    equ stg + S.dpbdrv
imghandle equ stg + S.imghandle
imgsecs   equ stg + S.imgsecs
nextent   equ stg + S.nextent
extents   equ stg + S.extents
bpb       equ stg + S.bpb
imgpath   equ stg + S.imgpath
order     equ stg + S.order
oldnumio  equ stg + S.oldnumio
setnumio  equ stg + S.setnumio
olddpb    equ stg + S.olddpb
oldlink   equ stg + S.oldlink
oldcds    equ stg + S.oldcds
dpb       equ stg + S.dpb

; ======================================================================
; Transient part: the command line program.
; ======================================================================

main:
        cld
        mov di, bss_start               ; DOS does not clear it
        mov cx, bss_end - bss_start
        xor al, al
        rep stosb
        mov ah, 30h
        int 21h
        mov [dosmaj], al
        mov [dosmin], ah
        call parse_args

        cmp word [argc], 0
        je cmd_status
        mov si, [argv]
        mov di, s_help
        call streq
        je cmd_help
        mov di, s_h
        call streq
        je cmd_help
        mov di, s_q
        call streq
        je cmd_help
        mov di, s_sq
        call streq
        je cmd_help
        mov di, s_version
        call streq
        je cmd_version
        mov di, s_mount
        call streq
        je cmd_mount
        mov di, s_eject
        call streq
        je cmd_eject
        mov di, s_statusw
        call streq
        je cmd_status
        mov di, s_unload
        call streq
        je cmd_unload
        mov dx, m_badcmd
        jmp usage_error

cmd_help:
        mov si, m_usage
        call puts
        mov al, 0
        jmp exit

cmd_version:
        mov si, m_version
        call puts
        mov al, 0
        jmp exit

; bad usage: "vfd: MESSAGE 'ARG'" and the --help hint, status 1
usage_error:
        push si
        mov si, m_prefix
        call puts
        mov si, dx
        call puts
        mov si, m_q1
        call puts
        pop si
        call puts
        mov si, m_q2
        call puts
        mov si, m_try
        call puts
        mov al, 1
        jmp exit

; failure: "vfd: MESSAGE", status 2
fail:   push dx
        mov si, m_prefix
        call puts
        pop si
        call puts
        mov si, m_nl
        call puts
        mov al, 2
        jmp exit

exit:   mov ah, 4Ch
        int 21h

; ----------------------------------------------------------------------
; checks common to every command

check_dos:
        mov al, [dosmaj]
        cmp al, 3
        jb .old
        ja .ok
        cmp byte [dosmin], 10
        jb .old
.ok:    mov word [cdssize], 51h         ; DOS 3.x
        mov word [drvoff], 12h          ; dpb_driver_addr, DOS 2 and 3
        mov word [sfsize], 35h          ; an SFT entry
        cmp al, 4
        jb .done
        mov word [cdssize], 58h
        mov word [drvoff], 13h
        mov word [sfsize], 3Bh
.done:  ret
.old:   mov dx, m_olddos
        jmp fail

; parse_drive: SI = "X:" -> AL = drive index; else usage error
parse_drive:
        mov al, [si]
        cmp al, 'A'
        jb .bad
        cmp al, 'Z'
        ja .bad
        cmp word [si + 1], ':'          ; ':' then the terminator
        jne .bad
        sub al, 'A'
        ret
.bad:   mov dx, m_baddrive
        jmp usage_error

; find_resident: CF clear and ES = resident segment if installed
find_resident:
        mov ax, MPX_ID << 8
        xor bx, bx
        xor cx, cx
        int 2Fh
        cmp al, 0FFh
        jne .no
        cmp bx, 'VF'
        jne .no
        cmp cx, 'D1'
        jne .no
        clc
        ret
.no:    push cs
        pop es
        stc
        ret

; ----------------------------------------------------------------------
; Ctrl-C and critical errors while VFD runs a command: Ctrl-C is ignored,
; and a critical error fails the call (or is ignored, if DOS does not
; allow failing it), so DOS never aborts the process.  That matters
; because VFD sometimes makes the resident copy's PSP the current one,
; to open or close the image there; an abort then would end the
; resident copy.  DOS puts both vectors back from the PSP at exit.
; Every critical error is recorded in criterr: an ignored one may leave
; DOS reporting success with wrong data, so MOUNT and EJECT check it
; (crit_check) before they change anything, and refuse.

int23:  iret

int24:  mov byte [cs:criterr], 1
        mov al, 3                       ; fail
        test ah, 08h
        jnz .r
        mov al, 0                       ; ignore
        test ah, 20h
        jnz .r
        mov al, 3
.r:     iret

guard:  mov byte [criterr], 0
        mov dx, int23
        mov ax, 2523h
        int 21h
        mov dx, int24
        mov ax, 2524h
        int 21h
        ret

; res_open: open imgpath read-only, denying write, in the resident
; copy's PSP (segment ES).  CF, or AX = the handle there.
res_open:
        push bx
        push dx
        mov bx, es
        mov ah, 50h
        int 21h
        mov dx, imgpath
        mov ax, 3D20h
        int 21h
        pushf
        push ax
        mov bx, cs
        mov ah, 50h
        int 21h
        pop ax
        popf
        pop dx
        pop bx
        ret

; res_close: close handle BX of the resident copy's PSP (segment ES).
; CF and AX = DOS's error if the close failed (FFFFh, no handle: CF
; clear).
res_close:
        cmp bx, 0FFFFh
        je .r                           ; equal: CF clear
        push bx
        mov bx, es
        mov ah, 50h
        int 21h
        pop bx
        mov ah, 3Eh
        int 21h
        pushf
        push ax
        mov bx, cs
        mov ah, 50h
        int 21h
        pop ax
        popf
.r:     ret

; ----------------------------------------------------------------------
; VFD MOUNT d: image

cmd_mount:
        call check_dos
        cmp word [argc], 3
        je .n3
        cmp word [argc], 4
        jne .nops
        mov si, [argv + 6]
        mov di, s_replace
        call streq
        jne .badopt
        mov byte [replace], 1
        jmp .n3
.badopt:
        mov dx, m_badopt
        jmp usage_error
.nops:  mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n3:    mov si, [argv + 2]
        call parse_drive
        mov [drive], al
        call guard

        ; the image's full name
        mov si, [argv + 4]
        push cs
        pop es
        mov di, imgpath
        mov ah, 60h
        int 21h
        jnc .named
        mov dx, m_noopen
        jmp fail_name
.named:
        ; write DOS's dirty buffers, so that the FAT and the image on
        ; the disk are what DOS has
        mov ah, 0Dh
        int 21h

        ; open it denying others write access, so that from now on no
        ; one can change it through DOS (if sharing is enforced, below)
        mov dx, imgpath
        mov ax, 3D20h
        int 21h
        jnc .opened
        mov dx, m_noopen
        jmp fail_name
.opened:
        mov [handle], ax

        ; is sharing enforced?  SHARE must say it is installed, and a
        ; second open of the image, denying all, must be refused while
        ; our handle is open, as a sharing violation (extended error
        ; 20h) and not for any other reason.  Nothing is written.
        mov ax, 1000h                   ; SHARE's installation check
        int 2Fh
        cmp al, 0FFh
        je .shinst
        mov dx, m_noshare
        jmp fail_close
.shinst:
        mov bx, 0FFFFh                  ; a known extended error first
        mov ah, 3Eh                     ; (6, invalid handle), so that a
        int 21h                         ; refusal DOS did not make shows
        mov dx, imgpath
        mov ax, 3D10h
        int 21h
        jc .shared
        mov bx, ax                      ; it was not refused: no SHARE
        mov ah, 3Eh
        int 21h
        mov dx, m_noshare
        jmp fail_close
.shared:
        push ds
        mov ah, 59h                     ; why?
        xor bx, bx
        int 21h
        pop ds
        cmp ax, 20h                     ; a sharing violation
        je .sft
        mov dx, m_noprobe
        jmp fail_close

        ; the file's system file table entry
.sft:   mov bx, [handle]
        mov ax, 1220h
        int 2Fh
        jc .nosft
        mov bl, [es:di]
        xor bh, bh
        mov ax, 1216h
        int 2Fh
        jnc .gotsft
.nosft: mov dx, m_nosft
        jmp fail_close
.gotsft:
        mov ax, [es:di + 5]             ; sf_flags
        test ax, 8080h                  ; remote, or a device
        jz .local
        mov dx, m_notlocal
        jmp fail_close
.local: and al, 3Fh
        mov [hostdrv], al
        cmp al, [drive]
        jne .other
        mov dx, m_selfhost
        jmp fail_close
.other: mov ax, [es:di + 0Bh]           ; sf_firclus
        mov [firclus], ax
        mov ax, [es:di + 11h]           ; sf_size
        mov dx, [es:di + 13h]
        mov [fsize], ax
        mov [fsize + 2], dx
        les si, [es:di + 7]             ; sf_devptr: the host's DPB
        mov [hostdpb], si
        mov [hostdpb + 2], es

        ; not on any VFD drive, under any letter (SUBST, JOIN): reading
        ; it would call VFD's driver from inside itself, and a change
        ; or eject of that drive would pull it from under this one
        call find_resident
        jc .notvfd
        mov ax, es
        les si, [hostdpb]
        mov bx, [drvoff]
        cmp word [es:si + bx], devhdr
        jne .notvfd
        cmp [es:si + bx + 2], ax
        jne .notvfd
        mov dx, m_onvfd
        jmp fail_close
.notvfd:
        ; the image: its size, then its BPB
        call image_geometry

        ; the host drive, from its DPB
        les si, [hostdpb]
        cmp word [es:si + 2], 512
        je .s512
        mov dx, m_secsize
        jmp fail_close
.s512:  mov al, [es:si + 1]
        mov [hostunit], al
        mov al, [es:si + 4]
        inc al
        xor ah, ah
        mov [spc], ax
        mov al, [es:si + 5]
        mov [shift], al
        mov ax, [es:si + 6]
        mov [firstfat], ax
        mov ax, [es:si + 0Bh]
        mov [firstsec], ax
        mov ax, [es:si + 0Dh]
        mov [maxclus], ax
        mov al, [es:si + 8]             ; FATs
        mov [nfats], al
        mov ax, [es:si + 0Fh]           ; sectors a FAT: a word from DOS 4,
        cmp word [drvoff], 13h          ; a byte before
        je .fatw
        xor ah, ah
.fatw:  mov [fatsecs], ax
        mov ax, [drvoff]
        mov [dpbdrv], ax
        push cs
        pop es
        mov bp, stg                     ; img_read's and host_read's slot
        call find_extents
        call verify
        call crit_check                 ; nothing above was ignored

        mov byte [mounted], 1
        mov byte [changed], 1

        call find_resident
        jnc .inst
        mov [rseg], cs                  ; not installed: this copy will be,
        mov word [rslot], stg           ; slot 0
        mov byte [order], 1
        mov ah, 52h
        int 21h
        les bx, [es:bx]                 ; IO.SYS's driver: the first DPB's
        mov si, [drvoff]
        mov ax, [es:bx + si]
        mov [iosysdrv], ax
        mov ax, [es:bx + si + 2]
        mov [iosysdrv + 2], ax
        jmp install
.inst:  mov [rseg], es
        mov ax, [es:iosysdrv]
        mov [iosysdrv], ax
        mov ax, [es:iosysdrv + 2]
        mov [iosysdrv + 2], ax
        mov al, [drive]
        call find_slot
        jnc .same
        jmp attach                      ; a drive VFD does not serve yet

        ; a drive VFD serves: change the image in it
.same:  mov [rslot], bx
        call res_open                   ; the resident copy's own handle
        jnc .resopen
        mov dx, m_noopen
        jmp fail_close
.resopen:
        mov [imghandle], ax
        mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0           ; the new handle goes again, and
        je .commit                      ; the old image stays
        mov bx, [imghandle]
        call res_close
        call crit_check
.commit:
        mov di, [rslot]
        mov bx, [es:di + S.imghandle]   ; the old image's handle
        mov si, stg
        mov cx, S.mend
        cli
        rep movsb
        sti
        call res_close                  ; closed only now: no gap
        mov dx, m_closeold
        jc .oldbad
        mov dx, m_critold
        cmp byte [criterr], 0
        je .oldok
.oldbad:
        push dx
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        call mounted_line               ; mounted, but say what went wrong
        pop dx
        jmp fail
.oldok: mov bx, [handle]
        mov ah, 3Eh
        int 21h
        jmp mounted_msg

; another drive for a resident VFD, in a free slot
attach:
        mov bx, slots                   ; a free slot, and the next order
        xor dx, dx
        mov cx, NSLOT
.slot:  mov al, [es:bx + S.order]
        test al, al
        jnz .used
        mov [rslot], bx
.used:  cmp al, dl
        jbe .next
        mov dl, al
.next:  add bx, S_size
        loop .slot
        cmp word [rslot], 0
        jne .free
        mov dx, m_twodrives
        jmp fail_close
.free:  inc dl
        mov [order], dl
        call attach_check
        call attach_prepare
        mov es, [rseg]
        call res_open
        jnc .opened
        mov dx, m_noopen
        jmp fail_close
.opened:
        mov [imghandle], ax
        mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0
        je .copy
        mov bx, [imghandle]
        call res_close
        call crit_check
.copy:  mov si, stg                     ; the whole slot, then DOS's tables
        mov di, [rslot]
        mov cx, S_size
        cli
        rep movsb
        call attach_commit
        sti
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        jmp mounted_msg

; first MOUNT: become the drive and stay resident
install:
        call attach_check
        call attach_prepare
        mov ax, 3500h + 2Fh
        int 21h
        mov [old2f], bx
        mov [old2f + 2], es
        cli
        call attach_commit
        sti
        mov dx, int2f
        mov ax, 2500h + 2Fh
        int 21h

        call mounted_line
        mov si, m_resident
        call puts
        mov ax, resident_end + 15
        and ax, 0FFF0h
        call putdec
        mov si, m_bytes
        call puts

        ; this PSP stays, and keeps the image open: its handle is ours
        mov ax, [handle]
        mov [imghandle], ax
        xor bx, bx                      ; the standard handles go: they
.std:   cmp bx, [handle]                ; would keep whatever they were
        je .skip                        ; redirected to open for ever
        mov ah, 3Eh
        int 21h
.skip:  inc bx
        cmp bx, 5
        jb .std
        mov es, [2Ch]                   ; the environment
        mov ah, 49h
        int 21h
        mov dx, (resident_end - $$ + 100h + 15) >> 4
        mov ax, 3100h
        int 21h

mounted_msg:
        call mounted_line
        mov al, 0
        jmp exit

; find_slot: the slot of resident copy ES serving drive AL: CF clear
; and BX = it, or CF
find_slot:
        mov bx, slots
        mov cx, NSLOT
.l:     cmp byte [es:bx + S.order], 0
        je .n
        cmp [es:bx + S.drive], al
        je .f
.n:     add bx, S_size
        loop .l
        stc
        ret
.f:     clc
        ret

; ----------------------------------------------------------------------
; Attaching a drive to DOS, in three steps: attach_check, that DOS can
; spare it (fail_close if not); attach_prepare, the slot's attach part
; and DPB, in stg, for slot rslot of the copy at rseg; attach_commit,
; with interrupts off, the chain link, NUMIO and the CDS entry.
;
; A drive DOS has no DPB for is added at the end of the chain, if it is
; below LASTDRIVE.  A DPB DOS has for the drive is replaced if it is a
; phantom floppy's (see phantom), or, with --replace, a real floppy's
; (A: or B: on IO.SYS's driver, the BIOS has it), either with no file
; open on it; never anything else.  Its CDS entry must be in use only for that
; DPB: not SUBST, JOIN or network.

attach_check:
        mov ah, 52h                     ; the list of lists
        int 21h
        mov [lol], bx
        mov [lol + 2], es
        mov al, [drive]
        cmp al, [es:bx + 21h]           ; LASTDRIVE
        jb .inrange
        mov dx, m_lastdrive
        jmp fail_close
.inrange:
        les di, [es:bx + 16h]           ; the CDS array
        xor ah, ah
        mul word [cdssize]
        add di, ax
        mov [cds], di
        mov [cds + 2], es
        mov ax, [es:di + 45h]           ; the DPB it points at, if any
        mov [cdsdpb], ax
        mov ax, [es:di + 47h]
        mov [cdsdpb + 2], ax
        mov byte [isreplace], 0
        call find_dpb
        jc .nodpb
        call phantom
        jnc .open                       ; a phantom: replaced
        cmp al, 2
        jne .used                       ; not a floppy at all
        cmp byte [replace], 0
        je .used                        ; a real floppy: only if told
.open:  mov ax, [olddpb]                ; either way, with no file open
        mov dx, [olddpb + 2]            ; through it (a phantom B: may be
        call files_open                 ; the one real drive's alias)
        jnc .take
        mov dx, m_filesopen2
        jmp fail_close
.take:  mov byte [isreplace], 1
.nodpb: les di, [cds]
        mov ax, [es:di + 43h]
        test ax, 0B000h                 ; network, JOIN, SUBST
        jnz .used
        test ax, 4000h                  ; in use: only as that DPB
        jz .free
        cmp byte [isreplace], 0
        je .used
        mov ax, [cdsdpb]
        cmp ax, [olddpb]
        jne .used
        mov ax, [cdsdpb + 2]
        cmp ax, [olddpb + 2]
        je .free
.used:  mov dx, m_inuse
        jmp fail_close
.free:  ret

attach_prepare:
        ; keep DOS's CDS entry, for UNLOAD to put back
        push ds
        lds si, [cds]
        push cs
        pop es
        mov di, oldcds
        mov cx, [cs:cdssize]
        rep movsb
        pop ds
        ; the DPB, from the image's BPB
        mov si, bpb
        mov bp, dpb
        mov ah, 53h
        int 21h
        push cs
        pop ds
        mov al, [drive]
        mov [dpb], al
        xor cl, cl                      ; the unit: the slot's number
        cmp word [rslot], slots
        je .unit
        inc cl
.unit:  mov [dpb + 1], cl
        mov bx, [drvoff]
        mov word [dpb + bx], devhdr
        mov ax, [rseg]
        mov [dpb + bx + 2], ax
        mov byte [dpb + bx + 5], 0FFh   ; never accessed: media check
        mov word [dpb + bx + 6], 0FFFFh ; the end of the chain
        mov word [dpb + bx + 8], 0FFFFh
        ; its place in the chain: the DPB it replaces, or the end
        mov si, bx
        add si, 6                       ; dpb_next_dpb
        les bx, [lol]
        mov al, [es:bx + 20h]           ; NUMIO, and what it becomes
        mov [oldnumio], al
        mov ah, [drive]
        inc ah
        cmp ah, al
        jae .numio
        mov ah, al
.numio: mov [setnumio], ah
        cmp byte [isreplace], 0
        je .toend
        les bx, [olddpb]                ; ours goes where it was
        mov ax, [es:bx + si]
        mov dx, [es:bx + si + 2]
        mov [dpb + si], ax
        mov [dpb + si + 2], dx
        ret
.toend: mov di, bx                      ; the last link
        mov cx, 32
.walk:  cmp word [es:di], 0FFFFh
        je .last
        les di, [es:di]
        add di, si
        loop .walk
        mov dx, m_nochain
        jmp fail_close
.last:  mov [oldlink], di
        mov [oldlink + 2], es
        mov word [olddpb], 0
        mov word [olddpb + 2], 0
        ret

; attach_commit: with interrupts off (the caller's), DS = CS
attach_commit:
        les di, [oldlink]
        mov ax, [rslot]
        add ax, S.dpb
        mov [es:di], ax
        mov dx, [rseg]
        mov [es:di + 2], dx
        les bx, [lol]
        mov cl, [setnumio]
        mov [es:bx + 20h], cl
        ; the CDS entry: "X:\", in use, our DPB
        les di, [cds]
        push ax
        mov al, [drive]
        add al, 'A'
        mov ah, ':'
        stosw
        mov ax, '\'
        stosw
        pop ax
        mov di, [cds]
        mov word [es:di + 43h], 4000h   ; curdir_flags: in use
        mov [es:di + 45h], ax           ; curdir_devptr
        mov [es:di + 47h], dx
        mov word [es:di + 49h], 0FFFFh  ; curdir_ID: not yet known
        mov word [es:di + 4Bh], 0FFFFh
        mov word [es:di + 4Dh], 0       ; curdir_user_word
        mov word [es:di + 4Fh], 2       ; curdir_end
        cmp word [cdssize], 58h
        jb .done
        mov byte [es:di + 51h], 0       ; curdir_type
        mov word [es:di + 52h], 0       ; curdir_ifs_hdr
        mov word [es:di + 54h], 0
        mov word [es:di + 56h], 0       ; curdir_fsda
.done:  ret

; find_dpb: look for a DPB for our drive in DOS's chain of DPBs.  CF
; clear if there is one: olddpb is it, and oldlink the link (in the list
; of lists or the DPB before) that points at it; ES:DI = the DPB.
find_dpb:
        les di, [lol]                   ; ES:DI: a link
        mov si, [drvoff]
        add si, 6                       ; dpb_next_dpb
        mov cx, 32
        mov al, [drive]
.walk:  cmp word [es:di], 0FFFFh        ; the end
        je .none
        mov [oldlink], di
        mov [oldlink + 2], es
        les di, [es:di]
        cmp [es:di], al
        je .found
        add di, si
        loop .walk
.none:  stc
        ret
.found: mov [olddpb], di
        mov [olddpb + 2], es
        clc
        ret

; phantom: what the DPB at ES:DI, for our drive, is.  CF clear: a
; floppy drive the BIOS does not have: A: or B: on IO.SYS's own driver,
; IO.SYS's unit of the same number, with fewer floppy drives in the
; BIOS's equipment word than that.  MS-DOS 4.00 keeps A: and B: on a
; machine with no floppy drive, and one drive serves as both A: and B:;
; reading such a drive fails.  Else CF, and AL = 2 for a floppy drive
; the BIOS has, 0 for anything else.
phantom:
        mov al, [drive]
        cmp al, 2
        jae .no
        cmp [es:di], al                 ; for this drive
        jne .no
        cmp [es:di + 1], al             ; IO.SYS's unit of the same number
        jne .no
        mov bx, [drvoff]                ; on IO.SYS's driver
        mov dx, [es:di + bx]
        cmp dx, [iosysdrv]
        jne .no
        mov dx, [es:di + bx + 2]
        cmp dx, [iosysdrv + 2]
        jne .no
        int 11h                         ; floppy drives in the BIOS
        xor cl, cl
        test al, 1
        jz .count
        mov cl, al
        rol cl, 1
        rol cl, 1
        and cl, 3
        inc cl
.count: mov al, 2
        cmp [drive], cl
        jb .real                        ; a real drive
        clc
        ret
.no:    mov al, 0
.real:  stc
        ret

; files_open: CF if a file is open on the drive whose DPB is DX:AX (an
; SFT entry in use, not a device or a network file, on that DPB)
files_open:
        push es
        mov [tdpb], ax
        mov [tdpb + 2], dx
        mov ah, 52h
        int 21h
        les di, [es:bx + 4]             ; the first SFT block
.blk:   cmp di, 0FFFFh
        je .none
        mov cx, [es:di + 4]
        lea si, [di + 6]
.ent:   jcxz .nextb
        cmp word [es:si], 0             ; sf_ref_count
        je .skip
        test word [es:si + 5], 8080h    ; network, device
        jnz .skip
        mov ax, [es:si + 7]             ; sf_devptr
        cmp ax, [tdpb]
        jne .skip
        mov ax, [es:si + 9]
        cmp ax, [tdpb + 2]
        jne .skip
        pop es
        stc
        ret
.skip:  add si, [sfsize]
        dec cx
        jmp .ent
.nextb: les di, [es:di]
        jmp .blk
.none:  pop es
        clc
        ret

; "A: is C:\X.IMG, 2880 sectors in 3 extents on C:, read-only"
mounted_line:
        mov al, [drive]
        call putdrive
        mov si, m_is
        call puts
        mov si, imgpath
        call puts
        mov si, m_comma
        call puts
        mov ax, [imgsecs]
        call putdec
        mov si, m_secsin
        call puts
        mov ax, [nextent]
        call putdec
        mov si, m_extson
        call puts
        mov al, [hostdrv]
        call putdrive
        mov si, m_ro
        call puts
        ret

; crit_check: refuse (fail_close) if a critical error was recorded
crit_check:
        cmp byte [criterr], 0
        jne .bad
        ret
.bad:   mov dx, m_crit
        jmp fail_close

fail_close:
        push dx
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        pop dx
        jmp fail

; "vfd: MESSAGE 'NAME'", status 2
fail_name:
        push dx
        mov si, m_prefix
        call puts
        pop si
        call puts
        mov si, m_q1
        call puts
        mov si, [argv + 4]
        call puts
        mov si, m_q2
        call puts
        mov al, 2
        jmp exit

; ----------------------------------------------------------------------
; image_geometry: check the image's size and take its BPB.  The size
; must be a standard floppy's.  A boot sector with a BPB (512 bytes a
; sector) must agree with that size and be self-consistent, and is
; used; a contradictory or damaged one is refused.  A boot sector with
; no BPB is accepted only for the DOS 1 formats (160K, 180K, 320K,
; 360K) whose first FAT byte is the format's media byte, followed by
; FFh FFh; their standard BPB is used.

image_geometry:
        push cs
        pop es
        test word [fsize], 01FFh
        jnz .badsize
        mov ax, [fsize]                 ; sectors = size / 512
        mov dx, [fsize + 2]
        mov cx, 9
.div:   shr dx, 1
        rcr ax, 1
        loop .div
        test dx, dx
        jnz .badsize
        mov [imgsecs], ax
        mov si, formats
.find:  cmp word [si + 8], 0            ; total sectors in the table BPB
        je .badsize
        cmp ax, [si + 8]
        je .found
        add si, 25
        jmp .find
.found: mov [stdbpb], si
        ; the boot sector and the first FAT sector
        mov bx, [handle]
        mov dx, bootbuf
        mov cx, 1024
        mov ah, 3Fh
        int 21h
        jc .badsize
        cmp ax, 1024
        jne .badsize
        mov si, bootbuf + 0Bh
        cmp word [si], 512              ; a BPB, by its bytes per sector
        jne .nobpb
        mov al, [si + 2]                ; sectors per cluster: 1, 2, ... 128
        test al, al
        jz .badbpb
        mov ah, al
        dec ah
        test al, ah
        jnz .badbpb
        cmp word [si + 3], 0            ; reserved sectors
        je .badbpb
        mov al, [si + 5]                ; FATs: 1 or 2
        dec al
        cmp al, 1
        ja .badbpb
        mov ax, [si + 6]                ; root entries: whole sectors
        test ax, ax
        jz .badbpb
        test ax, 0Fh
        jnz .badbpb
        mov ax, [imgsecs]
        cmp [si + 8], ax                ; total sectors: the image's
        jne .badbpb
        mov al, [si + 0Ah]              ; media: F0h, or F8h to FFh
        cmp al, 0F0h
        je .media
        cmp al, 0F8h
        jb .badbpb
.media:
        mov ax, [si + 0Bh]              ; FAT sectors
        test ax, ax
        jz .badbpb
        ; reserved + FATs * FAT sectors + root sectors < total
        mov cl, [si + 5]
        xor ch, ch
        mul cx
        test dx, dx
        jnz .badbpb
        add ax, [si + 3]
        jc .badbpb
        mov dx, [si + 6]
        mov cl, 4
        shr dx, cl                      ; root sectors = entries / 16
        add ax, dx
        jc .badbpb
        cmp ax, [imgsecs]
        jae .badbpb
        ; the data clusters: FAT12's, as every floppy's, so at most
        ; 4084, and the FAT must have an entry for each, and the two
        ; reserved ones
        neg ax
        add ax, [imgsecs]               ; data sectors
        xor dx, dx
        mov cl, [si + 2]
        xor ch, ch
        div cx
        test ax, ax
        jz .badbpb
        cmp ax, 4084
        ja .badbpb
        add ax, 2                       ; entries
        mov dx, ax                      ; bytes = entries * 1.5, up
        inc dx
        shr dx, 1
        add ax, dx
        add ax, 511
        mov cl, 9
        shr ax, cl
        cmp ax, [si + 0Bh]
        ja .badbpb
        mov di, [stdbpb]                ; the geometry: the format's own
        mov ax, [si + 0Dh]              ; sectors a track
        cmp ax, [di + 13]
        jne .badbpb
        mov ax, [si + 0Fh]              ; heads
        cmp ax, [di + 15]
        jne .badbpb
        mov di, bpb
        mov cx, 25
        rep movsb
        mov word [bpb + 17], 0          ; hidden sectors 0, no big total
        mov word [bpb + 19], 0
        mov word [bpb + 21], 0
        mov word [bpb + 23], 0
        ret
.nobpb: mov si, [stdbpb]
        cmp word [si + 8], 720          ; DOS 1 formats: up to 360K
        ja .badnobpb
        mov al, [si + 10]               ; FAT starts media, FFh, FFh
        cmp [bootbuf + 512], al
        jne .badnobpb
        cmp word [bootbuf + 513], 0FFFFh
        jne .badnobpb
        mov di, bpb
        mov cx, 25
        rep movsb
        ret
.badsize:
        mov dx, m_badsize
        jmp fail_name_close
.badbpb:
        mov dx, m_badbpb
        jmp fail_name_close
.badnobpb:
        mov dx, m_nobpb
        jmp fail_name_close

fail_name_close:
        push dx
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        pop dx
        jmp fail_name

; ----------------------------------------------------------------------
; find_extents: follow the file's cluster chain in the host's FAT and
; record the host sectors that hold the image's imgsecs sectors.  The
; whole chain is checked, since DOS and VFD would agree on a damaged
; one and verify could not tell: every cluster in it is a data cluster
; of the volume (the special values, free 0, reserved 1 and FFF0h-FFF6h,
; and bad FFF7h, are told apart before the range is checked), none
; comes twice, it ends (FFF8h-FFFFh) exactly after the clusters the
; file's size needs, and every copy of the FAT says the same of each.

find_extents:
        mov word [nextent], 0
        mov word [fatcache], 0FFFFh
        mov word [fatcache2], 0FFFFh
        mov di, seen                    ; no cluster seen yet
        mov cx, 4096
        xor ax, ax
        rep stosw
        mov ax, [imgsecs]
        mov [need], ax
        mov ax, [firclus]
.next:  cmp ax, 0FFF0h                  ; reserved, bad, or an early end
        jae .bad
        cmp ax, 2                       ; free, or reserved
        jb .bad
        cmp ax, [maxclus]
        ja .bad
        mov [clus], ax
        mov bx, ax                      ; seen before: a loop
        mov cl, 3
        shr bx, cl
        mov cl, al
        and cl, 7
        mov ch, 1
        shl ch, cl
        test [seen + bx], ch
        jnz .bad
        or [seen + bx], ch
        ; host sector = firstsec + (cluster - 2) << shift
        sub ax, 2
        xor dx, dx
        mov cl, [shift]
        xor ch, ch
        jcxz .noshift
.sh:    shl ax, 1
        rcl dx, 1
        loop .sh
.noshift:
        add ax, [firstsec]
        adc dx, 0
        mov cx, [spc]                   ; sectors of this cluster we need
        cmp cx, [need]
        jbe .take
        mov cx, [need]
.take:  sub [need], cx
        ; extend the last extent, or start one
        mov bx, [nextent]
        test bx, bx
        jz .new
        dec bx
        mov si, bx
        shl si, 1
        add si, bx
        shl si, 1
        add si, extents                 ; SI = last extent
        mov bx, [si]
        mov di, [si + 2]
        add bx, [si + 4]
        adc di, 0
        cmp bx, ax
        jne .new
        cmp di, dx
        jne .new
        add [si + 4], cx
        jmp .more
.new:   mov bx, [nextent]
        cmp bx, MAXEXT
        jb .room
        mov dx, m_fragmented
        jmp fail_name_close
.room:  mov si, bx
        shl si, 1
        add si, bx
        shl si, 1
        add si, extents
        mov [si], ax
        mov [si + 2], dx
        mov [si + 4], cx
        inc word [nextent]
.more:  mov ax, [clus]
        call fat_next
        cmp word [need], 0
        jne .next
        cmp ax, 0FFF8h                  ; the end, and no more
        jb .bad
        ret
.bad:   mov dx, m_badchain
        jmp fail_name_close

; fat_next: AX = cluster -> AX = the next one in the host's FAT, the
; same in every copy of it; FAT12's special values as FAT16's
fat_next:
        mov [fnclus], ax
        mov bx, ax
        cmp word [maxclus], 0FF5h
        ja .fat16
        shr bx, 1                       ; FAT12: offset = 1.5 * cluster
        add bx, ax
        mov dx, bx
        mov cl, 9
        shr dx, cl
        and bx, 01FFh
        jmp .read
.fat16: mov dl, ah                      ; offset = 2 * cluster
        xor dh, dh
        xor bh, bh
        shl bx, 1
.read:  mov [fnoff], bx
        mov [fnsec], dx
        mov ax, dx
        add ax, [firstfat]
        mov si, fatcache
        mov di, fatbuf
        call fat_entry
        mov [fnval], dx
        mov cx, 1
.copy:  cmp cl, [nfats]
        jae .same
        mov ax, [fatsecs]
        mul cx
        add ax, [fnsec]
        add ax, [firstfat]
        push cx
        mov si, fatcache2
        mov di, fatbuf2
        call fat_entry
        pop cx
        cmp dx, [fnval]
        jne .differ
        inc cx
        jmp .copy
.same:  mov ax, [fnval]
        ret
.differ:
        mov dx, m_fatcopies
        jmp fail_name_close

; fat_entry: the entry for cluster fnclus at offset fnoff of the two
; host sectors from AX (FAT sectors, cached: SI = the sector cached,
; DI = the 1024-byte buffer) -> DX
fat_entry:
        cmp ax, [si]
        je .have
        mov [si], ax
        push di
        xor dx, dx
        mov cx, 2                       ; a FAT12 entry may span two
        push cs
        pop es
        call host_read
        pop di
        jnc .have
        mov dx, m_readfat
        jmp fail_name_close
.have:  mov bx, [fnoff]
        mov dx, [di + bx]
        cmp word [maxclus], 0FF5h
        ja .got
        test byte [fnclus], 1
        jz .even
        mov cl, 4
        shr dx, cl
        jmp .f12
.even:  and dx, 0FFFh
.f12:   cmp dx, 0FF0h
        jb .got
        or dx, 0F000h                   ; FAT12's special values as FAT16's
.got:   ret

; ----------------------------------------------------------------------
; verify: the whole image, read through DOS and through the extents,
; must be the same.

verify:
        mov bx, [handle]
        mov ax, 4200h
        xor cx, cx
        xor dx, dx
        int 21h
        xor ax, ax
        mov [vsec], ax
.loop:  mov cx, [imgsecs]
        sub cx, [vsec]
        jz .done
        cmp cx, 8
        jbe .n
        mov cx, 8
.n:     mov [vcount], cx
        mov dx, cx
        mov cl, 9
        shl dx, cl
        mov cx, dx
        mov bx, [handle]
        mov dx, bufa
        mov ah, 3Fh
        int 21h
        jc .rerr
        cmp ax, cx
        jne .rerr
        mov dx, [vsec]
        mov cx, [vcount]
        push cs
        pop es
        mov di, bufb
        call img_read
        jc .rerr
        push cs
        pop es
        mov cx, [vcount]
        mov ax, cx
        mov cl, 8
        shl ax, cl                      ; words
        mov cx, ax
        mov si, bufa
        mov di, bufb
        repe cmpsw
        jne .differ
        mov ax, [vcount]
        add [vsec], ax
        jmp .loop
.done:  ret
.rerr:  mov dx, m_readimg
        jmp fail_name_close
.differ:
        mov dx, m_differ
        jmp fail_name_close

; ----------------------------------------------------------------------
; VFD EJECT d:

cmd_eject:
        call check_dos
        cmp word [argc], 2
        je .n2
        mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n2:    mov si, [argv + 2]
        call parse_drive
        mov [drive], al
        call find_resident
        jc .notours
        mov [rseg], es
        mov al, [drive]
        call find_slot
        jc .notours
        mov [rslot], bx
        call guard
        mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0           ; DOS's buffers may not be written:
        je .eject                       ; the image stays in the drive
        mov dx, m_crit
        jmp fail
.eject: mov es, [rseg]
        mov di, [rslot]
        cli
        mov byte [es:di + S.mounted], 0
        mov byte [es:di + S.changed], 1
        mov bx, 0FFFFh
        xchg bx, [es:di + S.imghandle]
        sti
        push bx
        call res_close                  ; the image is free again
        pop bx
        jnc .closed
        cli                             ; still open: it stays mounted
        mov [es:di + S.imghandle], bx
        mov byte [es:di + S.mounted], 1
        sti
        mov dx, m_noclose
        jmp fail_drive
.closed:
        mov al, [drive]
        call putdrive
        mov si, m_ejected
        call puts
        mov dx, m_critold
        cmp byte [criterr], 0
        jne fail
        mov al, 0
        jmp exit
.notours:
        mov dx, m_notours
        jmp fail

; ----------------------------------------------------------------------
; VFD STATUS (also VFD alone): a line for each drive

cmd_status:
        call find_resident
        jnc .inst
        mov si, m_notinst
        call puts
        mov al, 0
        jmp exit
.inst:  mov [rseg], es
        mov bx, slots
.slot:  mov es, [rseg]
        cmp byte [es:bx + S.order], 0
        je .next
        push bx
        call get_slot
        cmp byte [mounted], 0
        je .empty
        call mounted_line
        jmp .done
.empty: mov al, [drive]
        call putdrive
        mov si, m_empty
        call puts
.done:  pop bx
.next:  add bx, S_size
        cmp bx, slots + NSLOT * S_size
        jb .slot
        mov al, 0
        jmp exit

; ----------------------------------------------------------------------
; VFD UNLOAD: detach every drive, put back what attaching changed, and
; free the resident copy.  Everything that can be is checked first, and
; refuses with nothing changed: INT 2Fh must still be VFD's; for each
; drive, in the reverse of the order attached, its CDS entry and the
; chain link must still point at VFD's DPB and NUMIO be what VFD left;
; no file may be open on it, and it may not be the current drive; and
; VFD's memory block must be intact and its own.  Then DOS's buffers
; are flushed and invalidated (INT 21h AH=0Dh: "flush and invalidate
; all buffers", MS-DOS 4.00's $DISK_RESET), so that none holds a sector
; of a VFD drive under a letter that is about to be another drive.
; Each drive is ejected and its image closed: if DOS fails a close, the
; image goes back in, still open, and UNLOAD stops there, VFD installed
; and DOS's tables untouched, to be run again (drives ejected before it
; stay empty).  Then the chain, the CDS entries and NUMIO are put back,
; a replaced DPB marked never accessed, so that DOS checks that drive's
; media again before using it; INT 2Fh is put back and the memory
; freed.  A critical error ignored while closing, or a free DOS fails,
; can't be undone by then: they are reported, status 2, after "VFD
; unloaded".

cmd_unload:
        call check_dos
        cmp word [argc], 1
        je .n1
        mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n1:    call find_resident
        jnc .inst
        mov dx, m_notinst1
        jmp fail
.inst:  mov [rseg], es
        call guard
        mov ax, 352Fh
        int 21h
        cmp bx, int2f
        jne .hooked
        mov ax, es
        cmp ax, [rseg]
        je .ours
.hooked:
        mov dx, m_hooked
        jmp fail
.ours:  mov ah, 19h
        int 21h
        mov [curdrv], al
        mov ah, 52h
        int 21h
        mov [lol], bx
        mov [lol + 2], es
        mov al, [es:bx + 20h]
        mov [numio], al

        mov byte [ord], NSLOT           ; check, latest attached first
.check: mov al, [ord]
        test al, al
        jz .flush
        mov es, [rseg]
        call slot_by_order
        jc .cnext
        call get_slot
        mov al, [drive]
        cmp al, [curdrv]
        jne .notcur
        mov dx, m_curdrv
        jmp fail_drive
.notcur:
        call cds_of
        mov ax, [es:di + 43h]
        and ax, 0F000h
        cmp ax, 4000h
        jne .changed
        mov ax, [rslot]
        add ax, S.dpb
        mov dx, [rseg]
        cmp [es:di + 45h], ax
        jne .changed
        cmp [es:di + 47h], dx
        jne .changed
        les di, [oldlink]
        cmp [es:di], ax
        jne .changed
        cmp [es:di + 2], dx
        jne .changed
        mov cl, [numio]
        cmp cl, [setnumio]
        jne .changed
        mov cl, [oldnumio]
        mov [numio], cl
        call files_open
        jnc .cnext
        mov dx, m_filesopen
        jmp fail_drive
.changed:
        mov dx, m_changed
        jmp fail_drive
.cnext: dec byte [ord]
        jmp .check

.flush: mov ax, [rseg]                  ; its memory block: AH=49h frees
        dec ax                          ; it at the end, when nothing can
        mov es, ax                      ; be undone
        mov al, [es:0]
        cmp al, 'M'
        je .mcb
        cmp al, 'Z'
        jne .badmcb
.mcb:   mov ax, [rseg]
        cmp [es:1], ax                  ; its own
        je .reset
.badmcb:
        mov dx, m_badmcb
        jmp fail
.reset: mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0
        je .drop
        mov dx, m_crit
        jmp fail
.drop:  mov bx, slots                   ; eject each, and close its image:
.dslot: mov es, [rseg]                  ; if one will not close, it stays
        cmp byte [es:bx + S.order], 0   ; in, and UNLOAD stops (any drive
        je .dnext                       ; before it stays empty)
        push bx
        cli
        mov byte [es:bx + S.mounted], 0
        mov byte [es:bx + S.changed], 1
        mov ax, 0FFFFh
        xchg ax, [es:bx + S.imghandle]
        sti
        mov di, ax                      ; the handle
        mov bx, ax
        call res_close
        pop bx
        jnc .dnext
        cli                             ; still open: it stays in
        mov [es:bx + S.imghandle], di
        mov byte [es:bx + S.mounted], 1
        sti
        mov al, [es:bx + S.drive]
        mov [drive], al
        mov dx, m_noclose
        jmp fail_drive
.dnext: add bx, S_size
        cmp bx, slots + NSLOT * S_size
        jb .dslot

        mov byte [ord], NSLOT           ; put back, latest attached first
.rest:  mov al, [ord]
        test al, al
        jz .unhook
        mov es, [rseg]
        call slot_by_order
        jc .rnext
        call get_slot                   ; now: a later one changed its link
        cli
        mov si, [drvoff]
        add si, 6                       ; dpb_next_dpb
        mov ax, [dpb + si]              ; what follows ours
        mov dx, [dpb + si + 2]
        mov cx, [olddpb]
        or cx, [olddpb + 2]
        jz .link                        ; ours was added: unlink it
        les bx, [olddpb]                ; ours replaced one: it is back
        mov [es:bx + si], ax
        mov [es:bx + si + 2], dx
        mov di, [drvoff]
        mov byte [es:bx + di + 5], 0FFh ; dpb_first_access
        mov ax, bx
        mov dx, es
.link:  les di, [oldlink]
        mov [es:di], ax
        mov [es:di + 2], dx
        mov al, [drive]
        call cds_of
        mov si, oldcds
        mov cx, [cdssize]
        rep movsb
        les bx, [lol]
        mov al, [oldnumio]
        mov [es:bx + 20h], al
        mov es, [rseg]
        mov bx, [rslot]
        mov byte [es:bx + S.order], 0
        sti
.rnext: dec byte [ord]
        jmp .rest

.unhook:
        push ds
        mov es, [rseg]
        lds dx, [es:old2f]
        mov ax, 252Fh
        int 21h
        pop ds
        mov es, [rseg]                  ; its PSP and memory
        mov ah, 49h
        int 21h
        sbb al, al                      ; FFh: not freed
        push ax
        mov si, m_unloaded
        call puts
        pop ax
        mov [ord], al
        cmp byte [criterr], 0           ; DOS's drives are back either way,
        je .freed                       ; so these are reported, as
        mov si, m_prefix                ; failures, after the fact
        call puts
        mov si, m_critclose
        call puts
        mov si, m_nl
        call puts
.freed: mov dx, m_nofree
        cmp byte [ord], 0
        jne .nofree
        mov al, [criterr]
        add al, al                      ; status 2 after a disk error
        jmp exit
.nofree:
        jmp fail

; slot_by_order: the slot of resident copy ES attached AL-th: CF clear
; and BX = it, or CF
slot_by_order:
        mov bx, slots
        mov cx, NSLOT
.l:     cmp [es:bx + S.order], al
        je .f
        add bx, S_size
        loop .l
        stc
        ret
.f:     clc
        ret

; get_slot: copy slot BX of the resident copy (rseg) into stg; rslot = BX
get_slot:
        mov [rslot], bx
        push ds
        push es
        mov si, bx
        push cs
        pop es
        mov di, stg
        mov ds, [cs:rseg]
        mov cx, S_size
        rep movsb
        pop es
        pop ds
        ret

; cds_of: AL = drive -> ES:DI = its CDS entry
cds_of: les di, [lol]
        les di, [es:di + 16h]
        xor ah, ah
        mul word [cdssize]
        add di, ax
        ret

; fail_drive: "vfd: MESSAGE X:", status 2 (X: = drive)
fail_drive:
        mov si, m_prefix
        call puts
        mov si, dx
        call puts
        mov al, ' '
        mov [drvbuf], al
        mov byte [drvbuf + 1], 0
        mov si, drvbuf
        call puts
        mov al, [drive]
        call putdrive
        mov si, m_nl
        call puts
        mov al, 2
        jmp exit

; ----------------------------------------------------------------------
; helpers

; parse_args: the command tail as argc / argv[], upper case
parse_args:
        mov si, 81h
        mov cl, [80h]
        xor ch, ch
        mov di, argbuf
        mov word [argc], 0
        xor bx, bx                      ; 1 while in a word
.ch:    jcxz .end
        lodsb
        dec cx
        cmp al, 0Dh
        je .end
        cmp al, ' '
        je .sep
        cmp al, 9
        je .sep
        cmp al, 'a'
        jb .keep
        cmp al, 'z'
        ja .keep
        sub al, 20h
.keep:  test bx, bx
        jnz .store
        mov dx, [argc]
        cmp dx, 4
        jae .store                      ; extra words join the last
        shl dx, 1
        mov bx, dx
        mov [argv + bx], di
        inc word [argc]
        mov bx, 1
.store: stosb
        jmp .ch
.sep:   test bx, bx
        jz .ch
        xor al, al
        stosb
        xor bx, bx
        jmp .ch
.end:   xor al, al
        stosb
        ret

; streq: ZF if the strings at SI and DI are equal
streq:  push si
        push di
.l:     mov al, [si]
        cmp al, [di]
        jne .r
        inc si
        inc di
        test al, al
        jnz .l
.r:     pop di
        pop si
        ret

; puts: write the string at SI to standard output
puts:   push ax
        push bx
        push cx
        push dx
        mov dx, si
.len:   lodsb
        test al, al
        jnz .len
        mov cx, si
        sub cx, dx
        dec cx
        mov bx, 1
        mov ah, 40h
        int 21h
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; putdec: AX in decimal
putdec: push bx
        push cx
        push dx
        push si
        mov si, numbuf + 6
        mov byte [si], 0
        mov bx, 10
.d:     xor dx, dx
        div bx
        add dl, '0'
        dec si
        mov [si], dl
        test ax, ax
        jnz .d
        call puts
        pop si
        pop dx
        pop cx
        pop bx
        ret

; putdrive: AL = drive index, as "A:"
putdrive:
        add al, 'A'
        mov [drvbuf], al
        mov byte [drvbuf + 1], ':'
        mov byte [drvbuf + 2], 0
        mov si, drvbuf
        jmp puts

; ----------------------------------------------------------------------
; data

; standard BPBs: bytes/sector, sectors/cluster, reserved, FATs, root
; entries, total sectors, media, FAT sectors, sectors/track, heads,
; hidden (dword), big total (dword)
%macro fmt 9
        dw 512
        db %1
        dw 1
        db 2
        dw %2, %3
        db %4
        dw %5, %6, %7
        dd 0, 0
%endmacro
formats:
        fmt 1,  64,  320, 0FEh, 1,  8, 1, 0, 0  ; 160K
        fmt 1,  64,  360, 0FCh, 2,  9, 1, 0, 0  ; 180K
        fmt 2, 112,  640, 0FFh, 1,  8, 2, 0, 0  ; 320K
        fmt 2, 112,  720, 0FDh, 2,  9, 2, 0, 0  ; 360K
        fmt 2, 112, 1440, 0F9h, 3,  9, 2, 0, 0  ; 720K
        fmt 1, 224, 2400, 0F9h, 7, 15, 2, 0, 0  ; 1.2M
        fmt 1, 224, 2880, 0F0h, 9, 18, 2, 0, 0  ; 1.44M
        fmt 2, 240, 5760, 0F0h, 9, 36, 2, 0, 0  ; 2.88M
        times 25 db 0

s_help:    db '--HELP', 0
s_h:       db '-H', 0
s_q:       db '-?', 0
s_sq:      db '/?', 0
s_version: db '--VERSION', 0
s_mount:   db 'MOUNT', 0
s_eject:   db 'EJECT', 0
s_statusw: db 'STATUS', 0
s_unload:  db 'UNLOAD', 0
s_replace: db '--REPLACE', 0

m_usage:
        db 'Usage: VFD MOUNT d: image [--replace]', 13, 10
        db '       VFD EJECT d:', 13, 10
        db '       VFD STATUS', 13, 10
        db '       VFD UNLOAD', 13, 10
        db 'Put a raw floppy image file in virtual drive d:, read-only;', 13, 10
        db 'two drives at most.  SHARE must be loaded: the image stays', 13, 10
        db 'open, and protected, until it is ejected or replaced.', 13, 10
        db 13, 10
        db '      --replace  let d: be a real floppy drive, until UNLOAD', 13, 10
        db '  -h, --help     display this help and exit', 13, 10
        db '      --version  output version information and exit', 13, 10, 0
m_version: db 'vfd (vfd16) ', VERSION, 13, 10, 0
m_prefix:  db 'vfd: ', 0
m_q1:      db " '", 0
m_q2:      db "'", 13, 10, 0
m_nl:      db 13, 10, 0
m_try:     db "Try 'vfd --help' for more information.", 13, 10, 0
m_badcmd:  db 'unrecognized command', 0
m_operands: db 'wrong number of operands for', 0
m_baddrive: db 'not a drive', 0
m_olddos:  db 'needs DOS 3.10 or later', 0
m_noopen:  db 'cannot open', 0
m_nosft:   db 'cannot find the open file in DOS', 0
m_notlocal: db 'the image must be on a local disk', 0
m_selfhost: db 'the image cannot be on the drive it is put in', 0
m_onvfd:   db 'the image cannot be on a VFD drive', 0
m_secsize: db 'the image must be on a disk of 512-byte sectors', 0
m_badsize: db 'not a floppy image of a standard size', 0
m_badbpb:  db 'its boot sector', 39, 's BPB is damaged or does not match its size', 0
m_nobpb:   db 'no BPB in its boot sector, and not a DOS 1 disk', 0
m_fragmented: db 'too fragmented (more than 64 pieces); copy it to defragment', 0
m_badchain: db 'its clusters in the FAT do not match its size', 0
m_fatcopies: db 'the copies of the FAT disagree on the disk holding', 0
m_readfat: db 'cannot read the FAT of the disk holding', 0
m_readimg: db 'cannot read', 0
m_differ:  db 'reading its sectors directly does not give the file', 0
m_twodrives: db 'VFD serves two drives at most', 0
m_badopt:  db 'unrecognized option', 0
m_filesopen: db 'files are open on', 0
m_filesopen2: db 'files are open on the drive', 0
m_curdrv:  db 'the current drive is', 0
m_changed: db 'DOS', 39, 's drives were changed after VFD attached', 0
m_hooked:  db 'another program hooked INT 2Fh after VFD: unload it first', 0
m_notinst1: db 'VFD is not installed', 0
m_unloaded: db 'VFD unloaded', 13, 10, 0
m_nofree:  db 'but DOS did not free its memory: it is lost until DOS restarts', 0
m_critclose: db 'but a disk error was ignored closing an image', 0
m_badmcb:  db 'VFD', 39, 's memory block is damaged: nothing was changed', 0
m_noshare: db 'file sharing is not enforced: load SHARE first', 0
m_noprobe: db 'cannot check that file sharing is enforced', 0
m_crit:    db 'a disk error was ignored; nothing was changed', 0
m_critold: db 'a disk error was ignored releasing the old image', 0
m_closeold: db 'the old image could not be closed: it stays open until DOS restarts', 0
m_noclose: db 'cannot close the image, so it stays in', 0
m_lastdrive: db 'drive letter beyond LASTDRIVE', 0
m_nochain: db 'cannot find the end of DOS', 39, 's chain of drives', 0
m_inuse:   db 'drive is in use by DOS (only a floppy drive can be replaced, with --replace)', 0
m_notours: db 'not a VFD drive', 0
m_notinst: db 'VFD is not installed', 13, 10, 0
m_empty:   db ' is empty', 13, 10, 0
m_ejected: db ' ejected', 13, 10, 0
m_is:      db ' is ', 0
m_comma:   db ', ', 0
m_secsin:  db ' sectors in ', 0
m_extson:  db ' extents on ', 0
m_ro:      db ', read-only', 13, 10, 0
m_resident: db 'VFD installed, resident ', 0
m_bytes:   db ' bytes', 13, 10, 0

        section .bss
bss_start:
dosmaj:   resb 1
criterr:  resb 1
dosmin:   resb 1
cdssize:  resw 1
drvoff:   resw 1
argc:     resw 1
argv:     resw 4
handle:   resw 1
firclus:  resw 1
fsize:    resd 1
cds:      resd 1
cdsdpb:   resd 1
stdbpb:   resw 1
lol:      resd 1
isreplace: resb 1
replace:  resb 1
sfsize:   resw 1
rseg:     resw 1
rslot:    resw 1
tdpb:     resd 1
curdrv:   resb 1
numio:    resb 1
ord:      resb 1
          resb 1
spc:      resw 1
shift:    resb 1
          resb 1
firstfat: resw 1
firstsec: resw 1
maxclus:  resw 1
need:     resw 1
clus:     resw 1
fatcache: resw 1
fatcache2: resw 1
fnclus:   resw 1
fnoff:    resw 1
fnsec:    resw 1
fnval:    resw 1
fatsecs:  resw 1
nfats:    resb 1
          resb 1
vsec:     resw 1
vcount:   resw 1
numbuf:   resb 8
drvbuf:   resb 3
argbuf:   resb 130
bootbuf:  resb 1024                ; boot sector and first FAT sector
fatbuf:   resb 1024                ; the first FAT
fatbuf2:  resb 1024                ; the others
seen:     resb 8192                ; a bit for each cluster in the chain
bufa:     resb 4096
bufb:     resb 4096
bss_end:
