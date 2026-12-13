; fg.asm - FG.COM: a foreground program for the chooser's tests
;
; A test helper, never part of VFD.  It stands for the program running
; when the chooser is used: it waits for a key through INT 16h, as an
; installer asking for the next disk does, and says what it saw.
; Before waiting it writes a marker line to the debug port (E9h, QEMU's
; -debugcon), so that the test harness knows when to send keys.
;
;   FG WAIT marker    (INT 16h AH=10h, which returns every key) fill
;                     the screen (all 32K of B800h: every page) with
;                     a pattern
;                     and put the cursor at row 5, column 7, with a
;                     shape of its own; wait for a key; then say "key
;                     XX" (its scan code), and whether the screen,
;                     the cursor's position and shape (on the active
;                     page), the video state (mode, columns, page size
;                     and start, page, rows) and the keyboard's toggles
;                     are as they were
;   FG INST marker    an installer: say what A:\DISK.ID holds, wait as
;                     WAIT does, then say what A:\DISK.ID holds now
;   FG NARROW marker  as WAIT, with the BIOS data area saying the
;   FG SHORT marker   screen is narrower (39 columns) or shorter (16
;   FG OFFSET marker  rows) than the chooser, or the page starting too
;   FG PAGE marker    near the end of video memory (7062h), or page 8,
;                     while it waits (put back before it says anything)
;   FG BDA marker [M7] addr=value ...
;                     as WAIT, with the BIOS data area (segment 0) at
;                     each hex addr made value (a byte if value has two
;                     digits or fewer, else a word) while it waits;
;                     with M7, in video mode 7 (B000h) instead of 3
;                     M1: mode 1 (40 columns); P1: page 1 active;
;                     R50: 50 rows (mode 3, the 8x8 font)
;   FG AHEAD marker   the marker; 3 seconds without reading the
;                     keyboard; then read three keys: "keys XX XX XX"
;   FG RING marker D|K start end head tail
;                     as WAIT, with the BIOS's keyboard buffer made
;                     another while the hotkey is pressed: "ring kept"
;                     if nothing changed (D) or the keys are as they
;                     were (K); see RING below
;   FG TEAR marker n  keys typed ahead, then the hotkey; n keys put in
;                     the buffer as the chooser closes: "keys XX ...",
;                     "teardown saw N keys"
;   FG LOCKS marker   as WAIT, then keys until Esc: each one's AX, the
;                     toggles and whether the BIOS's lights agree
;   FG KEYS marker    read 8 keys, 4 with INT 16h AH=10h and 4 with
;                     AH=00h, with known registers and flags (CF PF AF
;                     ZF SF OF): for each, "10h: AX flags F, registers
;                     kept" (F the flags returned, OF DF SF ZF AF PF CF)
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
        cmp al, 13
        je .norest
        mov [rest], si                  ; what follows the marker
.norest:
        mov di, [cmd]
        mov ax, [di]
        cmp ax, 'WA'
        je wait_
        cmp ax, 'IN'
        je inst
        cmp ax, 'GR'
        je graph
        cmp ax, 'KE'
        je keys
        cmp ax, 'BD'
        je bda
        cmp ax, 'AH'
        je ahead
        cmp ax, 'RI'
        je ring
        cmp ax, 'TE'
        je tear
        cmp ax, 'LO'
        je locks
        mov bx, 044Ah                   ; NARROW: 39 columns
        mov cx, 39
        cmp ax, 'NA'
        je geom
        mov bx, 0484h                   ; SHORT: 16 rows
        mov cx, 15
        cmp ax, 'SH'
        je geom
        mov bx, 044Eh                   ; OFFSET
        mov cx, 7062h
        cmp ax, 'OF'
        je geom
        mov bx, 0462h                   ; PAGE 8
        mov cx, 8
        cmp ax, 'PA'
        je geom
        mov dx, s_usage
        jmp die

; ---- WAIT -------------------------------------------------------------
wait_:  call waitkey
        jmp ok

; ---- NARROW, SHORT, OFFSET, PAGE: BX the BIOS data's address (a byte
; at 462h and 484h, else a word), CX the value for the wait
geom:   mov [gaddr], bx
        mov [gval], cx
        mov word [prewait], gset
        mov word [postwait], gput
        call waitkey
        jmp ok
gset:   xor ax, ax
        mov es, ax
        mov bx, [gaddr]
        mov ax, [es:bx]
        mov [gold], ax
        mov ax, [gval]
        cmp bx, 0462h
        je .b
        cmp bx, 0484h
        je .b
        mov [es:bx], ax
        ret
.b:     mov [es:bx], al
        ret
gput:   xor ax, ax
        mov es, ax
        mov bx, [gaddr]
        mov ax, [gold]
        mov [es:bx], ax
nop_:   ret

; ---- BDA --------------------------------------------------------------
bda:    mov si, [rest]
        test si, si
        jz .go
.tok:   call skip
        lodsb
        cmp al, 13
        je .go
        cmp al, 0
        je .go
        and al, 0DFh
        cmp al, 'M'                     ; M7, M1
        jne .pg
        lodsb
        mov byte [vreset], 1
        cmp al, '1'
        je .m1
        mov ax, 0007h
        int 10h
        mov word [vseg], 0B000h
        jmp .tok
.m1:    mov ax, 0001h
        int 10h
        jmp .tok
.pg:    cmp al, 'P'                     ; P1: page 1 active
        jne .r50
        lodsb
        mov ax, 0501h
        int 10h
        mov byte [vreset], 1
        jmp .tok
.r50:   cmp al, 'R'                     ; R50: 50 rows (the 8x8 font)
        jne .ent
        lodsw
        mov ax, 1112h
        xor bl, bl
        int 10h
        mov byte [vreset], 1
        jmp .tok
.ent:   dec si
        call hexw                       ; addr
        mov bx, [nent]
        shl bx, 1
        mov [eaddr + bx], ax
        lodsb                           ; '='
        call hexw
        mov [eval + bx], ax
        mov al, 2
        cmp cl, 2
        ja .w
        mov al, 1
.w:     shr bx, 1
        mov [esize + bx], al
        inc word [nent]
        jmp .tok
.go:    mov word [prewait], eset
        mov word [postwait], eput
        call waitkey
        cmp byte [vreset], 0
        je .ok
        mov ax, 0003h                   ; back to mode 3, page 0
        int 10h
.ok:    jmp ok

; hexw: hex digits at SI -> AX, CL = how many
hexw:   xor ax, ax
        xor cl, cl
.l:     mov dl, [si]
        sub dl, '0'
        cmp dl, 9
        jbe .d
        and dl, 0DFh
        sub dl, 'A' - '0' - 10
        cmp dl, 10
        jb .e
        cmp dl, 15
        ja .e
.d:     push cx
        mov cl, 4
        shl ax, cl
        pop cx
        or al, dl
        inc cl
        inc si
        jmp .l
.e:     ret

eset:   xor ax, ax
        mov es, ax
        xor bx, bx
.l:     cmp bx, [nent]
        jae .r
        mov di, bx
        shl di, 1
        mov si, [eaddr + di]
        mov ax, [es:si]
        mov [eold + di], ax
        mov ax, [eval + di]
        cmp byte [esize + bx], 1
        je .b
        mov [es:si], ax
        jmp .n
.b:     mov [es:si], al
.n:     inc bx
        jmp .l
.r:     ret
eput:   xor ax, ax                      ; last first
        mov es, ax
        mov bx, [nent]
.l:     test bx, bx
        jz .r
        dec bx
        mov di, bx
        shl di, 1
        mov si, [eaddr + di]
        mov ax, [eold + di]
        mov [es:si], ax
        jmp .l
.r:     ret

; ---- AHEAD ------------------------------------------------------------
; keys typed ahead: the marker; 3 seconds without reading the keyboard
; (keys typed meanwhile wait in the BIOS's buffer); then read three
; keys (AH=10h): "keys XX XX XX", their scan codes
ahead:  call marker
        xor ax, ax
        mov es, ax
        mov bx, [es:46Ch]
.spin:  mov ax, [es:46Ch]
        sub ax, bx
        cmp ax, 55
        jb .spin
        mov dx, s_keys
        call putsn
        mov cx, 3
.k:     push cx
        mov ah, 10h
        int 16h
        mov al, ah
        call puthex2
        mov dl, ' '
        mov ah, 2
        int 21h
        pop cx
        loop .k
        call nl
        jmp ok

; ---- RING -------------------------------------------------------------
; FG RING marker D|K start end head tail: the BIOS's keyboard buffer
; made another (BDA 480h, 482h, 41Ah, 41Ch; hex offsets in 40h, "+" for
; one in the shell's PSP, 80h to FFh, idle meanwhile: FG's own memory
; is beyond 40h's reach; kept and put back) while the hotkey opens the chooser, or
; not.  As WAIT, but after the marker: 3 seconds (the hotkey typed
; meanwhile), then that buffer, filled with known words (as is the
; PC's, 41Eh to 43Dh), and an INT 16h AH=01h (the chooser opens there,
; or does not), then the buffer as it was before the key is read.  Says
; "ring kept" if nothing changed meanwhile in the BIOS data (400h to
; 4FFh, but the timer's count and the floppy motor's) or that area:
; D, every byte; K (a buffer VFD can use, the chooser opening: keys go
; through it), but the free places in the buffer.
ring:   mov si, [rest]
        call skip
        lodsb
        and al, 0DFh
        mov [rmode], al
        push cs
        pop es
        mov ax, [16h]                   ; the area: the parent's (the
        sub ax, 40h                     ; shell's) PSP, 80h to FFh, in
        jb .hi                          ; 40h
        cmp ax, 1000h
        jae .hi
        mov cl, 4
        shl ax, cl
        add ax, 80h
        jc .hi
        mov [rbase], ax
        add ax, 128
        jnc .lo
.hi:    mov dx, s_rhigh
        jmp die
.lo:
        mov di, rset
        mov cx, 4
.v:     push cx
        call skip
        xor bx, bx
        cmp byte [si], '+'
        jne .h
        inc si
        mov bx, [rbase]
.h:     call hexw
        add ax, bx
        stosw
        pop cx
        loop .v
        mov word [prekey], ringgo
        call waitkey
        mov dx, s_rkept
        cmp byte [rbad], 0
        je .p
        mov dx, s_rchg
        call putsn
        mov ax, [rwhere]
        push ax
        mov al, ah
        call puthex2
        pop ax
        call puthex2
        call nl
        jmp ok
.p:     call puts
        jmp ok

ringgo: xor ax, ax                      ; 3 seconds: the hotkey
        mov es, ax
        mov bx, [es:46Ch]
.spin:  mov ax, [es:46Ch]
        sub ax, bx
        cmp ax, 55
        jb .spin
        mov ax, 40h
        mov es, ax
        cli
        mov si, 1Ah                     ; the buffer's state now
        mov di, rold
        call rst4
        mov si, 1Eh
        mov di, rpc
        mov cx, 16
.sv:    mov ax, [es:si]
        mov [di], ax
        add si, 2
        add di, 2
        loop .sv
        mov si, [rbase]                 ; the area, kept
        mov di, rsave
        mov cx, 64
.sa:    mov ax, [es:si]
        mov [di], ax
        add si, 2
        add di, 2
        loop .sa
        mov di, [rbase]                 ; known words: in the area,
        mov cx, 64                      ; then in the PC's buffer
        mov ax, 5A00h
.f1:    stosw
        inc ax
        loop .f1
        mov di, 1Eh
        mov cx, 16
.f2:    stosw
        inc ax
        loop .f2
        mov ax, [rset]                  ; the buffer given
        mov [es:80h], ax
        mov ax, [rset + 2]
        mov [es:82h], ax
        mov ax, [rset + 4]
        mov [es:1Ah], ax
        mov ax, [rset + 6]
        mov [es:1Ch], ax
        push ds                         ; what is there
        push es
        pop ds
        push cs
        pop es
        xor si, si
        mov di, rsnap
        mov cx, 128
        rep movsw
        mov si, [cs:rbase]
        mov cx, 64
        rep movsw
        pop ds
        sti
        mov ah, 01h                     ; the chooser, or not
        int 16h
        cli
        push ds                         ; what is there now
        mov ax, 40h
        mov ds, ax
        push cs
        pop es
        xor si, si
        mov di, rsnap2
        mov cx, 128
        rep movsw
        mov si, [cs:rbase]
        mov cx, 64
        rep movsw
        pop ds
        mov byte [rsnap + 6Ch], 0       ; the timer's count, the motor's
        mov byte [rsnap + 6Dh], 0
        mov byte [rsnap + 6Eh], 0
        mov byte [rsnap + 6Fh], 0
        mov byte [rsnap + 70h], 0
        mov byte [rsnap + 40h], 0
        mov byte [rsnap2 + 6Ch], 0
        mov byte [rsnap2 + 6Dh], 0
        mov byte [rsnap2 + 6Eh], 0
        mov byte [rsnap2 + 6Fh], 0
        mov byte [rsnap2 + 70h], 0
        mov byte [rsnap2 + 40h], 0
        cmp byte [rmode], 'K'           ; K: the keys in order, from
        jne .cmp                        ; head to tail, wherever they
        mov si, [rset + 4]              ; now are; then the buffer and
        mov di, [rsnap2 + 1Ah]          ; its head and tail not compared
        mov cx, 64                      ; (a guard)
.lq:    cmp si, [rset + 6]
        je .lend
        cmp di, [rsnap2 + 1Ch]
        je .lbad
        call ridx
        mov ax, [rsnap + bx]
        xchg si, di
        call ridx
        xchg si, di
        cmp ax, [rsnap2 + bx]
        jne .lbad
        call rnext
        xchg si, di
        call rnext
        xchg si, di
        loop .lq
        jmp .lbad
.lend:  cmp di, [rsnap2 + 1Ch]
        je .mask
.lbad:  mov byte [rbad], 1
        mov word [rwhere], 0FFFFh
.mask:  mov si, [rset]
.m:     cmp si, [rset + 2]
        jae .m2
        call ridx
        mov word [rsnap + bx], 0
        mov word [rsnap2 + bx], 0
        add si, 2
        jmp .m
.m2:    mov word [rsnap + 1Ah], 0
        mov word [rsnap + 1Ch], 0
        mov word [rsnap2 + 1Ah], 0
        mov word [rsnap2 + 1Ch], 0
.cmp:   mov si, rsnap
        mov di, rsnap2
        mov cx, 192
        repe cmpsw
        je .same
        cmp byte [rbad], 0
        jne .same
        mov byte [rbad], 1
        sub si, rsnap + 2               ; where (its index in the
        mov [rwhere], si                ; snapshots: 100h on, the area)
.same:  mov ax, 40h                     ; the buffer as it was
        mov es, ax
        mov si, rold
        mov di, 1Ah
        movsw
        movsw
        mov di, 80h
        movsw
        movsw
        mov si, rpc
        mov di, 1Eh
        mov cx, 16
        rep movsw
        mov si, rsave
        mov di, [rbase]
        mov cx, 64
        rep movsw
        push cs
        pop es
        sti
        ret
; ridx: BX, the index in the snapshots of SI (an offset in 40h)
ridx:   mov bx, si
        cmp bx, 100h
        jb .r
        sub bx, [rbase]
        add bx, 256
.r:     ret
; rnext: SI the next place in the buffer given
rnext:  add si, 2
        cmp si, [rset + 2]
        jb .r
        mov si, [rset]
.r:     ret
rst4:   mov ax, [es:si]                 ; head, tail; start, end
        mov [di], ax
        mov ax, [es:si + 2]
        mov [di + 2], ax
        mov ax, [es:80h]
        mov [di + 4], ax
        mov ax, [es:82h]
        mov [di + 6], ax
        ret

; ---- TEAR -------------------------------------------------------------
; FG TEAR marker n: keys typed ahead, and n keys more (B, N, M, ...:
; scan codes 30h on) put in the BIOS's buffer, as a keyboard TSR would,
; while the chooser closes (at its first INT 10h AH=02h inside FG's
; INT 16h call, the cursor put back, the screen already back): the
; marker; 9 seconds without reading the keyboard (keys typed ahead,
; then the hotkey); then read every key: "keys XX ...", and "teardown
; saw N keys" (the keys in the buffer as the chooser closed)
tear:   mov si, [rest]
        call skip
        call hexw
        mov [tn], al
        call marker
        xor ax, ax
        mov es, ax
        mov bx, [es:46Ch]
.spin:  mov ax, [es:46Ch]
        sub ax, bx
        cmp ax, 165
        jb .spin
        mov ax, 3510h
        int 21h
        mov [old10], bx
        mov [old10 + 2], es
        mov ax, 2510h
        mov dx, tear10
        int 21h
        mov byte [intear], 1
        mov ah, 10h
        int 16h
        mov byte [intear], 0
        push ax
        push ds
        mov ax, 2510h
        lds dx, [old10]
        int 21h
        pop ds
        mov dx, s_keys
        call putsn
        pop ax
.k:     mov al, ah
        call puthex2
        mov dl, ' '
        mov ah, 2
        int 21h
        mov ah, 11h
        int 16h
        jz .e
        mov ah, 10h
        int 16h
        jmp .k
.e:     call nl
        mov dx, s_saw
        call putsn
        mov al, [saw]
        call puthex2
        mov dx, s_sawk
        call puts
        jmp ok

tear10: cmp byte [cs:intear], 0
        je .chain
        cmp ah, 02h
        jne .chain
        cmp byte [cs:fired], 0
        jne .chain
        mov byte [cs:fired], 1
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push ds
        mov ax, 40h
        mov ds, ax
        mov bx, [80h]
        mov dx, [82h]
        mov ax, [1Ch]                   ; the keys there: (tail - head)
        sub ax, [1Ah]                   ; / 2, around the end
        jae .n
        add ax, dx
        sub ax, bx
.n:     shr ax, 1
        mov [cs:saw], al
        mov cl, [cs:tn]
        mov ax, 3062h                   ; B
.put:   test cl, cl
        jz .d
        mov di, [1Ch]
        mov si, di
        add si, 2
        cmp si, dx
        jb .w
        mov si, bx
.w:     cmp si, [1Ah]                   ; full: the BIOS would beep
        je .d
        mov [di], ax
        mov [1Ch], si
        inc ah
        dec cl
        jmp .put
.d:     pop ds
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
.chain: jmp far [cs:old10]

; ---- LOCKS ------------------------------------------------------------
; FG LOCKS marker: as WAIT; then keys until Esc, each "XXXX TT lights
; agree" (AX from INT 16h AH=10h; the toggles, BDA 417h bits 4 to 7; and
; whether the BIOS's record of the lights, 497h bits 0 to 2, agrees)
locks:  call waitkey
        call lights
.k:     mov ah, 10h
        int 16h
        push ax
        mov al, ah
        call puthex2
        pop ax
        push ax
        call puthex2
        mov dl, ' '
        mov ah, 2
        int 21h
        xor ax, ax
        mov es, ax
        mov al, [es:417h]
        and al, 0F0h
        call puthex2
        mov dl, ' '
        mov ah, 2
        int 21h
        call lights
        pop ax
        cmp ah, 01h
        jne .k
        jmp ok
lights: xor ax, ax
        mov es, ax
        mov al, [es:417h]
        mov cl, 4
        shr al, cl
        xor al, [es:497h]
        and al, 7
        mov dx, s_lok
        jz .p
        mov dx, s_lbad
.p:     jmp puts

; ---- KEYS -------------------------------------------------------------
KFLAGS  equ 0AD7h                       ; CF PF AF ZF SF IF OF
keys:   call marker
        mov si, kfns
.k:     lodsb
        cmp al, 0FFh
        je .done
        mov [kfn], al
        push si
        mov ax, KFLAGS
        push ax
        mov ax, 8888h
        push ax
        mov ax, 7777h
        mov es, ax
        mov bx, 1111h
        mov cx, 2222h
        mov dx, 3333h
        mov si, 4444h
        mov di, 5555h
        mov bp, 6666h
        mov ah, [kfn]
        pop ds
        popf
        int 16h
        pushf
        mov byte [cs:kbad], 0
        cmp bx, 1111h
        jne .bad
        cmp cx, 2222h
        jne .bad
        cmp dx, 3333h
        jne .bad
        cmp si, 4444h
        jne .bad
        cmp di, 5555h
        jne .bad
        cmp bp, 6666h
        jne .bad
        mov bx, ds
        cmp bx, 8888h
        jne .bad
        mov bx, es
        cmp bx, 7777h
        je .good
.bad:   mov byte [cs:kbad], 1
.good:  pop word [cs:kfl]
        push cs
        pop ds
        push cs
        pop es
        cld
        mov [kax], ax
        mov al, [kfn]
        call puthex2
        mov dx, s_kh
        call putsn
        mov al, [kax + 1]
        call puthex2
        mov al, [kax]
        call puthex2
        mov dx, s_kfl
        call putsn
        mov ax, [kfl]
        and ax, 0CD5h
        push ax
        mov al, ah
        call puthex2
        pop ax
        call puthex2
        mov dx, s_krk
        cmp byte [kbad], 0
        je .p
        mov dx, s_krc
.p:     call puts
        pop si
        jmp .k
.done:  jmp ok

; waitkey: the pattern, the cursor, the marker; a key; what changed
waitkey:
        mov es, [vseg]
        xor di, di
        mov cx, 16384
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
        mov cx, 16384
        rep movsw
        pop ds
        xor ax, ax                      ; the cursor, on the active page
        mov es, ax
        mov al, [es:462h]
        mov [apage], al
        mov ah, 2
        mov bh, [apage]
        mov dx, 0507h
        int 10h
        mov ah, 1
        mov cx, 0407h
        int 10h
        mov ah, 3
        mov bh, [apage]
        int 10h
        mov [cpos], dx
        mov [cshape], cx
        call [prewait]
        mov di, snap1
        call snap
        call marker
        call [prekey]
        mov ah, 10h                     ; the key (the enhanced read: it
        int 16h                         ; would show a hotkey let through)
        mov [key], ah
        mov di, snap2
        call snap
        call [postwait]
        mov ah, 3                       ; what is there now
        mov bh, [apage]
        int 10h
        mov [cpos2], dx
        mov [cshape2], cx
        mov es, [vseg]
        xor di, di
        mov si, scrbuf
        mov cx, 16384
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
.h:     call puts
        push cs
        pop es
        mov si, snap1                   ; video state: mode, columns,
        mov di, snap2                   ; page size and start, page, rows
        mov cx, 9
        repe cmpsb
        mov dx, s_vskept
        je .v
        mov dx, s_vschg
.v:     call puts
        mov al, [snap1 + 9]
        cmp al, [snap2 + 9]
        mov dx, s_tkept
        je .t
        mov dx, s_tchg
.t:     jmp puts

; snap: the BIOS's video state (449h to 44Fh, 462h, 484h) and the
; keyboard's toggles (417h, bits 4 to 7), to DI (10 bytes)
snap:   push ds
        xor ax, ax
        mov ds, ax
        push cs
        pop es
        mov si, 449h
        mov cx, 7
        rep movsb
        mov al, [462h]
        stosb
        mov al, [484h]
        stosb
        mov al, [417h]
        and al, 0F0h
        stosb
        pop ds
        ret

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
apage:  db 0
vreset: db 0
snap1:  times 10 db 0
snap2:  times 10 db 0
s_vskept: db 'video state kept$'
s_vschg: db 'video state changed$'
s_tkept: db 'toggles kept$'
s_tchg: db 'toggles changed$'
s_keys: db 'keys $'
rest:   dw 0
vseg:   dw 0B800h
nent:   dw 0
eaddr:  times 8 dw 0
eval:   times 8 dw 0
eold:   times 8 dw 0
esize:  times 8 db 0
prewait: dw nop_
prekey: dw nop_
rmode:  db 0
rbad:   db 0
rbase:  dw 0
rset:   times 4 dw 0
rold:   times 4 dw 0
rpc:    times 16 dw 0
tn:     db 0
saw:    db 0
fired:  db 0
intear: db 0
old10:  dd 0
s_rkept: db 'ring kept$'
s_rchg: db 'ring changed at $'
rwhere: dw 0
s_rhigh: db 'fg: loaded too high for RING$'
s_saw:  db 'teardown saw $'
s_sawk: db ' keys$'
s_lok:  db 'lights agree$'
s_lbad: db 'lights disagree$'
rsnap:  times 384 db 0
rsnap2: times 384 db 0
rsave:  times 128 db 0
postwait: dw nop_
gaddr:  dw 0
gval:   dw 0
gold:   dw 0
kfns:   db 10h, 10h, 10h, 10h, 00h, 00h, 00h, 00h, 0FFh
kfn:    db 0
kbad:   db 0
kax:    dw 0
kfl:    dw 0
s_kh:   db 'h: $'
s_kfl:  db ' flags $'
s_krk:  db ', registers kept$'
s_krc:  db ', registers changed$'
key:    db 0
t_mode: db 0
t_scr:  dw 0
cpos:   dw 0
cshape: dw 0
cpos2:  dw 0
cshape2: dw 0
s_usage: db 'fg: WAIT, INST, GRAPH, KEYS, BDA, AHEAD, RING, TEAR, LOCKS, NARROW, SHORT, OFFSET or PAGE and a marker', 13, 10, '$'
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
