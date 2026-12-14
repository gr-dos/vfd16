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
;   DRVSTUB ON *     the same for every drive whose DPB has the first
;   DRVSTUB OFF *    DPB's driver, the first DPB's own too, with one
;                    copy (as a layer over IO.SYS's driver would be);
;                    OFF * puts back every DPB at that copy
;   DRVSTUB ON d: sector how n
;                    as ON d:, but a read (INPUT) starting at sector
;                    (decimal, 16 bits) fails with "read fault" (810Bh),
;                    each time, how (as a driver could) by how:
;                      P  n sectors read first, and the count n
;                      U  nothing read, the count left as it was asked
;                      O  every sector read, the count as asked + n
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
req:    dd 0                            ; the request
bsec:   dw 0                            ; ON d: sector how n
how:    db 0                            ; 0: none
bn:     dw 0
asked:  dw 0
strat:  mov [cs:req], bx
        mov [cs:req + 2], es
        jmp far [cs:ostrat]
intr:   inc word [cs:calls]
        cmp byte [cs:how], 0
        je .fwd
        push ax
        push bx
        push es
        les bx, [cs:req]
        cmp byte [es:bx + 2], 4
        jne .fwdp
        mov ax, [es:bx + 14h]
        cmp ax, [cs:bsec]
        je .bad
.fwdp:  pop es
        pop bx
        pop ax
.fwd:   jmp far [cs:ointr]
.bad:   mov ax, [es:bx + 12h]
        mov [cs:asked], ax
        cmp byte [cs:how], 'U'
        je .fail
        cmp byte [cs:how], 'P'
        jne .all
        mov ax, [cs:bn]
        mov [es:bx + 12h], ax
.all:   call far [cs:ointr]             ; (ES:BX the request, as strat
        les bx, [cs:req]                ; gave it)
        cmp byte [cs:how], 'O'
        jne .fail
        mov ax, [cs:asked]
        add ax, [cs:bn]
        mov [es:bx + 12h], ax
.fail:  mov word [es:bx + 3], 810Bh
        pop es
        pop bx
        pop ax
        retf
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
        mov ah, 30h
        int 21h
        mov word [doff], 12h
        mov word [dnext], 18h
        cmp al, 4
        jb .v
        mov word [doff], 13h
        mov word [dnext], 19h
.v:     lodsb
        cmp al, '*'
        jne .one
        mov byte [all], 1               ; the first DPB
        mov ah, 52h
        int 21h
        les bx, [es:bx]
        mov [dpb], bx
        mov [dpb + 2], es
        jmp .got
.one:   and al, 0DFh
        sub al, 'A' - 1
        mov dl, al                      ; 1 = A:
        inc si                          ; ':', then sector how n
        call num
        mov [bsec], ax
        call skip
        lodsb
        and al, 0DFh
        cmp al, 'A'
        jb .nohow
        mov [how], al
        call num
        mov [bn], ax
.nohow:
        push ds
        mov ah, 32h
        int 21h
        mov ax, ds
        pop ds
        mov [dpb], bx
        mov [dpb + 2], ax
.got:   les bx, [dpb]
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
        cmp byte [all], 0
        je .said
        mov ax, [orig]                  ; every other DPB at that driver
        mov dx, [orig + 2]
        mov cx, hdr
        mov di, cs
        call swap
.said:  mov dx, s_on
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
.stub:  mov [stub], di                  ; the copy: back to its driver
        mov [stub + 2], es
        mov ax, [es:di + orig - hdr]
        mov dx, [es:di + orig - hdr + 2]
        push word [es:di + calls - hdr]
        les bx, [dpb]
        add bx, [doff]
        cli
        mov [es:bx], ax
        mov [es:bx + 2], dx
        sti
        cmp byte [all], 0
        je .said
        mov cx, ax                      ; every other DPB at that copy
        mov di, dx
        mov ax, [stub]
        mov dx, [stub + 2]
        call swap
.said:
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

; swap: every DPB in DOS's chain whose driver is DX:AX gets DI:CX
swap:   push ax
        push bx
        push si
        push es
        mov [swold], ax
        mov [swold + 2], dx
        mov [swnew], cx
        mov [swnew + 2], di
        mov ah, 52h
        int 21h
        les si, [es:bx]                 ; the first DPB
.l:     cmp si, 0FFFFh
        je .e
        mov bx, si
        add bx, [doff]
        mov ax, [es:bx]
        cmp ax, [swold]
        jne .n
        mov ax, [es:bx + 2]
        cmp ax, [swold + 2]
        jne .n
        cli
        mov ax, [swnew]
        mov [es:bx], ax
        mov ax, [swnew + 2]
        mov [es:bx + 2], ax
        sti
.n:     mov bx, si
        add bx, [dnext]
        les si, [es:bx]
        jmp .l
.e:     pop es
        pop si
        pop bx
        pop ax
        ret

die:    mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h
num:    push dx                         ; a decimal number, 0 if none
        call skip
        xor bx, bx
.d:     lodsb
        sub al, '0'
        cmp al, 9
        ja .e
        xor ah, ah
        xchg ax, bx
        mov cx, 10
        mul cx
        add bx, ax
        jmp .d
.e:     dec si
        mov ax, bx
        pop dx
        ret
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
dnext:  dw 0                            ; the next DPB's address in a DPB
all:    db 0                            ; 1: ON *, OFF *
stub:   dd 0
swold:  dd 0
swnew:  dd 0
s_on:   db 'stub on', 13, 10, '$'
s_off:  db 'stub off $'
s_nl:   db 13, 10, '$'
s_already: db 'drvstub: already at a stub', 13, 10, '$'
s_nostub: db 'drvstub: not at a stub', 13, 10, '$'
s_usage: db 'drvstub: ON d:, OFF d:, ON * or OFF *', 13, 10, '$'
