; fault.asm - FAULT.COM: make DOS misbehave, for VFD's tests
;
; A test helper, never part of VFD.  "FAULT n" sets the faults below,
; the sum of those wanted (0: none), and prints "fault n".  The first
; run stays resident, hooking INT 21h, INT 2Fh and INT 13h; later runs
; change the resident copy's faults (found through INT 2Fh AX=D700h).
; Loaded before VFD, it sits below VFD's hooks and sees what VFD passes
; on; loaded after, above them.
;
;     1  SHARE's installation check (INT 2Fh AX=1000h) answers "installed"
;     2  an open for reading, denying all (INT 21h AX=3D10h), is refused
;        with "access denied" (5) without DOS seeing it, so DOS's
;        extended error is not a sharing violation
;     4  a read of 4096 bytes (INT 21h AH=3Fh, CX=4096), as VFD's MOUNT
;        makes, first raises a critical error (read fault) that may only
;        be ignored, then is done as usual, so its data look good
;     8  the same, but the critical error may be failed: if it is, the
;        read fails with error 53h
;    16  once: a close (INT 21h AH=3Eh, not of handle FFFFh) made while another PSP is set
;        with AH=50h (as VFD closes the resident copy's image handles)
;        fails with "invalid handle" (6) without DOS seeing it: the file
;        stays open.  AH=50h calls are taken to come in pairs, set and
;        back.
;    32  once: such a close first raises a critical error that may only
;        be ignored, then is done as usual
;    64  once: freeing a program's own PSP block (INT 21h AH=49h, ES = a
;        block whose owner is itself, as VFD's UNLOAD frees the resident
;        copy) fails with "memory control blocks destroyed" (7) without
;        DOS seeing it
;   128  every close as in 16 fails, until FAULT is run again without it
;   256  SHARE's installation check answers "not installed" (AL=0)
;   512  an INT 13h call AH=08h for drive 80h (get parameters) makes an
;        INT 21h AH=0Bh call from inside it, before the BIOS has it: a
;        DOS call while a BIOS disk call is in progress
;  1024  an open for reading, denying all (AX=3D10h), is made denying
;        none (3D40h): as if sharing were not enforced
;  2048  once: after an open (AH=3Dh) made while another PSP is set (as
;        VFD's MOUNT opens the resident copy's handle), the next disk
;        reset (AH=0Dh) first raises a critical error that may only be
;        ignored, then is done as usual
;  4096  the DOS version (INT 21h AH=30h) is 5.00 (BH FFh): a version VFD
;        has not been tested on
;  8192  setting a file's date and time (INT 21h AX=5701h) fails with
;        "access denied" (5) without DOS seeing it, until FAULT is run
;        again without it
; 16384  an open (AH=3Dh) made while another PSP is set (as VFD's safe
;        point opens an image for the resident copy) first reads 100
;        bytes of the file through DOS, from offset 1024, as an
;        on-access virus scanner does: DOS keeps that sector in one of
;        its buffers
; 32768  a drive's DPB (INT 21h AH=32h) comes back as a copy (the
;        first 33 bytes), its bytes per sector 1024: a sector size VFD
;        and VFDBENCH do not serve; DOS's own DPB is untouched
;
; Always: the flags each INT 21h AH=0Bh call arrives with are recorded,
; and counted; INT 2Fh AX=D701h returns them in BX, the count in CX.
;
; Build: nasm -f bin -o fault.com fault.asm

        cpu 8086
        org 100h

        jmp main

old21:  dd 0
old2f:  dd 0
old13:  dd 0
mode:   dw 0
inpsp:  db 0                            ; 1: between AH=50h calls
armed:  db 0                            ; 2048: an open was seen
scan:   db 0                            ; 16384: scanning now
sbuf:   times 100 db 0
fdpb:   times 33 db 0                   ; 32768: the DPB handed back
lastfl: dw 0                            ; flags of the last AH=0Bh call
count0b: dw 0
devh:   dw -1, -1, 0, 0, 0              ; a block device, for BP:SI
        db 1, 'FAULT  '

int2f:  cmp ax, 0D700h
        jne .rec
        mov al, 0FFh
        mov bx, 'FA'
        push cs
        pop es
        iret
.rec:   cmp ax, 0D701h
        jne .share
        mov bx, [cs:lastfl]
        mov cx, [cs:count0b]
        iret
.share: cmp ax, 1000h
        jne .chain
        test word [cs:mode], 256
        jz .inst
        mov al, 0
        iret
.inst:  test word [cs:mode], 1
        jz .chain
        mov al, 0FFh
        iret
.chain: jmp far [cs:old2f]

int13:  cmp ah, 08h
        jne .chain
        cmp dl, 80h
        jne .chain
        test word [cs:mode], 512
        jz .chain
        push ax
        mov ah, 0Bh
        int 21h
        pop ax
.chain: jmp far [cs:old13]

int21:  pushf                           ; the flags as they came
        cmp ah, 0Bh
        jne .nrec
        push ax
        push bp
        mov bp, sp
        mov ax, [bp + 4]
        mov [cs:lastfl], ax
        inc word [cs:count0b]
        pop bp
        pop ax
        popf
        jmp .chain
.nrec:  popf
        cmp ah, 32h                     ; 32768: the DPB, 1024-byte sectors
        jne .date
        test word [cs:mode], 32768
        jz .date
        pushf
        call far [cs:old21]
        cmp al, 0FFh
        jne .copy
        iret
.copy:  push cx
        push si
        push di
        push es
        push cs
        pop es
        mov si, bx
        mov di, fdpb
        mov cx, 33
        cld
        rep movsb
        pop es
        pop di
        pop si
        pop cx
        push cs
        pop ds
        mov bx, fdpb
        mov word [bx + 2], 1024
        iret
.date:  cmp ax, 5701h                   ; 8192: no date and time set
        jne .ver
        test word [cs:mode], 8192
        jz .ver
        mov ax, 5
        jmp .cf
.ver:   cmp ah, 30h                     ; 4096: DOS 5.00 (MS-DOS's OEM)
        jne .psp
        test word [cs:mode], 4096
        jz .psp
        mov ax, 0005h
        mov bx, 0FF00h
        xor cx, cx
        iret
.psp:   cmp ah, 50h
        jne .close
        xor byte [cs:inpsp], 1
        jmp .chain
.close: cmp ah, 3Dh                     ; 2048: arm at an open in a pair
        jne .cl
        cmp byte [cs:inpsp], 0
        je .open
        call scanit
        test word [cs:mode], 2048
        jz .open
        mov byte [cs:armed], 1
        jmp .open
.cl:    cmp ah, 3Eh
        jne .reset
        cmp byte [cs:inpsp], 0
        je .chain
        cmp bx, 0FFFFh                  ; (no file: VFD's known error)
        je .chain
        test word [cs:mode], 128
        jnz .cfail
        test word [cs:mode], 16
        jz .ccrit
        and word [cs:mode], ~16
.cfail: mov ax, 6
        jmp .cf
.ccrit: test word [cs:mode], 32
        jz .chain
        and word [cs:mode], ~32
        push ax
        mov ah, 26h                     ; ignore only
        call crit
        pop ax
        jmp .chain
.reset: cmp ah, 0Dh
        jne .free
        cmp byte [cs:armed], 0
        je .chain
        mov byte [cs:armed], 0
        and word [cs:mode], ~2048
        push ax
        mov ah, 26h                     ; ignore only
        call crit
        pop ax
        jmp .chain
.free:  cmp ah, 49h
        jne .open
        test word [cs:mode], 64
        jz .chain
        push ax
        push ds
        mov ax, es
        dec ax
        mov ds, ax
        mov ax, es
        cmp [1], ax                     ; the block's owner: itself
        pop ds
        pop ax
        jne .chain
        and word [cs:mode], ~64
        mov ax, 7
        jmp .cf
.open:  cmp ax, 3D10h
        jne .read
        test word [cs:mode], 1024
        jz .o2
        mov al, 40h                     ; deny none: SHARE lets it by
        jmp .chain
.o2:    test word [cs:mode], 2
        jz .chain
        mov ax, 5
        jmp .cf
.read:  cmp ah, 3Fh
        jne .chain
        cmp cx, 4096
        jne .chain
        test word [cs:mode], 0Ch
        jz .chain
        push ax
        mov ah, 26h                     ; read, data area, ignore allowed
        test word [cs:mode], 8
        jz .ah
        or ah, 08h                      ; fail allowed
.ah:    call crit
        cmp al, 3
        pop ax
        jne .chain
        mov ax, 53h                     ; failed through INT 24h
.cf:    push bp
        mov bp, sp
        or byte [bp + 6], 1             ; CF in the caller's flags
        pop bp
        iret
.chain: jmp far [cs:old21]

; scanit: for 16384, the file DS:DX opened, 100 bytes read from 1024,
; closed
; (any error ignored); all registers kept
scanit: test word [cs:mode], 16384
        jz .r
        cmp byte [cs:scan], 0
        jne .r
        mov byte [cs:scan], 1
        push ax
        push bx
        push cx
        push dx
        push ds
        mov ax, 3D40h                   ; deny none: a sharing conflict
        int 21h                         ; (VFD's own second open, its
                                        ; check) is an error, not INT 24h
        jc .done
        mov bx, ax
        mov ax, 4200h                   ; from offset 1024: a sector
        xor cx, cx                      ; VFD's checks do not read
        mov dx, 1024                    ; through DOS (they read each
        int 21h                         ; extent's first)
        push cs
        pop ds
        mov dx, sbuf
        mov cx, 100
        mov ah, 3Fh
        int 21h
        mov ah, 3Eh
        int 21h
.done:  pop ds
        pop dx
        pop cx
        pop bx
        pop ax
        mov byte [cs:scan], 0
.r:     ret

; crit: raise a critical error, a read fault on drive C:, AH = its
; flags; AL = the answer
crit:   push bx
        push cx
        push dx
        push si
        push di
        push bp
        push ds
        push es
        mov al, 2                       ; drive C:
        mov di, 0Bh                     ; read fault
        mov bp, cs
        mov si, devh
        int 24h
        pop es
        pop ds
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        ret

resident_end:

main:   mov si, 81h                     ; n
        xor bx, bx
.sk:    lodsb
        cmp al, ' '
        je .sk
.dig:   sub al, '0'
        cmp al, 9
        ja .got
        xor ah, ah
        push ax
        mov ax, 10
        mul bx
        pop bx
        add bx, ax
        lodsb
        jmp .dig
.got:   mov [num], bx
        mov dx, s_fault
        mov ah, 9
        int 21h
        mov ax, [num]
        call putnum
        mov ax, 0D700h
        xor bx, bx
        int 2Fh
        cmp al, 0FFh
        jne .inst
        cmp bx, 'FA'
        jne .inst
        mov ax, [num]
        mov [es:mode], ax
        mov byte [es:inpsp], 0
        mov byte [es:armed], 0
        mov ax, 4C00h
        int 21h
.inst:  mov ax, [num]
        mov [mode], ax
        mov ax, 3521h
        int 21h
        mov [old21], bx
        mov [old21 + 2], es
        mov ax, 352Fh
        int 21h
        mov [old2f], bx
        mov [old2f + 2], es
        mov ax, 3513h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov dx, int21
        mov ax, 2521h
        int 21h
        mov dx, int2f
        mov ax, 252Fh
        int 21h
        mov dx, int13
        mov ax, 2513h
        int 21h
        mov ax, 3100h
        mov dx, (resident_end - $$ + 100h + 15) >> 4
        int 21h

; putnum: AX in decimal, then the line's end
putnum: xor cx, cx
        mov bx, 10
.d:     xor dx, dx
        div bx
        push dx
        inc cx
        test ax, ax
        jnz .d
.o:     pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        loop .o
        mov dx, s_nl
        mov ah, 9
        int 21h
        ret

num:    dw 0
s_fault: db 'fault $'
s_nl:   db 13, 10, '$'
