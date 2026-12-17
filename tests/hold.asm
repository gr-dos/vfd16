; hold.asm - HOLD.COM: keep a file open, resident, in a sharing mode
;
; A test helper, never part of VFD.  "HOLD m path" opens the file for
; reading (X: writing) with sharing mode m and stays resident, so the handle stays
; open, as VFD would keep an image open for the life of a mount:
;
;   C  compatibility (3D00h)    W  deny write (3D20h)
;   A  deny all (3D10h)         N  deny none (3D40h)
;   X  for writing, deny none (3D41h)
;
; Prints "held" (status 0), or "not held N" with DOS's error (status 2).
;
; Build: nasm -f bin -o hold.com hold.asm

        cpu 8086
        org 100h

        mov ax, 2524h                   ; critical errors: fail
        mov dx, int24
        int 21h
        mov si, 81h
.sk:    lodsb
        cmp al, ' '
        je .sk
        mov ah, 3Dh
        mov al, 00h
        cmp byte [si - 1], 'C'
        je .m
        mov al, 20h
        cmp byte [si - 1], 'W'
        je .m
        mov al, 10h
        cmp byte [si - 1], 'A'
        je .m
        mov al, 41h
        cmp byte [si - 1], 'X'
        je .m
        mov al, 40h
.m:     push ax
.sk2:   lodsb
        cmp al, ' '
        je .sk2
        dec si
        mov dx, si
.end:   lodsb
        cmp al, ' '
        ja .end
        mov byte [si - 1], 0
        pop ax
        int 21h
        jc .fail
        mov dx, s_held
        mov ah, 9
        int 21h
        mov ax, 3100h                   ; stay, handle and all
        mov dx, (theend - $$ + 100h + 15) >> 4
        int 21h
.fail:  mov bl, 10
        div bl
        add ax, '00'
        mov [num], ax
        mov dx, s_not
        mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h

int24:  mov al, 3
        iret

s_held: db 'held', 13, 10, '$'
s_not:  db 'not held '
num:    db '00', 13, 10, '$'
theend:
