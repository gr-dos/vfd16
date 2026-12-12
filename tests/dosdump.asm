; dosdump.asm - DOSDUMP.COM: write DOS's drive tables to a file
;
; A test helper, never part of VFD.  "DOSDUMP file" writes, one line
; each, as hex: the number of block drives (NUMIO) and LASTDRIVE from
; the list of lists; the INT 2Fh vector; every CDS entry ("CDS A ...");
; and every DPB in the chain, in chain order, with its address ("DPB A
; ssss:oooo ...").  Two dumps compare byte for byte when DOS's drives
; are as they were.  Left out, as DOS's scratch rather than its tables:
; a CDS entry's path after its terminating zero (64 bytes from the
; start; old characters stay there), and a DPB's last two words (where
; the next search for a free cluster starts, and the free count).  Needs DOS 3.10 or later; DOS 4's layouts from 4.
;
; Build: nasm -f bin -o dosdump.com dosdump.asm

        cpu 8086
        org 100h

        mov ah, 30h
        int 21h
        mov word [cdssize], 51h
        mov word [dpbsize], 20h
        cmp al, 4
        jb .v3
        mov word [cdssize], 58h
        mov word [dpbsize], 21h
.v3:    mov si, 81h                     ; the file name
.sk:    lodsb
        cmp al, ' '
        je .sk
        dec si
        mov dx, si
.end:   lodsb
        cmp al, ' '
        ja .end
        mov byte [si - 1], 0
        mov ah, 3Ch
        xor cx, cx
        int 21h
        jnc .open
        mov ax, 4C02h
        int 21h
.open:  mov [fh], ax

        mov ah, 52h
        int 21h
        mov [lol], bx
        mov [lol + 2], es
        mov si, s_numio
        call str
        mov al, [es:bx + 20h]
        call hexb
        mov si, s_last
        call str
        les bx, [lol]
        mov al, [es:bx + 21h]
        call hexb
        call nl
        mov si, s_2f
        call str
        mov ax, 352Fh
        int 21h
        call farptr
        call nl

        les bx, [lol]                   ; the CDS entries
        mov cl, [es:bx + 21h]
        xor ch, ch
        les di, [es:bx + 16h]
        mov byte [letter], 'A'
.cds:   push cx
        mov si, s_cds
        call str
        call let
        push di                         ; the path, up to its zero
        mov cx, 67
.path:  mov al, [es:di]
        call hexb
        inc di
        dec cx
        test al, al
        jnz .path
.zero:  jcxz .rest
        xor al, al
        call hexb
        inc di
        dec cx
        jmp .zero
.rest:  mov cx, [cdssize]
        sub cx, 67
        call bytes
        call nl
        pop di
        add di, [cdssize]
        inc byte [letter]
        pop cx
        loop .cds

        les bx, [lol]                   ; the DPB chain
        les di, [es:bx]
        mov cx, 32
.dpb:   cmp di, 0FFFFh
        je .done
        push cx
        mov si, s_dpb
        call str
        mov al, [es:di]
        add al, 'A'
        mov [letter], al
        call let
        mov bx, di
        call farptr
        mov al, ' '
        call chr
        mov cx, [dpbsize]
        sub cx, 4
        call bytes
        call nl
        mov bx, [dpbsize]               ; dpb_next_dpb, then two words
        sub bx, 8
        les di, [es:di + bx]
        pop cx
        loop .dpb
.done:  mov bx, [fh]
        mov ah, 3Eh
        int 21h
        mov ax, 4C00h
        int 21h

; str: the string at SI (0-ended)
str:    lodsb
        test al, al
        jz .r
        call chr
        jmp str
.r:     ret

; let: "X "
let:    mov al, [letter]
        call chr
        mov al, ' '
        jmp chr

; farptr: ES:BX as ssss:oooo
farptr: push es
        mov ax, es
        call hexw
        mov al, ':'
        call chr
        mov ax, bx
        call hexw
        pop es
        ret

; bytes: CX bytes at ES:DI as hex
bytes:  push di
.b:     mov al, [es:di]
        call hexb
        inc di
        loop .b
        pop di
        ret

hexw:   push ax
        mov al, ah
        call hexb
        pop ax
hexb:   push ax
        push cx
        mov cl, 4
        shr al, cl
        call hexn
        pop cx
        pop ax
hexn:   push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .d
        add al, 7
.d:     call chr
        pop ax
        ret

nl:     mov al, 13
        call chr
        mov al, 10
; chr: AL to the file (preserves everything but flags)
chr:    push ax
        push bx
        push cx
        push dx
        push ds
        push cs
        pop ds
        mov [ch1], al
        mov bx, [fh]
        mov cx, 1
        mov dx, ch1
        mov ah, 40h
        int 21h
        pop ds
        pop dx
        pop cx
        pop bx
        pop ax
        ret

s_numio: db 'NUMIO ', 0
s_last: db ' LASTDRIVE ', 0
s_2f:   db 'INT2F ', 0
s_cds:  db 'CDS ', 0
s_dpb:  db 'DPB ', 0
fh:     dw 0
lol:    dd 0
cdssize: dw 0
dpbsize: dw 0
letter: db 0
ch1:    db 0
