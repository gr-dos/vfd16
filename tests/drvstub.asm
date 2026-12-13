; drvstub.asm - DRVSTUB.COM: a driver-level layer over a host drive
;
; A test helper, never part of VFD.  It stands for a disk cache,
; compressor or disk manager that puts its own block driver between DOS
; and IO.SYS's, by pointing the drive's DPB at itself (design.md, D11
; S2).  It forwards every request unchanged, and counts them.
;
;   DRVSTUB ON d:    stays resident and points d:'s DPB (INT 21h AH=32h)
;                    at its own device header, whose strategy and
;                    interrupt entries jump to the driver the DPB had;
;                    says "stub on"
;   DRVSTUB OFF d:   points d:'s DPB back at that driver; says "stub
;                    off N" (the requests it forwarded, hex); the copy
;                    stays resident, unused
;
; Each ON installs another copy.  Status 2 and a message if d:'s DPB
; is not at a stub (OFF) or is already (ON).  The DPB's driver address
; is at 13h (DOS 4) or 12h (DOS 3).
;
; Build: nasm -f bin -o drvstub.com drvstub.asm

        cpu 8086
        org 100h

        jmp main

hdr:    dd -1
attr:   dw 0
        dw strat
        dw intr
        db 1, 0, 0, 0, 0, 0, 0, 0
sig:    db 'DRVSTUB'
orig:   dd 0                            ; the driver the DPB had
ostrat: dd 0
ointr:  dd 0
calls:  dw 0
strat:  jmp far [cs:ostrat]
intr:   inc word [cs:calls]
        jmp far [cs:ointr]
resend:

main:   cld
        mov si, 81h
        call skip
        lodsw
        and ax, 0DFDFh
        mov [cmd], ax
.ws:    lodsb
        cmp al, ' '
        ja .ws
        dec si
        call skip
        lodsb
        and al, 0DFh
        sub al, 'A' - 1
        mov dl, al                      ; 1 = A:
        push ds
        mov ah, 32h
        int 21h
        mov ax, ds
        pop ds
        mov [dpb], bx
        mov [dpb + 2], ax
        mov ah, 30h
        int 21h
        mov word [doff], 12h
        cmp al, 4
        jb .v
        mov word [doff], 13h
.v:     les bx, [dpb]
        add bx, [doff]
        les di, [es:bx]                 ; the driver the DPB has now
        mov ax, [cmd]
        cmp ax, 'ON'
        je on
        cmp ax, 'OF'
        je off
        mov dx, s_usage
        jmp die

on:     push di                         ; already at a stub?
        add di, sig - hdr
        mov si, sig
        mov cx, 7
        repe cmpsb
        pop di
        jne .new
        mov dx, s_already
        jmp die
.new:   mov [orig], di
        mov [orig + 2], es
        mov ax, [es:di + 4]
        mov [attr], ax
        mov ax, [es:di + 6]
        mov [ostrat], ax
        mov [ostrat + 2], es
        mov ax, [es:di + 8]
        mov [ointr], ax
        mov [ointr + 2], es
        les bx, [dpb]
        add bx, [doff]
        cli
        mov word [es:bx], hdr
        mov [es:bx + 2], cs
        sti
        mov dx, s_on
        mov ah, 9
        int 21h
        mov es, [2Ch]
        mov ah, 49h
        int 21h
        mov dx, (resend - $$ + 100h + 15) >> 4
        mov ax, 3100h
        int 21h

off:    push di
        add di, sig - hdr
        mov si, sig
        mov cx, 7
        repe cmpsb
        pop di
        je .stub
        mov dx, s_nostub
        jmp die
.stub:  mov ax, [es:di + orig - hdr]
        mov dx, [es:di + orig - hdr + 2]
        mov cx, [es:di + calls - hdr]
        les bx, [dpb]
        add bx, [doff]
        cli
        mov [es:bx], ax
        mov [es:bx + 2], dx
        sti
        push cx
        mov dx, s_off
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
        mov ax, 4C00h
        int 21h

die:    mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h
skip:   lodsb
        cmp al, ' '
        je skip
        dec si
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

cmd:    dw 0
dpb:    dd 0
doff:   dw 0
s_on:   db 'stub on', 13, 10, '$'
s_off:  db 'stub off $'
s_nl:   db 13, 10, '$'
s_already: db 'drvstub: already at a stub', 13, 10, '$'
s_nostub: db 'drvstub: not at a stub', 13, 10, '$'
s_usage: db 'drvstub: ON d: or OFF d:', 13, 10, '$'
