; vfdbench.asm - VFDBENCH.COM: how fast does a drive read?
;
; A measuring tool for vfd16 (test-plan.md, M8), not part of VFD.
; "VFDBENCH d: [n]" reads every sector of drive d:, n times (1 to
; 65535, default 1), through DOS (INT 25h), 32 sectors at a time, and
; prints
;
;   A: 2880 sectors, 1 pass, 23 ticks (1.2 s), 1139 KB/s
;
; from the BIOS's tick count (18.2 a second, the dword at 0040:006Ch,
; which goes back to 0 at midnight, after 1800B0h ticks: a run that
; ends with a smaller count than it started with crossed midnight once;
; runs of a day or more are not measured right).  The arithmetic is in
; 48 bits, so no count it can meet overflows.  "VFDBENCH /CALC sectors
; passes start end" (for the tests) prints the line for those numbers,
; start and end the tick counts, as a run would ("?:" the drive).
; Compare
; VFD's A: with the host drive under it, and with a real floppy where
; there is one.  The drive's sector size and size come from DOS (its
; DPB, INT 21h AH=32h): sectors of 512 bytes only (else "error: d: has
; N-byte sectors"), and the sectors up to its last cluster's end, or of
; a drive of more than 65535 the first 65535 only (DOS 4's large-volume
; INT 25h, a request packet, where DOS asks for it); a DPB that gives
; no sectors at all is refused ("error: d:'s drive parameters are
; not usable").  The 16K buffer is reserved through DOS, with a stack
; of VFDBENCH's own: "error: not enough memory" if it cannot be.
; Exits 0; 1, the usage line, for operands it does not take (a pass
; count of 0, over 65535 or not a number); 2 with "error AT n CODE
; xxxx" (the sector, INT 25h's AX), or one of the errors above, or
; "error: no drive d:".  Critical errors are failed.
; 8086, DOS 3.0 or later.
;
; Build: nasm -f bin -o vfdbench.com vfdbench.asm

        cpu 8086
        org 100h

CHUNK   equ 32
BUFPARAS equ CHUNK * 512 / 16

        cld
        mov sp, stacktop                ; a stack inside the program
        mov ax, 2524h                   ; critical errors: fail
        mov dx, int24
        int 21h
        mov si, 81h
        call skip
        push si                         ; /CALC, any case
        mov di, s_calc
        mov cx, 5
.c:     lodsb
        or al, 20h
        cmp al, [di]
        jne .notc
        inc di
        loop .c
        pop ax
        jmp calc
.notc:  pop si
.drv:   lodsb
        or al, 20h
        sub al, 'a'
        cmp al, 25
        ja usage
        mov [drive], al
        lodsb
        cmp al, ':'
        jne usage
        call skip
        cmp byte [si], 0Dh
        je .np                          ; no count: 1
        call number16
        jc usage
        test ax, ax
        jz usage
        mov [passes], ax
        call skip
        cmp byte [si], 0Dh
        jne usage
.np:
        mov ah, 4Ah                     ; the program and its buffer,
        mov bx, PROGPARAS + BUFPARAS    ; from DOS (ES = the PSP)
        int 21h
        mov dx, s_nomem
        jc error
        mov ax, cs
        add ax, PROGPARAS
        mov [bufseg], ax

        mov dl, [drive]                 ; the sector size and the size,
        inc dl                          ; from the DPB
        push ds
        mov ah, 32h
        int 21h
        mov dx, [bx + 2]                ; bytes per sector
        mov cx, [bx + 0Dh]              ; the highest cluster
        mov di, [bx + 0Bh]              ; the first data sector
        mov ah, [bx + 4]                ; sectors a cluster, - 1
        pop ds
        cmp al, 0FFh
        jne .dpb
        mov dx, s_nodrv
        jmp error_drv
.dpb:   cmp dx, 512
        je .s512
        push dx
        mov dx, s_err1
        call print
        mov al, [drive]
        call putdrv
        mov dx, s_has
        call print
        pop ax
        call putdec
        mov dx, s_secsz
        call print
        mov ax, 4C02h
        int 21h
.s512:  cmp cx, 2                       ; sectors: first data + (highest
        jb .bad                         ; - 1) * per cluster
        dec cx
        mov al, ah
        xor ah, ah
        inc ax
        mul cx
        add ax, di
        adc dx, 0
        mov cx, ax
        or cx, dx
        jnz .tot
.bad:   mov dx, s_baddpb
        jmp error_drv
.tot:   test dx, dx
        jz .t16
        mov ax, 0FFFFh                  ; more: the first 65535
.t16:   mov [total], ax

        xor ax, ax                      ; the boot sector: INT 25h's
        mov cx, 1                       ; form (DOS 4's large volumes
        call read                       ; want a request packet)
        jnc .go
        cmp ax, 0207h
        jne fail
        mov byte [huge], 1
        xor ax, ax
        mov cx, 1
        call read
        jc fail
.go:
        call ticks
        mov [start], ax
        mov [start + 2], dx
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
        mov [stop], ax
        mov [stop + 2], dx
        mov al, [drive]
        add al, 'A'
        mov [s_drv], al
        call report
        mov ax, 4C00h
        int 21h

; calc: "/CALC sectors passes start end": the report for them
calc:   call skip
        call number16
        jc usage
        mov [total], ax
        call skip
        call number16
        jc usage
        test ax, ax
        jz usage
        mov [passes], ax
        call skip
        call number32
        jc usage
        mov [start], ax
        mov [start + 2], dx
        call skip
        call number32
        jc usage
        mov [stop], ax
        mov [stop + 2], dx
        call skip
        cmp byte [si], 0Dh
        jne usage
        mov byte [s_drv], '?'
        call report
        mov ax, 4C00h
        int 21h

; report: "A: 2880 sectors, 1 pass, 23 ticks (1.2 s), 1139 KB/s", from
; total, passes, start and stop (tick counts: stop below start crossed
; midnight, 1800B0h ticks a day; no time at all counts as a tick)
report: mov ax, [stop]
        mov dx, [stop + 2]
        sub ax, [start]
        sbb dx, [start + 2]
        jnc .pos
        add ax, 00B0h
        adc dx, 0018h
.pos:   mov cx, ax
        or cx, dx
        jnz .t
        inc ax
.t:     mov [elapsed], ax
        mov [elapsed + 2], dx

        mov dx, s_drv                   ; "A: 2880 sectors, 1 pass, "
        call print
        mov ax, [total]
        xor dx, dx
        call setnum
        call putnum
        mov dx, s_secs
        call print
        mov ax, [passes]
        xor dx, dx
        call setnum
        call putnum
        mov dx, s_pass
        cmp word [passes], 1
        je .p1
        mov dx, s_passes
.p1:    call print
        mov ax, [elapsed]               ; "23 ticks (1.2 s), "
        mov dx, [elapsed + 2]
        call setnum
        call putnum
        mov dx, s_ticks
        call print
        mov ax, [elapsed]               ; tenths of a second: ticks * 100
        mov dx, [elapsed + 2]           ; / 182
        call setnum
        mov cx, 100
        call mulnum
        mov cx, 182
        call divnum16
        mov cx, 10
        call divnum16
        push dx
        call putnum
        mov dl, '.'
        mov ah, 2
        int 21h
        pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        mov dx, s_sec
        call print
        ; KB/s: sectors * passes / 2 KB in ticks / 18.2 s:
        ; sectors * passes * 91 / (10 * ticks), in 48 bits
        mov ax, [total]
        mul word [passes]
        call setnum
        mov cx, 91
        call mulnum
        mov ax, [elapsed + 2]           ; BX:CX = 10 * ticks (under 2^25)
        mov cx, 10
        mul cx
        mov bx, ax
        mov ax, [elapsed]
        mul cx
        add bx, dx
        mov cx, ax
        call divnum32
        call putnum
        mov dx, s_kbs
        jmp print

; setnum: num = DX:AX
setnum: mov [num], ax
        mov [num + 2], dx
        mov word [num + 4], 0
        ret

; mulnum: num = num * CX (the callers' products fit in 48 bits)
mulnum: mov ax, [num]
        mul cx
        mov [num], ax
        mov bx, dx
        mov ax, [num + 2]
        mul cx
        add ax, bx
        adc dx, 0
        mov [num + 2], ax
        mov bx, dx
        mov ax, [num + 4]
        mul cx
        add ax, bx
        mov [num + 4], ax
        ret

; divnum16: num = num / CX, DX the remainder
divnum16:
        xor dx, dx
        mov ax, [num + 4]
        div cx
        mov [num + 4], ax
        mov ax, [num + 2]
        div cx
        mov [num + 2], ax
        mov ax, [num]
        div cx
        mov [num], ax
        ret

; divnum32: num = num / BX:CX (not 0), a bit at a time
divnum32:
        push si
        push di
        push bp
        xor si, si                      ; DI:SI the remainder
        xor di, di
        mov bp, 48
.l:     shl word [num], 1
        rcl word [num + 2], 1
        rcl word [num + 4], 1
        rcl si, 1
        rcl di, 1
        jc .sub                         ; past 32 bits: more than BX:CX
        cmp di, bx
        jb .n
        ja .sub
        cmp si, cx
        jb .n
.sub:   sub si, cx
        sbb di, bx
        or word [num], 1
.n:     dec bp
        jnz .l
        pop bp
        pop di
        pop si
        ret

; putnum: num in decimal (num is 0 after)
putnum: push si
        xor si, si
.d:     mov cx, 10
        call divnum16
        push dx
        inc si
        mov ax, [num]
        or ax, [num + 2]
        or ax, [num + 4]
        jnz .d
.p:     pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        dec si
        jnz .p
        pop si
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

; error: "error: MESSAGE" (DX), status 2; error_drv: "error: d:MESSAGE"
error_drv:
        push dx
        mov dx, s_err1
        call print
        mov al, [drive]
        call putdrv
        pop dx
        jmp error.m
error:  push dx
        mov dx, s_err1
        call print
        pop dx
.m:     call print
        mov dx, s_nl
        call print
        mov ax, 4C02h
        int 21h

; putdrv: drive AL as "A:"
putdrv: add al, 'A'
        mov dl, al
        mov ah, 2
        int 21h
        mov dl, ':'
        mov ah, 2
        int 21h
        ret

int24:  mov al, 3
        iret

; ticks: DX:AX = the BIOS's tick count
ticks:  push ds
        xor ax, ax
        mov ds, ax
        cli
        mov ax, [46Ch]
        mov dx, [46Eh]
        sti
        pop ds
        ret

skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret

; number32: DX:AX = the decimal number at SI, up to a blank or the
; line's end; CF if there is none, or it is not digits, or over 32 bits
number32:
        xor ax, ax
        xor dx, dx
        mov cl, [si]
        cmp cl, ' '
        je .bad
        cmp cl, 0Dh
        je .bad
.d:     mov cl, [si]
        cmp cl, ' '
        je .e
        cmp cl, 0Dh
        je .e
        sub cl, '0'
        cmp cl, 9
        ja .bad
        inc si
        push cx                         ; DX:AX = DX:AX * 10 + digit
        mov cx, 10
        push ax
        mov ax, dx
        mul cx
        jc .over
        mov bx, ax
        pop ax
        mul cx
        add dx, bx
        jc .over2
        pop cx
        xor ch, ch
        add ax, cx
        adc dx, 0
        jc .bad
        jmp .d
.over:  pop ax
.over2: pop cx
.bad:   stc
        ret
.e:     clc
        ret

; number16: AX = the decimal number at SI (as number32); CF if over 16
; bits as well
number16:
        call number32
        jc .r
        test dx, dx
        jz .r
        stc
.r:     ret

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
start:  dd 0
stop:   dd 0
elapsed: dd 0
num:    times 3 dw 0
rsec:   dw 0
rcnt:   dw 0
pkt:    times 10 db 0
s_calc: db '/calc'
s_drv:  db 'A: $'
s_secs: db ' sectors, $'
s_pass: db ' pass, $'
s_passes: db ' passes, $'
s_ticks: db ' ticks ($'
s_sec:  db ' s), $'
s_kbs:  db ' KB/s', 13, 10, '$'
s_err:  db 'error AT $'
s_code: db ' CODE $'
s_nl:   db 13, 10, '$'
s_usage: db 'usage: VFDBENCH d: [passes, 1 to 65535]', 13, 10, '$'
s_err1: db 'error: $'
s_nomem: db 'not enough memory$'
s_nodrv: db ' is not a drive DOS has$'
s_baddpb: db "'s drive parameters are not usable$"
s_has:  db ' has $'
s_secsz: db '-byte sectors (VFDBENCH reads 512-byte ones)', 13, 10, '$'

        align 2
        times 512 db 0
stacktop:
theend:
PROGPARAS equ (theend - $$ + 100h + 15) >> 4
