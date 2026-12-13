; fg.asm - FG.COM: a foreground program for the chooser's tests
;
; A test helper, never part of VFD.  It stands for the program running
; when the chooser is used: it waits for a key through INT 16h, as an
; installer asking for the next disk does, and says what it saw.
; Before waiting it writes a marker line to the debug port (E9h, QEMU's
; -debugcon), so that the test harness knows when to send keys.
;
;   FG WAIT marker    (INT 16h AH=10h, which returns every key) fill
;                     the screen (page 0, 80x25) with a pattern
;                     and put the cursor at row 5, column 7, with a
;                     shape of its own; wait for a key; then say "key
;                     XX" (its scan code), and whether the screen,
;                     the cursor's position and shape are as they were
;   FG INST marker    an installer: say what A:\DISK.ID holds, wait as
;                     WAIT does, then say what A:\DISK.ID holds now
;   FG GRAPH marker   in video mode 4 (CGA graphics), with a pattern in
;                     video memory: wait for a key; say whether video
;                     memory and the mode are as they were; back to
;                     mode 3
;
; Build: nasm -f bin -o fg.com fg.asm

        cpu 8086
        org 100h

        cld
        mov si, 81h
        call word_
        mov [cmd], di
        call skip
        mov [mark], si                  ; the rest: the marker
.end:   lodsb
        cmp al, 13
        je .cr
        cmp al, ' '
        jne .end
.cr:    mov byte [si - 1], 0
        mov di, [cmd]
        mov ax, [di]
        cmp ax, 'WA'
        je wait_
        cmp ax, 'IN'
        je inst
        cmp ax, 'GR'
        je graph
        mov dx, s_usage
        jmp die

; ---- WAIT -------------------------------------------------------------
wait_:  call waitkey
        jmp ok

; waitkey: the pattern, the cursor, the marker; a key; what changed
waitkey:
        mov ax, 0B800h
        mov es, ax
        xor di, di
        mov cx, 2000
        xor bx, bx
.fill:  mov al, bl                      ; characters '0' to 'o', in
        and al, 3Fh                     ; every colour on green (never
        add al, '0'                     ; the chooser's 70h)
        mov ah, bl
        and ah, 0Fh
        or ah, 20h
        stosw
        inc bx
        loop .fill
        push ds                         ; a copy, to compare
        push es
        pop ds
        push cs
        pop es
        xor si, si
        mov di, scrbuf
        mov cx, 2000
        rep movsw
        pop ds
        mov ah, 2                       ; the cursor
        xor bh, bh
        mov dx, 0507h
        int 10h
        mov ah, 1
        mov cx, 0407h
        int 10h
        mov ah, 3
        xor bh, bh
        int 10h
        mov [cpos], dx
        mov [cshape], cx
        call marker
        mov ah, 10h                     ; the key (the enhanced read: it
        int 16h                         ; would show a hotkey let through)
        mov [key], ah
        mov ah, 3                       ; what is there now
        xor bh, bh
        int 10h
        mov [cpos2], dx
        mov [cshape2], cx
        mov ax, 0B800h
        mov es, ax
        xor di, di
        mov si, scrbuf
        mov cx, 2000
        repe cmpsw
        mov dx, s_skept
        je .s
        mov dx, s_schg
.s:     mov [t_scr], dx
        mov dx, s_key                   ; (the screen is compared before
        call putsn                      ; this, which writes to it)
        mov al, [key]
        call puthex2
        call nl
        mov dx, [t_scr]
        call puts
        mov dx, s_ckept
        mov ax, [cpos]
        cmp ax, [cpos2]
        je .c
        mov dx, s_cchg
.c:     call puts
        mov dx, s_hkept
        mov ax, [cshape]
        cmp ax, [cshape2]
        je .h
        mov dx, s_hchg
.h:     jmp puts

; ---- INST -------------------------------------------------------------
inst:   call readid
        call waitkey
        call readid
        jmp ok

; readid: "read: " and what A:\DISK.ID holds (its first line)
readid: mov dx, s_read
        call putsn
        mov ax, 3D00h
        mov dx, s_id
        int 21h
        jc .err
        mov bx, ax
        mov ah, 3Fh
        mov cx, 40
        mov dx, idbuf
        int 21h
        pushf
        push ax
        mov ah, 3Eh
        int 21h
        pop cx
        popf
        jc .err
        mov si, idbuf
.l:     jcxz .e
        lodsb
        cmp al, ' '
        jb .e
        mov dl, al
        mov ah, 2
        int 21h
        dec cx
        jmp .l
.e:     jmp nl
.err:   mov dx, s_rerr
        jmp puts

; ---- GRAPH ------------------------------------------------------------
graph:  mov ax, 0004h
        int 10h
        mov ax, 0B800h
        mov es, ax
        xor di, di
        mov cx, 8192
        xor bx, bx
.fill:  mov ax, bx
        xor ax, 5A3Ch
        stosw
        inc bx
        loop .fill
        call marker
        xor ah, ah
        int 16h
        mov [key], ah
        push ds
        pop es
        mov ax, 0B800h
        mov ds, ax
        xor si, si
        mov cx, 8192
        xor bx, bx
.cmp:   lodsw
        xor ax, 5A3Ch
        cmp ax, bx
        jne .chg
        inc bx
        loop .cmp
        push es
        pop ds
        mov word [t_scr], s_vkept
        jmp .mode
.chg:   push es
        pop ds
        mov word [t_scr], s_vchg
.mode:  xor ax, ax
        mov es, ax
        mov al, [es:449h]
        mov [t_mode], al
        mov ax, 0003h
        int 10h
        mov dx, s_key
        call putsn
        mov al, [key]
        call puthex2
        call nl
        mov dx, [t_scr]
        call puts
        mov dx, s_mkept
        cmp byte [t_mode], 4
        je .m
        mov dx, s_mchg
.m:     call puts
        jmp ok

; marker: the marker and a newline to port E9h
marker: mov si, [mark]
        mov dx, 0E9h
.l:     lodsb
        test al, al
        jz .nl
        out dx, al
        jmp .l
.nl:    mov al, 10
        out dx, al
        ret

; ----------------------------------------------------------------------
ok:     mov ax, 4C00h
        int 21h
die:    call puts
        mov ax, 4C02h
        int 21h

word_:  call skip
        mov di, si
.l:     lodsb
        cmp al, ' '
        jbe .e
        cmp al, 'a'
        jb .l
        sub byte [si - 1], 20h
        jmp .l
.e:     dec si
        ret
skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret

puts:   call putsn
nl:     mov dx, s_nl
putsn:  mov ah, 9
        int 21h
        ret
puthex2:
        push ax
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
mark:   dw 0
key:    db 0
t_mode: db 0
t_scr:  dw 0
cpos:   dw 0
cshape: dw 0
cpos2:  dw 0
cshape2: dw 0
s_usage: db 'fg: WAIT, INST or GRAPH and a marker', 13, 10, '$'
s_nl:   db 13, 10, '$'
s_key:  db 'key $'
s_skept: db 'screen kept$'
s_schg: db 'screen changed$'
s_ckept: db 'cursor kept$'
s_cchg: db 'cursor moved$'
s_hkept: db 'cursor shape kept$'
s_hchg: db 'cursor shape changed$'
s_read: db 'read: $'
s_rerr: db 'error$'
s_id:   db 'A:\DISK.ID', 0
s_vkept: db 'video kept$'
s_vchg: db 'video changed$'
s_mkept: db 'mode kept$'
s_mchg: db 'mode changed$'
idbuf:  times 40 db 0
scrbuf:
