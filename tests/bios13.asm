; bios13.asm - BIOS13.COM: read A: around DOS, for the tracer's test
;
; A test helper, never part of VFD.  Reads drive 0's first sector with
; INT 13h AH=02h directly, then A:'s sector 0 with INT 25h, as an
; installer that bypasses DOS might, and prints "int13 ok" or
; "int13 error NN" (the BIOS status, hex) and "int25 ok" or "int25
; error NN".
;
; Build: nasm -f bin -o bios13.com bios13.asm

        cpu 8086
        org 100h

        mov di, 3
.try:   mov ax, 0201h                   ; read 1 sector
        mov cx, 0001h                   ; cylinder 0, sector 1
        xor dx, dx                      ; head 0, drive 0
        push ds
        pop es
        mov bx, buf
        int 13h
        jnc .ok13
        push ax
        xor ax, ax
        int 13h                         ; reset, try again
        pop ax
        dec di
        jnz .try
        mov dx, s_13e
        call err
        jmp .t25
.ok13:  mov dx, s_13ok
        mov ah, 9
        int 21h
.t25:   mov al, 0                       ; A:
        mov cx, 1
        xor dx, dx
        mov bx, buf
        int 25h
        pop dx                          ; INT 25h leaves the flags
        jnc .ok25
        mov dx, s_25e
        call err
        jmp .end
.ok25:  mov dx, s_25ok
        mov ah, 9
        int 21h
.end:   mov ax, 4C00h
        int 21h

; err: message DX, then AH as two hex digits
err:    push ax
        mov ah, 9
        int 21h
        pop ax
        mov al, ah
        mov cl, 4
        shr al, cl
        call nib
        mov al, ah
        call nib
        mov dx, s_nl
        mov ah, 9
        int 21h
        ret
nib:    push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 7
.p:     mov dl, al
        mov ah, 2
        int 21h
        pop ax
        ret

s_13ok: db 'int13 ok', 13, 10, '$'
s_13e:  db 'int13 error $'
s_25ok: db 'int25 ok', 13, 10, '$'
s_25e:  db 'int25 error $'
s_nl:   db 13, 10, '$'
buf:
