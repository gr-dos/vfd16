; pwrite.asm - PWRITE.COM: a write to a drive that the host disk fails
; part way, and the count the drive's driver returns for it
;
; A test helper, never part of VFD.  "PWRITE d: first count lba" (all
; decimal) writes count sectors (at most 64) to d:'s sectors from first
; on, by calling d:'s device driver itself (WRITE, as DOS would), with
; INT 13h hooked so that host sector lba (from the start of the disk) of
; the first hard disk (DL=80h) is a bad one: a write (AH=03h) that takes
; it in writes the sectors before it (the BIOS gets them) and then fails
; with "sector not found" (AH=04h, AL = the sectors written), as a disk
; with a bad sector would.  Sector i of the data (from 0) is filled with
; the byte i + 1, so that the host can tell which were written.  Prints
;
;   status XXXX count N calls N failed N
;
; the request's status word and returned count (decimal), and the INT
; 13h writes to the hard disk that came and that failed (decimal).
; DOS's buffers are written first (AH=0Dh).  Needs DOS 4 (the DPB's
; driver at 13h).  On C: itself it shows what IO.SYS's driver returns.
; "PWRITE d: first count lba R" reads instead (INPUT), into the data.
;
; Build: nasm -f bin -o pwrite.com pwrite.asm

        cpu 8086
        org 100h

        cld
        mov si, 81h
        call skip
        lodsb
        and al, 0DFh
        sub al, 'A' - 1
        mov [drv], al
        inc si                          ; ':'
        call num
        mov [first], ax
        call num
        mov [count], ax
        call num
        mov [lba], ax
        call skip
        lodsb
        and al, 0DFh
        cmp al, 'R'
        jne .w
        mov byte [cmd], 4
.w:     mov ah, 0Dh
        int 21h

        mov di, buf                     ; the data
        xor bx, bx
.fill:  cmp bx, [count]
        jae .filled
        lea ax, [bx + 1]
        mov cx, 512
        rep stosb
        inc bx
        jmp .fill
.filled:
        mov ah, 08h                     ; the hard disk's geometry
        mov dl, 80h
        int 13h
        mov al, dh
        xor ah, ah
        inc ax
        mov [heads], ax
        and cl, 3Fh
        mov [spt], cl

        mov dl, [drv]                   ; d:'s DPB: unit, media, driver
        push ds
        mov ah, 32h
        int 21h
        mov al, [bx + 1]
        mov ah, [bx + 17h]
        les di, [bx + 13h]
        pop ds
        mov [rq + 1], al
        mov [rq + 0Dh], ah
        mov ax, [es:di + 6]
        mov [strat], ax
        mov [strat + 2], es
        mov ax, [es:di + 8]
        mov [intr], ax
        mov [intr + 2], es
        mov byte [rq], 1Eh
        mov al, [cmd]                   ; WRITE, or INPUT
        mov [rq + 2], al
        mov word [rq + 0Eh], buf
        mov [rq + 10h], ds
        mov ax, [count]
        mov [rq + 12h], ax
        mov ax, [first]
        mov [rq + 14h], ax

        mov ax, 3513h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov dx, int13
        mov ax, 2513h
        int 21h
        push ds
        pop es
        mov bx, rq
        call far [strat]
        call far [intr]
        push ds
        lds dx, [old13]
        mov ax, 2513h
        int 21h
        pop ds

        mov dx, s_status
        call puts
        mov ax, [rq + 3]
        push ax
        mov al, ah
        call hex2
        pop ax
        call hex2
        mov dx, s_count
        call puts
        mov ax, [rq + 12h]
        call dec
        mov dx, s_calls
        call puts
        mov ax, [calls]
        call dec
        mov dx, s_failed
        call puts
        mov ax, [failed]
        call dec
        mov dx, s_nl
        call puts
        mov ax, 4C00h
        int 21h

; INT 13h: AH=03h for DL=80h that takes in lba: the sectors before it
; written, then "sector not found"
int13:  cmp ah, 03h
        jne .chain
        cmp dl, 80h
        jne .chain
        inc word [cs:calls]
        push ax
        push bx
        push cx
        push dx
        mov bl, al                      ; BX = the sectors
        xor bh, bh
        mov al, ch                      ; AX = the cylinder: CH, and CL's
        mov ah, cl                      ; bits 6-7 above it
        push cx
        mov cl, 6
        shr ah, cl
        pop cx
        push dx
        mul word [cs:heads]
        pop dx
        mov dl, dh                      ; + the head
        xor dh, dh
        add ax, dx
        mul word [cs:spt]
        and cx, 3Fh                     ; + the sector - 1
        dec cx
        add ax, cx                      ; AX = its first sector
        mov cx, [cs:lba]
        sub cx, ax                      ; lba - first < sectors: in it,
        mov [cs:part], cx               ; after this many
        cmp cx, bx
        pop dx
        pop cx
        pop bx
        pop ax
        jb .fail
.chain: jmp far [cs:old13]
.fail:  inc word [cs:failed]
        cmp word [cs:part], 0
        je .bad
        push ax
        mov al, [cs:part]               ; those before it, by the BIOS
        pushf
        call far [cs:old13]
        pop ax
.bad:   mov ah, 04h
        mov al, [cs:part]
        stc
        sti
        retf 2

skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret
num:    call skip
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
        ret
puts:   mov ah, 9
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

drv:    db 0
cmd:    db 8
spt:    dw 0
heads:  dw 0
first:  dw 0
count:  dw 0
lba:    dw 0
part:   dw 0
calls:  dw 0
failed: dw 0
old13:  dd 0
strat:  dd 0
intr:   dd 0
rq:     times 1Eh db 0
s_status: db 'status $'
s_count: db ' count $'
s_calls: db ' calls $'
s_failed: db ' failed $'
s_nl:   db 13, 10, '$'
buf:
