; midswap.asm - MIDSWAP.COM: ask VFD for another disk in the middle of a read
;
; A test helper, never part of VFD.  "MIDSWAP d: n image file" reads
; sectors 0 to n-1 (n at most 96) of VFD drive d: with one INT 25h call.
; During it, at the first INT 13h call (VFD reading the host disk for
; that request), it asks VFD to insert image (INT 2Fh AH=D6h AL=1, as
; M5's chooser will, from an interrupt).  VFD must finish the request
; from the disk it started on, and change disks only afterwards.  The
; sectors read are written to file, for the host to compare with the
; old image.  Prints "asked N" (VFD's answer, 0 = recorded) and "read
; N", and exits 0; or "error CODE" and exits 2.
;
; Build: nasm -f bin -o midswap.com midswap.asm

        cpu 8086
        org 100h

        jmp main

old13:  dd 0
armed:  db 0
answer: db 0FFh
drive:  db 0
path:   times 128 db 0

int13:  cmp byte [cs:armed], 0
        je .chain
        mov byte [cs:armed], 0
        push ax
        push bx
        push si
        push ds
        push cs
        pop ds
        mov bl, [drive]
        mov si, path
        mov ax, 0D601h
        int 2Fh
        mov [answer], al
        pop ds
        pop si
        pop bx
        pop ax
.chain: jmp far [cs:old13]

main:   mov si, 81h
        call skip
        lodsb
        or al, 20h
        sub al, 'a'
        mov [drive], al
        inc si                          ; the ':'
        call skip
        xor bx, bx                      ; n, in decimal
.num:   lodsb
        sub al, '0'
        cmp al, 9
        ja .numend
        xor ah, ah
        push ax
        mov ax, 10
        mul bx
        pop bx
        add bx, ax
        jmp .num
.numend:
        mov [count], bx
        call skip
        mov di, path                    ; the image
.p:     lodsb
        cmp al, ' '
        jbe .pend
        stosb
        jmp .p
.pend:  mov byte [di], 0
        call skip
        mov [outname], si
.o:     lodsb
        cmp al, ' '
        ja .o
        mov byte [si - 1], 0

        mov ax, 3513h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov dx, int13
        mov ax, 2513h
        int 21h
        mov byte [armed], 1
        mov al, [drive]                 ; one read, of n sectors
        mov cx, [count]
        xor dx, dx
        mov bx, buf
        int 25h
        pop dx                          ; INT 25h leaves the flags
        mov byte [armed], 0
        mov [err], ax
        sbb al, al
        mov [failed], al
        push ds
        lds dx, [old13]
        mov ax, 2513h
        int 21h
        pop ds

        mov dx, s_asked
        mov ah, 9
        int 21h
        mov al, [answer]
        xor ah, ah
        call putnum
        cmp byte [failed], 0
        je .ok
        mov dx, s_error
        mov ah, 9
        int 21h
        mov ax, [err]
        call putnum
        mov ax, 4C02h
        int 21h
.ok:    mov dx, [outname]
        xor cx, cx
        mov ah, 3Ch
        int 21h
        jc .werr
        mov bx, ax
        mov cx, [count]
        xchg ch, cl
        shl cx, 1                       ; bytes = n * 512
        mov dx, buf
        mov ah, 40h
        int 21h
        jc .werr
        mov ah, 3Eh
        int 21h
        mov dx, s_read
        mov ah, 9
        int 21h
        mov ax, [count]
        call putnum
        mov ax, 4C00h
        int 21h
.werr:  mov dx, s_werr
        mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h

skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret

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

count:  dw 0
err:    dw 0
failed: db 0
outname: dw 0
s_asked: db 'asked $'
s_error: db 'error $'
s_read: db 'read $'
s_werr: db 'cannot write the file', 13, 10, '$'
s_nl:   db 13, 10, '$'
buf:
