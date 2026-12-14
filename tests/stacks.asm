; stacks.asm - STACKS.COM: how much of VFD's stacks was never used
;
; A test helper, never part of VFD.  Asks the resident VFD (INT 2Fh
; AX=D604h) and prints
;
;   stacks driver N safe N chooser N
;
; the bytes (decimal) of the driver's, the safe point's and the
; chooser's stacks still as VFD filled them, from the bottom: 0 means
; one has been used to its end, or over it.  "no VFD" if VFD is not
; installed.
;
; Build: nasm -f bin -o stacks.com stacks.asm

        cpu 8086
        org 100h

        mov ax, 0D600h
        int 2Fh
        cmp al, 0FFh
        je .inst
        mov dx, s_novfd
        mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h
.inst:  mov ax, 0D604h
        int 2Fh
        push dx
        push cx
        push bx
        mov dx, s_drv
        call puts
        pop ax
        call dec
        mov dx, s_safe
        call puts
        pop ax
        call dec
        mov dx, s_ch
        call puts
        pop ax
        call dec
        mov dx, s_nl
        call puts
        mov ax, 4C00h
        int 21h

puts:   mov ah, 9
        int 21h
        ret
dec:    mov bx, 10
        xor cx, cx
.l:     xor dx, dx
        div bx
        push dx
        inc cx
        test ax, ax
        jnz .l
.p:     pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        loop .p
        ret

s_novfd: db 'no VFD', 13, 10, '$'
s_drv:  db 'stacks driver $'
s_safe: db ' safe $'
s_ch:   db ' chooser $'
s_nl:   db 13, 10, '$'
