; vfdbench.asm - VFDBENCH.COM: how fast does a drive read?
;
; A measuring tool for vfd16 (test-plan.md, M8), not part of VFD.
; "VFDBENCH d: [n]" reads every sector of drive d:, n times (default
; 1), through DOS (INT 25h), 32 sectors at a time, and prints
;
;   A: 2880 sectors, 1 pass, 23 ticks (1.2 s), 1139 KB/s
;
; from the BIOS's tick count (18.2 a second, 0040:006Ch).  Compare
; VFD's A: with the host drive under it, and with a real floppy where
; there is one.  The drive's size comes from its boot sector's BPB:
; its 16-bit total, or for a drive of more than 65535 sectors (DOS 4's
; large-volume INT 25h, a request packet) the first 65535 only.
; Exits 0, or 2 with "error AT n CODE xxxx" (the sector, INT 25h's AX).
; 8086, DOS 3.0 or later.
;
; Build: nasm -f bin -o vfdbench.com vfdbench.asm

        cpu 8086
        org 100h

CHUNK   equ 32

        mov si, 81h
        call skip
        lodsb
        or al, 20h
        sub al, 'a'
        cmp al, 25
        ja usage
        mov [drive], al
        lodsb
        cmp al, ':'
        jne usage
        call skip
        call number
        test ax, ax
        jnz .np
        inc ax
.np:    mov [passes], ax
        mov ax, cs                      ; the buffer: the next 16K
        add ax, (theend - $$ + 100h + 15) >> 4
        mov [bufseg], ax

        xor ax, ax                      ; the boot sector, for the size
        mov cx, 1
        call read
        jnc .boot
        cmp ax, 0207h                   ; a large volume (DOS 4): its
        jne fail                        ; request packet
        mov byte [huge], 1
        xor ax, ax
        mov cx, 1
        call read
        jc fail
.boot:  mov es, [bufseg]
        mov ax, [es:13h]                ; total sectors, 16 bits
        test ax, ax
        jnz .tot
        mov byte [huge], 1              ; more: the first 65535
        dec ax
.tot:   mov [total], ax

        call ticks
        mov [start], ax
        mov cx, [passes]
.pass:  push cx
        xor ax, ax                      ; sector
.chunk: mov cx, [total]
        sub cx, ax
        jz .done
        cmp cx, CHUNK
        jbe .rd
        mov cx, CHUNK
.rd:    push ax
        push cx
        call read
        pop cx
        pop dx
        jc fail
        mov ax, dx
        add ax, cx
        jmp .chunk
.done:  pop cx
        loop .pass
        call ticks
        sub ax, [start]
        jnz .t
        inc ax                          ; less than a tick: 1
.t:     mov [elapsed], ax

        mov al, [drive]                 ; "A: 2880 sectors, 1 pass, "
        add al, 'A'
        mov [s_drv], al
        mov dx, s_drv
        call print
        mov ax, [total]
        call putdec
        mov dx, s_secs
        call print
        mov ax, [passes]
        call putdec
        mov dx, s_pass
        cmp word [passes], 1
        je .p1
        mov dx, s_passes
.p1:    call print
        mov ax, [elapsed]               ; "23 ticks (1.2 s), "
        call putdec
        mov dx, s_ticks
        call print
        mov ax, [elapsed]               ; tenths of a second: ticks * 100
        mov bx, 100                     ; / 182
        mul bx
        mov bx, 182
        div bx
        xor dx, dx
        mov bx, 10
        div bx
        push dx
        call putdec
        mov dl, '.'
        mov ah, 2
        int 21h
        pop ax
        call putdec
        mov dx, s_sec
        call print
        ; KB/s: sectors * passes / 2 KB in ticks / 18.2 s:
        ; sectors * passes * 91 / (10 * ticks)
        mov ax, [total]
        mul word [passes]               ; DX:AX sectors read
        mov cx, 91
        call mul32                      ; DX:AX * 91
        mov bx, [elapsed]
        push dx
        push ax
        mov ax, 10
        mul bx
        mov bx, ax                      ; 10 * ticks (ticks < 6553)
        pop ax
        pop dx
        cmp dx, bx
        jae .big
        div bx
        call putdec
        jmp .kb
.big:   mov dx, s_big
        call print
.kb:    mov dx, s_kbs
        call print
        mov ax, 4C00h
        int 21h

; mul32: DX:AX = DX:AX * CX (the result's high word dropped)
mul32:  push bx
        mov bx, dx
        mul cx                          ; low * CX
        push dx
        push ax
        mov ax, bx
        mul cx                          ; high * CX
        pop bx                          ; low result
        pop dx
        add dx, ax
        mov ax, bx
        pop bx
        ret

; read: CX sectors from sector AX of drive into bufseg:0; CF and AX
; INT 25h's error.  INT 25h leaves the flags on the stack.
read:   push ds
        mov [rsec], ax
        mov [rcnt], cx
        cmp byte [huge], 0
        jne .pkt
        mov dx, ax
        mov al, [drive]
        mov ds, [bufseg]
        xor bx, bx
        int 25h
        jmp .r
.pkt:   mov [pkt], ax                   ; DOS 4's packet: dword sector,
        mov word [pkt + 2], 0           ; word count, dword buffer
        mov [pkt + 4], cx
        mov word [pkt + 6], 0
        mov ax, [bufseg]
        mov [pkt + 8], ax
        mov al, [drive]
        mov bx, pkt
        mov cx, 0FFFFh
        int 25h
.r:     pop dx                          ; the flags INT 25h left
        pop ds
        ret

fail:   push ax                         ; "error AT n CODE xxxx"
        mov dx, s_err
        call print
        mov ax, [rsec]
        call putdec
        mov dx, s_code
        call print
        pop ax
        call puthex
        mov dx, s_nl
        call print
        mov ax, 4C02h
        int 21h

usage:  mov dx, s_usage
        call print
        mov ax, 4C01h
        int 21h

; ticks: AX = the BIOS's tick count, low word
ticks:  push ds
        xor ax, ax
        mov ds, ax
        cli
        mov ax, [46Ch]
        sti
        pop ds
        ret

skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret

; number: AX = the decimal number at SI (0 if none)
number: xor bx, bx
.d:     lodsb
        sub al, '0'
        cmp al, 9
        ja .e
        xor ah, ah
        push ax
        mov ax, 10
        mul bx
        pop bx
        add bx, ax
        jmp .d
.e:     mov ax, bx
        ret

print:  mov ah, 9
        int 21h
        ret

; putdec: AX in decimal
putdec: mov bx, 10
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

; puthex: AX in 4 hex digits
puthex: mov cx, 4
.h:     push cx
        mov cl, 4
        rol ax, cl
        push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     mov dl, al
        mov ah, 2
        int 21h
        pop ax
        pop cx
        loop .h
        ret

drive:  db 0
huge:   db 0
passes: dw 1
total:  dw 0
bufseg: dw 0
start:  dw 0
elapsed: dw 0
rsec:   dw 0
rcnt:   dw 0
pkt:    times 10 db 0
s_drv:  db 'A: $'
s_secs: db ' sectors, $'
s_pass: db ' pass, $'
s_passes: db ' passes, $'
s_ticks: db ' ticks ($'
s_sec:  db ' s), $'
s_big:  db 'over 65535$'
s_kbs:  db ' KB/s', 13, 10, '$'
s_err:  db 'error AT $'
s_code: db ' CODE $'
s_nl:   db 13, 10, '$'
s_usage: db 'usage: VFDBENCH d: [passes]', 13, 10, '$'

theend:
