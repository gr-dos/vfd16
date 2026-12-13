; wrsecs.asm - WRSECS.COM: write sectors to a drive through INT 26h
;
; A test helper, never part of VFD.  "WRSECS d: first file" writes the
; file's contents (whole sectors, at most 64 of them) to drive d:'s
; sectors from first (decimal) on, with one INT 26h call (DOS absolute
; disk write), as old programs and installers do.  Critical errors are
; answered Fail.  Prints "wrote N" and exits 0, or "error CODE" (AX,
; from INT 26h, or the DOS error reading the file) and exits 2.
;
; Build: nasm -f bin -o wrsecs.com wrsecs.asm

        cpu 8086
        org 100h

        cld
        mov dx, int24
        mov ax, 2524h
        int 21h
        mov si, 81h
        call skip
        lodsb
        and al, 0DFh
        sub al, 'A'
        mov [drv], al
        inc si                          ; ':'
        call skip
        xor bx, bx                      ; first
.num:   lodsb
        sub al, '0'
        cmp al, 9
        ja .numd
        xor ah, ah
        xchg ax, bx
        mov cx, 10
        mul cx
        add bx, ax
        jmp .num
.numd:  mov [first], bx
        call skip
        mov dx, si
.w:     lodsb
        cmp al, ' '
        ja .w
        mov byte [si - 1], 0
        mov ax, 3D00h
        int 21h
        jc .err
        mov bx, ax
        mov dx, buf
        mov cx, 32768
        mov ah, 3Fh
        int 21h
        jc .err
        push ax
        mov ah, 3Eh
        int 21h
        pop ax
        mov cl, 9
        shr ax, cl
        mov [count], ax
        mov al, [drv]
        mov cx, [count]
        mov dx, [first]
        mov bx, buf
        int 26h
        jc .err26
        popf
        mov dx, s_wrote
        mov ah, 9
        int 21h
        mov ax, [count]
        call dec
        mov ax, 4C00h
        int 21h
.err26: popf
.err:   push ax
        mov dx, s_err
        mov ah, 9
        int 21h
        pop ax
        push ax
        mov al, ah
        call hex2
        pop ax
        call hex2
        mov dx, s_nl
        mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h

int24:  mov al, 3
        iret
skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret
dec:    mov bx, 10
        xor cx, cx
.d:     xor dx, dx
        div bx
        push dx
        inc cx
        test ax, ax
        jnz .d
.p:     pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        loop .p
        mov dx, s_nl
        mov ah, 9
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

drv:    db 0
first:  dw 0
count:  dw 0
s_wrote: db 'wrote $'
s_err:  db 'error $'
s_nl:   db 13, 10, '$'
buf:
