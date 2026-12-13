; wbcache.asm - WBCACHE.COM: a write-back disk cache at INT 13h
;
; A test helper, never part of VFD.  It stands for a disk cache that
; hooks INT 13h and delays writes (design.md, D11 S3): every sector the
; first hard disk (DL=80h) is asked to write (AH=03h) is kept in memory
; and not written; reads (AH=02h) are served from what it keeps, else
; from the BIOS, a sector at a time.  When it is full, everything kept
; is written to the disk and dropped.  Anything else goes to the BIOS.
; So a program that reads or writes the disk below INT 13h would see
; stale sectors; one that goes through INT 13h (as IO.SYS does, for DOS
; and for VFD) sees one coherent disk.
;
;   WBCACHE          stays resident (load it before VFD, so that VFD's
;                    INT 13h hook is above it); says "cache on"
;   WBCACHE FLUSH    has DOS write its buffers (INT 21h AH=0Dh), then
;                    writes everything kept to the disk; says
;                    "flushed N, writes W, hits H": the sectors written
;                    now, and since it was loaded the sectors it was
;                    asked to write and the reads it served (hex)
;
; The resident copy answers INT 13h AH=0F0h, DL=7Fh (flush): AX = 0CAC0h,
; BX = sectors written, CX = writes kept, DX = hits.  48 sectors.
;
; Build: nasm -f bin -o wbcache.com wbcache.asm

        cpu 8086
        org 100h

NENT    equ 48

        jmp main

old13:  dd 0
spt:    db 0                            ; the disk's sectors a track
heads:  db 0
nwrite: dw 0
nhit:   dw 0
nflush: dw 0
ucnt:   db 0                            ; sectors left in this call
ubx:    dw 0                            ; the caller's buffer, now
ues:    dw 0
ucx:    dw 0                            ; this sector's CX, DH
udh:    db 0
done:   db 0
; each entry: in use (1), CX (2), DH (1), then 512 bytes
ent:    times NENT * 516 db 0
tbuf:   times 512 db 0

int13:  cmp dl, 80h
        jne .other
        cmp ah, 02h
        je rw
        cmp ah, 03h
        je rw
        jmp far [cs:old13]
.other: cmp ah, 0F0h
        jne .chain
        cmp dl, 7Fh
        jne .chain
        push ds
        push cs
        pop ds
        call flush
        mov bx, [nflush]
        mov cx, [nwrite]
        mov dx, [nhit]
        pop ds
        mov ax, 0CAC0h
        iret
.chain: jmp far [cs:old13]

; AH=02h, 03h on drive 80h: sector by sector
rw:     push bx
        push cx
        push dx
        push si
        push di
        push ds
        push es
        push bp
        push cs
        pop ds
        cld
        mov [ucnt], al
        mov [ues], es
        mov byte [done], 0
        mov [ubx], bx
        mov [ucx], cx
        mov [udh], dh
        mov bp, ax                      ; BP high: the function
.sec:   cmp byte [ucnt], 0
        je .ok
        call find                       ; SI = the entry, or 0
        mov ax, bp
        cmp ah, 03h
        je .write
        test si, si                     ; read: kept?
        jz .bios
        inc word [nhit]
        add si, 4
        mov di, [ubx]
        mov cx, 256
        rep movsw                       ; to ES:DI
        jmp .next
.bios:  push es                         ; not kept: from the disk
        push cs
        pop es
        mov bx, tbuf
        mov cx, [ucx]
        mov dh, [udh]
        mov dl, 80h
        mov ax, 0201h
        pushf
        call far [old13]
        pop es
        jc .err
        mov si, tbuf
        mov di, [ubx]
        mov cx, 256
        rep movsw
        jmp .next
.write: inc word [nwrite]
        test si, si
        jnz .put
        call alloc                      ; SI = a free entry (flushing
        jc .err                         ; them all if none)
        mov byte [si], 1
        mov ax, [ucx]
        mov [si + 1], ax
        mov al, [udh]
        mov [si + 3], al
.put:   lea di, [si + 4]                ; from the caller's ES:BX
        mov si, [ubx]
        push ds
        push es
        push ds
        pop es
        pop ds
        mov cx, 256
        rep movsw
        pop ds
.next:  mov es, [ues]
        inc byte [done]
        add word [ubx], 512
        dec byte [ucnt]
        call nextchs
        jmp .sec
.ok:    mov al, [done]
        xor ah, ah
        clc
        jmp .ret
.err:   mov al, [done]
        stc
.ret:   pop bp
        pop es
        pop ds
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        retf 2

; find: SI = the entry kept for ucx/udh, or 0
find:   mov si, ent
        mov cx, NENT
.l:     cmp byte [si], 0
        je .n
        mov ax, [ucx]
        cmp [si + 1], ax
        jne .n
        mov al, [udh]
        cmp [si + 3], al
        je .r
.n:     add si, 516
        loop .l
        xor si, si
.r:     ret

; alloc: SI = a free entry; if none, everything is written and dropped
; first.  CF if a write failed.
alloc:  call .free
        jnc .r
        call flush
        jc .r
        call .free
.r:     ret
.free:  mov si, ent
        mov cx, NENT
.l:     cmp byte [si], 0
        je .got
        add si, 516
        loop .l
        stc
        ret
.got:   clc
        ret

; flush: every entry written to the disk and dropped.  CF on an error.
flush:  push es
        push bx
        push cx
        push dx
        push si
        mov si, ent
        mov cx, NENT
.l:     cmp byte [si], 0
        je .n
        push cx
        push cs
        pop es
        lea bx, [si + 4]
        mov cx, [si + 1]
        mov dh, [si + 3]
        mov dl, 80h
        mov ax, 0301h
        pushf
        call far [cs:old13]
        pop cx
        jc .r
        mov byte [si], 0
        inc word [nflush]
.n:     add si, 516
        loop .l
        clc
.r:     pop si
        pop dx
        pop cx
        pop bx
        pop es
        ret

; nextchs: ucx/udh, the next sector
nextchs:
        mov cx, [ucx]
        mov al, cl
        and al, 3Fh
        inc al
        cmp al, [spt]
        jbe .s
        mov al, 1
        mov dh, [udh]
        inc dh
        cmp dh, [heads]
        jb .h
        xor dh, dh
        mov [udh], dh
        mov dl, cl                      ; the cylinder + 1 (CH, CL 6-7)
        and dl, 0C0h
        add ch, 1
        jnc .c
        add dl, 40h
.c:     mov cl, dl
        or cl, al
        mov [ucx], cx
        ret
.h:     mov [udh], dh
.s:     and cl, 0C0h
        or cl, al
        mov [ucx], cx
        ret
resend:

main:   cld
        mov si, 81h
.sk:    lodsb
        cmp al, ' '
        je .sk
        and al, 0DFh
        cmp al, 'F'
        je doflush
        mov ah, 08h                     ; the geometry
        mov dl, 80h
        int 13h
        and cl, 3Fh
        mov [spt], cl
        inc dh
        mov [heads], dh
        mov ax, 3513h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov dx, int13
        mov ax, 2513h
        int 21h
        mov dx, s_on
        mov ah, 9
        int 21h
        mov es, [2Ch]
        mov ah, 49h
        int 21h
        mov dx, (resend - $$ + 100h + 15) >> 4
        mov ax, 3100h
        int 21h

doflush:
        mov ah, 0Dh                     ; DOS's buffers first, to the cache
        int 21h
        mov ah, 0F0h
        mov dl, 7Fh
        int 13h
        cmp ax, 0CAC0h
        je .ok
        mov dx, s_none
        mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h
.ok:    push dx
        push cx
        push bx
        mov dx, s_fl
        mov ah, 9
        int 21h
        pop ax
        call hex4
        mov dx, s_wr
        mov ah, 9
        int 21h
        pop ax
        call hex4
        mov dx, s_hit
        mov ah, 9
        int 21h
        pop ax
        call hex4
        mov dx, s_nl
        mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h

hex4:   push ax
        mov al, ah
        call hex2
        pop ax
hex2:   push ax
        mov cl, 4
        shr al, cl
        call .d
        pop ax
        and al, 0Fh
.d:     add al, '0'
        cmp al, '9'
        jbe .p
        add al, 7
.p:     mov dl, al
        mov ah, 2
        int 21h
        ret

s_on:   db 'cache on', 13, 10, '$'
s_none: db 'wbcache: not loaded', 13, 10, '$'
s_fl:   db 'flushed $'
s_wr:   db ', writes $'
s_hit:  db ', hits $'
s_nl:   db 13, 10, '$'
