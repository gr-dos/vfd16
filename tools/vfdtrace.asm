; vfdtrace.asm - VFDTRACE.COM: how does a program reach the floppy?
;
; An investigation tool for vfd16 (design.md, "Direct BIOS access"),
; not part of VFD.  VFD serves DOS's requests for A:/B:; a program that
; calls the BIOS (INT 13h) for the floppy itself goes around it.  Run
; an installer with VFDTRACE resident, and it tells the two apart:
;
;   VFDTRACE ON      go resident and start counting
;   VFDTRACE DUMP    print the counts and the log
;   VFDTRACE CLEAR   zero them
;
; Log entries: B = a direct INT 13h call (with its return address),
; 5 / 6 = INT 25h / 26h, D = an INT 21h file call on A: or B:.
;
; It hooks four interrupts and passes every call on unchanged:
;
;   INT 13h for floppy drives (DL < 80h): counted by function, and by
;     caller.  A call whose return address is in IO.SYS's code segment
;     (the segment of DOS's first block driver) is DOS's own disk access;
;     any other is a direct BIOS call, and is also logged with its
;     registers and return address (the first 32).
;   INT 25h, INT 26h (absolute disk read and write through DOS): counted
;     and logged, with the drive.
;   INT 21h: the file calls that name a path (39h-3Dh, 41h, 43h, 4Eh,
;     56h, 5Bh, 6Ch) or an FCB (0Fh-17h, 21h-24h, 27h, 28h) on A: or B:,
;     explicitly or as the current drive: counted, and the first logged.
;
; Load it last, after any disk cache that hooks INT 13h: it must see
; the calls before anything else does.  8086, DOS 3.0 or later.
;
; Build: nasm -f bin -o vfdtrace.com vfdtrace.asm

        cpu 8086
        org 100h

MPX     equ 0D7h                        ; INT 2Fh multiplex number
LOGMAX  equ 32
ENTSZ   equ 12                          ; type, AH, AL, drive, CX, DX, CS, IP

        jmp main

; ----------------------------------------------------------------------
; resident

old13:  dd 0
old21:  dd 0
old25:  dd 0
old26:  dd 0
old2f:  dd 0
ioseg:  dw 0                            ; IO.SYS's code segment
active: db 1

counts:
c13dos: dw 0, 0, 0                      ; via IO.SYS: read, write, other
c13dir: dw 0, 0, 0                      ; direct: read, write, other
c25:    dw 0
c26:    dw 0
c21ab:  dw 0
nlog:   dw 0
counts_end:
log:    times LOGMAX * ENTSZ db 0

; logrec: append the record in rec (type, AH, AL, DL, CX, DX, CS, IP)
; to the log, if there is room.  Preserves all registers.  Not
; re-entrant: good enough for a diagnostic tool.
rec:    times ENTSZ db 0
logrec: push si
        push di
        push cx
        push ax
        push dx
        mov di, [cs:nlog]
        cmp di, LOGMAX
        jae .full
        inc word [cs:nlog]
        mov ax, ENTSZ
        mul di
        mov di, ax
        add di, log
        mov si, rec
        mov cx, ENTSZ
.c:     mov al, [cs:si]
        mov [cs:di], al
        inc si
        inc di
        loop .c
.full:  pop dx
        pop ax
        pop cx
        pop di
        pop si
        ret

; fill: the caller's AH, AL, DL, CX, DX into rec (type set by caller)
%macro fill 0
        mov [cs:rec + 1], ah
        mov [cs:rec + 2], al
        mov [cs:rec + 3], dl
        mov [cs:rec + 4], cx
        mov [cs:rec + 6], dx
        mov word [cs:rec + 8], 0
        mov word [cs:rec + 10], 0
%endmacro

int13:  cmp byte [cs:active], 0
        je .pass
        test dl, 80h
        jnz .pass
        push bp
        mov bp, sp                      ; [BP+2] IP, [BP+4] CS
        push si
        mov si, 4                       ; other
        cmp ah, 2
        jne .w
        xor si, si                      ; read
.w:     cmp ah, 3
        jne .k
        mov si, 2                       ; write
.k:     push ax
        mov ax, [bp + 4]
        cmp ax, [cs:ioseg]
        pop ax
        jne .direct
        inc word [cs:c13dos + si]
        jmp .done
.direct:
        inc word [cs:c13dir + si]
        mov byte [cs:rec], 'B'
        fill
        mov si, [bp + 4]
        mov [cs:rec + 8], si
        mov si, [bp + 2]
        mov [cs:rec + 10], si
        call logrec
.done:  pop si
        pop bp
.pass:  jmp far [cs:old13]

int25:  cmp byte [cs:active], 0
        je .pass
        inc word [cs:c25]
        mov byte [cs:rec], '5'
        fill
        call logrec
.pass:  jmp far [cs:old25]

int26:  cmp byte [cs:active], 0
        je .pass
        inc word [cs:c26]
        mov byte [cs:rec], '6'
        fill
        call logrec
.pass:  jmp far [cs:old26]

; INT 21h: AH in the path or FCB sets, on A: or B:
int21:  cmp byte [cs:active], 0
        je .pass
        cmp ah, 0Eh                     ; select disk: remember it
        jne .look
        mov [cs:curdrv], dl
        jmp .pass
.look:  push ax
        push bx
        push si
        mov bx, pathfns
.p:     mov al, [cs:bx]
        test al, al
        jz .fcbs
        inc bx
        cmp al, ah
        jne .p
        cmp ah, 6Ch                     ; DS:SI, else DS:DX
        je .path
        mov si, dx
.path:  mov al, [si + 1]
        cmp al, ':'
        jne .cur
        mov al, [si]
        or al, 20h
        sub al, 'a'                     ; 0 = A:
        jmp .drv
.fcbs:  mov bx, fcbfns
.f:     mov al, [cs:bx]
        test al, al
        jz .out
        inc bx
        cmp al, ah
        jne .f
        mov si, dx
        mov al, [si]
        cmp al, 0FFh                    ; extended FCB
        jne .fd
        mov al, [si + 7]
.fd:    test al, al
        jz .cur
        dec al                          ; 1 = A: -> 0
        jmp .drv
.cur:   mov al, [cs:curdrv]             ; the default drive, as last seen
.drv:   cmp al, 2
        jae .out
        inc word [cs:c21ab]
        pop si
        pop bx
        pop ax
        mov byte [cs:rec], 'D'
        fill
        call logrec
        jmp .pass
.out:   pop si
        pop bx
        pop ax
.pass:  jmp far [cs:old21]

curdrv: db 2

pathfns: db 39h, 3Ah, 3Bh, 3Ch, 3Dh, 41h, 43h, 4Eh, 56h, 5Bh, 6Ch, 0
fcbfns:  db 0Fh, 10h, 11h, 12h, 13h, 14h, 15h, 16h, 17h
         db 21h, 22h, 23h, 24h, 27h, 28h, 0

int2f:  cmp ah, MPX
        jne .chain
        mov al, 0FFh
        mov bx, 'VT'
        push cs
        pop es
        iret
.chain: jmp far [cs:old2f]

resident_end:

; ----------------------------------------------------------------------
; transient

main:   cld
        mov ah, 19h                     ; the current drive now
        int 21h
        mov [curdrv], al
        mov si, 81h
.sk:    lodsb
        cmp al, ' '
        je .sk
        or al, 20h
        mov [cmd], al
        mov ax, MPX << 8
        xor bx, bx
        int 2Fh
        cmp al, 0FFh
        jne .notin
        cmp bx, 'VT'
        jne .notin
        mov [res], es
        mov byte [inst], 1
.notin: mov al, [cmd]
        cmp al, 'o'
        je on
        cmp al, 'd'
        je dump
        cmp al, 'c'
        je clear
        mov dx, s_usage
        mov ah, 9
        int 21h
        mov ax, 4C01h
        int 21h

on:     cmp byte [inst], 0
        je .go
        mov dx, s_already
        mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h
.go:    mov ah, 30h                     ; dpb_driver_addr: 13h on DOS 4+
        int 21h
        mov si, 13h
        cmp al, 4
        jae .d4
        mov si, 12h
.d4:    mov ah, 52h                     ; IO.SYS: the first DPB's driver
        int 21h
        les bx, [es:bx]
        mov ax, [es:bx + si + 2]
        mov [ioseg], ax
        push cs
        pop es
%macro hook 2                           ; vector, save
        mov ax, 3500h + %1
        int 21h
        mov [%2], bx
        mov [%2 + 2], es
%endmacro
        hook 13h, old13
        hook 21h, old21
        hook 25h, old25
        hook 26h, old26
        hook 2Fh, old2f
        mov ax, 2513h
        mov dx, int13
        int 21h
        mov ax, 2525h
        mov dx, int25
        int 21h
        mov ax, 2526h
        mov dx, int26
        int 21h
        mov ax, 252Fh
        mov dx, int2f
        int 21h
        mov ax, 2521h
        mov dx, int21
        int 21h
        mov dx, s_on
        mov ah, 9
        int 21h
        mov es, [2Ch]
        mov ah, 49h
        int 21h
        mov dx, (resident_end - $$ + 100h + 15) >> 4
        mov ax, 3100h
        int 21h

clear:  call need
        mov es, [res]
        mov di, counts
        mov cx, counts_end - counts
        xor al, al
        cli
        rep stosb
        sti
        mov dx, s_cleared
        mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h

dump:   call need
        push ds                         ; copy the counts and log here,
        mov es, [res]                   ; with counting paused
        mov byte [es:active], 0
        push es
        pop ds
        push cs
        pop es
        mov si, counts
        mov di, si
        mov cx, log + LOGMAX * ENTSZ - counts
        rep movsb
        pop ds
        mov dx, s_13dos
        mov si, c13dos
        call three
        mov dx, s_13dir
        mov si, c13dir
        call three
        mov dx, s_25
        call str
        mov ax, [c25]
        call dec
        mov dx, s_26
        call str
        mov ax, [c26]
        call dec
        mov dx, s_21
        call str
        mov ax, [c21ab]
        call dec
        mov dx, s_nl
        call str
        mov dx, s_log
        call str
        mov ax, [nlog]
        call dec
        mov dx, s_nl
        call str
        mov si, log
        mov cx, [nlog]
        jcxz .end
.ent:   push cx
        mov dx, s_ind
        call str
        mov dl, [si]                    ; B, A or D
        mov ah, 2
        int 21h
        mov dx, s_ah
        call str
        mov al, [si + 1]
        call hex2
        mov dx, s_al
        call str
        mov al, [si + 2]
        call hex2
        mov dx, s_dl
        call str
        mov al, [si + 3]
        call hex2
        mov dx, s_cx
        call str
        mov ax, [si + 4]
        call hex4
        mov dx, s_dx
        call str
        mov ax, [si + 6]
        call hex4
        cmp byte [si], 'B'
        jne .nl
        mov dx, s_from
        call str
        mov ax, [si + 8]
        call hex4
        mov dl, ':'
        mov ah, 2
        int 21h
        mov ax, [si + 10]
        call hex4
.nl:    mov dx, s_nl
        call str
        add si, ENTSZ
        pop cx
        loop .ent
.end:   mov es, [res]
        mov byte [es:active], 1
        mov ax, 4C00h
        int 21h

need:   cmp byte [inst], 0
        jne .ok
        mov dx, s_notin
        mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h
.ok:    ret

; three: label DX, then "read N write N other N" from SI
three:  call str
        mov dx, s_read
        call str
        mov ax, [si]
        call dec
        mov dx, s_write
        call str
        mov ax, [si + 2]
        call dec
        mov dx, s_other
        call str
        mov ax, [si + 4]
        call dec
        mov dx, s_nl
        jmp str

str:    push ax
        mov ah, 9
        int 21h
        pop ax
        ret

dec:    push bx
        push cx
        push dx
        mov bx, 10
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
        pop dx
        pop cx
        pop bx
        ret

hex4:   push ax
        mov al, ah
        call hex2
        pop ax
hex2:   push ax
        mov cl, 4
        shr al, cl
        call .n
        pop ax
.n:     push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 7
.p:     mov dl, al
        mov ah, 2
        int 21h
        pop ax
        ret

s_usage:   db 'Usage: VFDTRACE ON | DUMP | CLEAR', 13, 10, '$'
s_on:      db 'VFDTRACE on', 13, 10, '$'
s_already: db 'VFDTRACE already on', 13, 10, '$'
s_notin:   db 'VFDTRACE is not on', 13, 10, '$'
s_cleared: db 'VFDTRACE cleared', 13, 10, '$'
s_13dos:   db 'INT 13h floppy, from IO.SYS:$'
s_13dir:   db 'INT 13h floppy, direct:$'
s_read:    db ' read $'
s_write:   db ' write $'
s_other:   db ' other $'
s_25:      db 'INT 25h $'
s_26:      db ' INT 26h $'
s_21:      db ' INT 21h on A:/B: $'
s_log:     db 'log $'
s_ind:     db '  $'
s_ah:      db ' AH=$'
s_al:      db ' AL=$'
s_dl:      db ' DL=$'
s_cx:      db ' CX=$'
s_dx:      db ' DX=$'
s_from:    db ' from $'
s_nl:      db 13, 10, '$'

cmd:    db 0
inst:   db 0
res:    dw 0
