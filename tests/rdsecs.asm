; rdsecs.asm - RDSECS.COM: read a whole drive through INT 25h
;
; A test helper, never part of VFD.  "RDSECS d: n file" reads sectors
; 0 to n-1 of drive d: with INT 25h (DOS absolute disk read) and writes
; them, in order, to file, which the host then compares with the image.
; The reads are of 1, 2, 3, ... 19 sectors in turn, so that they start
; and end at every offset across the image's extents.  Prints "read N"
; and exits 0, or "error AT N CODE XXXX" and exits 2.
;
; Build: nasm -f bin -o rdsecs.com rdsecs.asm

        cpu 8086
        org 100h

MAXRUN  equ 19

        mov si, 81h
        call skip
        lodsb
        or al, 20h
        sub al, 'a'
        mov [drive], al
        inc si                          ; the ':'
        call skip
        xor bx, bx                      ; the count, in decimal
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
        mov [total], bx
        call skip
        mov dx, si
.e:     lodsb
        cmp al, ' '
        ja .e
        mov byte [si - 1], 0
        mov ah, 3Ch
        xor cx, cx
        int 21h
        jc .ferr
        mov [out], ax
        mov word [run], 1
.loop:  mov cx, [total]
        sub cx, [sec]
        jz .done
        cmp cx, [run]
        jbe .n
        mov cx, [run]
.n:     mov [count], cx
        mov al, [drive]
        mov dx, [sec]
        mov bx, buf
        int 25h
        pop dx                          ; INT 25h leaves the flags
        jc .rerr
        mov cx, [count]
        mov ax, cx
        mov cl, 9
        shl ax, cl
        mov cx, ax
        mov bx, [out]
        mov dx, buf
        mov ah, 40h
        int 21h
        jc .ferr
        mov ax, [count]
        add [sec], ax
        inc word [run]
        cmp word [run], MAXRUN
        jbe .loop
        mov word [run], 1
        jmp .loop
.done:  mov bx, [out]
        mov ah, 3Eh
        int 21h
        mov dx, s_read
        call str
        mov ax, [sec]
        call dec
        mov dx, s_nl
        call str
        mov ax, 4C00h
        int 21h
.rerr:  mov [code], ax
        mov dx, s_err
        call str
        mov ax, [sec]
        call dec
        mov dx, s_code
        call str
        mov ax, [code]
        call hex4
        mov dx, s_nl
        call str
        mov ax, 4C02h
        int 21h
.ferr:  mov dx, s_ferr
        call str
        mov ax, 4C02h
        int 21h

skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret

str:    mov ah, 9
        int 21h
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
        ret

hex4:   mov cx, 4
.h:     push cx
        mov cl, 4
        rol ax, cl
        push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 7
.p:     mov dl, al
        mov ah, 2
        int 21h
        pop ax
        pop cx
        loop .h
        ret

s_read: db 'read $'
s_err:  db 'error at $'
s_code: db ' code $'
s_ferr: db 'cannot write the output file', 13, 10, '$'
s_nl:   db 13, 10, '$'

drive:  db 0
total:  dw 0
sec:    dw 0
run:    dw 0
count:  dw 0
out:    dw 0
code:   dw 0
buf:
