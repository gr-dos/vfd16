; kbflag.asm - KBFLAG.COM: the BIOS's "enhanced keyboard" flag
;
; A test helper, never part of VFD.  "KBFLAG 0" clears bit 4 of the
; BIOS data area's byte at 0040:0096 (an enhanced, 101-key keyboard
; present), as many BIOSes leave it with such a keyboard attached;
; "KBFLAG 1" sets it.  Either way it prints "kbflag XX", the byte after.
;
; Build: nasm -f bin -o kbflag.com kbflag.asm

        cpu 8086
        org 100h

        xor ax, ax
        mov es, ax
        mov al, [82h]                   ; "0" or "1" after one blank
        cmp al, '0'
        je .clear
        cmp al, '1'
        jne .show
        or byte [es:496h], 10h
        jmp .show
.clear: and byte [es:496h], 0EFh
.show:  mov dx, msg
        mov ah, 9
        int 21h
        mov al, [es:496h]
        push ax
        mov cl, 4
        shr al, cl
        call hex
        pop ax
        call hex
        mov dx, crlf
        mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h

hex:    and al, 0Fh                     ; AL's low digit
        add al, '0'
        cmp al, '9'
        jbe .out
        add al, 7
.out:   mov dl, al
        mov ah, 2
        int 21h
        ret

msg:    db 'kbflag $'
crlf:   db 13, 10, '$'
