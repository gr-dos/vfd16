; wfail.asm - WFAIL.COM: a file written to a VFD drive while the host
; disk's writes fail
;
; A test helper, never part of VFD.  "WFAIL d:\file" writes DOS's
; buffers out (INT 21h AH=0Dh), then hooks INT 13h so that every write
; (AH=03h) to the first hard disk (DL=80h) fails with "sector not
; found" (AH=04h) without reaching the BIOS, as a failing disk would.
; Then it creates d:\file, writes 4096 bytes to it and closes it, with
; critical errors answered Fail and recorded; unhooks INT 13h; and says
; what happened:
;
;   create N, write N, close N    0, or the DOS error each step got
;   critical D CODE              the first critical error: its drive (A
;                                = 0) and error code (DI), or "none"
;   failed N                     the host writes failed meanwhile
;
; It ends with a disk reset, so that DOS writes what it still holds.
;
; Build: nasm -f bin -o wfail.com wfail.asm

        cpu 8086
        org 100h

        cld
        mov si, 81h
.sk:    lodsb
        cmp al, ' '
        je .sk
        lea dx, [si - 1]
.w:     lodsb
        cmp al, ' '
        ja .w
        mov byte [si - 1], 0
        mov [name], dx
        mov dx, int24
        mov ax, 2524h
        int 21h
        mov ah, 0Dh
        int 21h
        mov ax, 3513h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov dx, int13
        mov ax, 2513h
        int 21h

        mov dx, [name]
        xor cx, cx
        mov ah, 3Ch
        int 21h
        jc .cerr
        mov [fh], ax
        mov bx, ax
        mov dx, buf
        mov cx, 4096
        mov ah, 40h
        int 21h
        jc .werr
        cmp ax, cx
        je .close
        mov ax, 0FFh                    ; short
.werr:  mov [ewrite], al
.close: mov bx, [fh]
        mov ah, 3Eh
        int 21h
        jnc .unhook
        mov [eclose], al
        jmp .unhook
.cerr:  mov [ecreate], al
.unhook:
        push ds
        lds dx, [old13]
        mov ax, 2513h
        int 21h
        pop ds
        mov si, s_create
        mov al, [ecreate]
        call say
        mov si, s_write
        mov al, [ewrite]
        call say
        mov si, s_close
        mov al, [eclose]
        call say
        mov dx, s_crit
        call puts
        cmp byte [crit], 0
        jne .c
        mov dx, s_none
        call puts
        jmp .f
.c:     mov al, [cdrv]
        call hex2
        mov dl, ' '
        mov ah, 2
        int 21h
        mov al, [ccode]
        call hex2
        mov dx, s_nl
        call puts
.f:     mov dx, s_failed
        call puts
        mov al, [failed]
        call hex2
        mov dx, s_nl
        call puts
        mov ah, 0Dh
        int 21h
        mov ax, 4C00h
        int 21h

say:    mov dx, si
        push ax
        call puts
        pop ax
        call hex2
        mov dx, s_nl
        jmp puts

int13:  cmp ah, 03h
        jne .chain
        cmp dl, 80h
        jne .chain
        inc byte [cs:failed]
        mov ah, 04h
        stc
        retf 2
.chain: jmp far [cs:old13]

int24:  cmp byte [cs:crit], 0
        jne .f
        mov byte [cs:crit], 1
        mov [cs:cdrv], al
        mov ax, di
        mov [cs:ccode], al
.f:     mov al, 3
        iret

puts:   mov ah, 9
        int 21h
        ret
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

name:   dw 0
old13:  dd 0
fh:     dw 0
ecreate: db 0
ewrite: db 0
eclose: db 0
crit:   db 0
cdrv:   db 0
ccode:  db 0
failed: db 0
s_create: db 'create $'
s_write: db 'write $'
s_close: db 'close $'
s_crit: db 'critical $'
s_none: db 'none', 13, 10, '$'
s_failed: db 'failed $'
s_nl:   db 13, 10, '$'
buf:    times 4096 db 'W'
