; vfdx.asm - VFDX.COM: exercise VFD's insertion calls and safe point
;
; A test helper, never part of VFD.  It drives VFD's INT 2Fh calls
; (AX=D601h insert, D602h cancel, D603h query) and VFD's safe point (the
; entry of an INT 21h call with DOS idle) directly, and prints what it
; saw, one fact a line, for the tests to check.  INT 21h AH=0Bh (check
; keyboard) is the "DOS call" used to offer VFD a safe point: it changes
; nothing.  FAULT (loaded before VFD) records the flags each AH=0Bh call
; reaches it with (INT 2Fh AX=D701h).
;
;   VFDX FLAGS d: image      insert with DF and every arithmetic flag
;                            set: are the caller's flags and registers
;                            kept, and are the flags passed on to DOS
;                            (FAULT) as they came, when VFD's safe point
;                            runs and when it does not?
;   VFDX CANCEL d: a e: b    insert a in d:, cancel it, insert b in e:
;                            at once: is e: accepted, and only b put in?
;   VFDX GATES d: image      insert, then offer a safe point with InDOS
;                            set, with the critical error flag set, and
;                            from inside a BIOS disk call (FAULT 512):
;                            deferred each time?  Then with none: put in
;                            once, and not again?
;   VFDX DRIVER d: image     during an INT 25h read of d:, from INT 13h,
;                            insert, and offer a safe point with InDOS
;                            made 0 meanwhile, so that only "VFD's
;                            driver is busy" stands in the way: deferred?
;   VFDX RUNNING d: a e: b   while a goes into d: (from INT 13h with
;                            InDOS 0, inside the safe point), ask for b
;                            in e:: refused as busy?
;   VFDX COMMAND d: image    stay resident; at the next VFD command's
;                            installation check (INT 2Fh AX=D600h), ask
;                            for image in d:, so that it is pending
;                            while that command runs
;   VFDX NEST d:             during an INT 25h read of d:, from INT 13h,
;                            a request of its own to d:'s driver (READ
;                            of sector 0): refused, "not ready", while
;                            the first goes on?  Prints "inner STATUS"
;                            (hex), "outer CF" and "same N" (1: the
;                            first's sector as read again after)
;   VFDX STATE d: a b        the caller's PSP, extended error and INT 23h
;                            and 24h, before and after a safe point that
;                            puts a in (and b, which is refused), and
;                            with nothing pending
;
; Build: nasm -f bin -o vfdx.com vfdx.asm

        cpu 8086
        org 100h

        jmp main

old13:  dd 0
old2f:  dd 0
mode13: db 0                            ; 1 DRIVER, 2 RUNNING, 3 NEST
done13: db 0
indosp: dd 0
; the INT 13h hook's record
r_q1:   dw 0                            ; VFD's query: AX
r_q2:   dw 0                            ; and CX (insertions)
r_q3:   dw 0
r_nest: dw 0FFFFh                       ; NEST: the inner request's status
nrq:    times 1Eh db 0                  ; and the request
nstrat: dd 0
nintr:  dd 0
r_indos: db 0
r_ask:  db 0FFh
armed2f: db 0
drv1:   db 0
drv2:   db 0
path1:  times 80 db 0
path2:  times 80 db 0

; query: VFD's state of drive BL -> AX, CX (INT 2Fh AX=D603h)
query:  push bx
        mov ax, 0D603h
        int 2Fh
        pop bx
        ret

int13:  cmp byte [cs:mode13], 0
        je .chain
        cmp byte [cs:done13], 0
        jne .chain
        push ax
        push bx
        push cx
        push si
        push di
        push ds
        push es
        push cs
        pop ds
        les di, [indosp]
        cmp byte [mode13], 3
        je .nest
        cmp byte [mode13], 1
        jne .run
        ; DRIVER: VFD's driver is busy (INT 25h on d:); ask, then offer
        ; a safe point with InDOS 0
        mov bl, [drv1]
        call query
        test ah, 8
        jz .out                         ; not inside VFD's request yet
        mov byte [done13], 1
        mov al, [es:di]
        mov [r_indos], al
        mov bl, [drv1]
        mov si, path1
        mov ax, 0D601h
        int 2Fh
        mov [r_ask], al
        mov al, [es:di]
        mov byte [es:di], 0
        push ax
        mov ah, 0Bh
        int 21h
        pop ax
        mov [es:di], al
        mov bl, [drv1]
        call query
        mov [r_q1], ax
        mov [r_q2], cx
        jmp .out
.run:   ; RUNNING: an insertion is going in, and InDOS is 0 (VFD reading
        ; the host itself): ask for another
        mov bl, [drv1]
        call query
        test ah, 4
        jz .out
        cmp byte [es:di], 0
        jne .out
        mov byte [done13], 1
        mov bl, [drv2]
        mov si, path2
        mov ax, 0D601h
        int 2Fh
        mov [r_ask], al
        mov ah, 0Bh
        int 21h
        mov bl, [drv2]
        call query
        mov [r_q1], ax
        mov [r_q2], cx
        jmp .out
.nest:  ; NEST: inside VFD's request, one more to its driver
        mov bl, [drv1]
        call query
        test ah, 8
        jz .out
        mov byte [done13], 1
        push cs
        pop es
        mov bx, nrq
        call far [nstrat]
        call far [nintr]
        mov ax, [nrq + 3]
        mov [r_nest], ax
.out:   pop es
        pop ds
        pop di
        pop si
        pop cx
        pop bx
        pop ax
.chain: jmp far [cs:old13]

; COMMAND: after the next VFD installation check, ask for path1
int2f:  cmp ax, 0D600h
        jne .chain
        cmp byte [cs:armed2f], 0
        je .chain
        mov byte [cs:armed2f], 0
        pushf
        call far [cs:old2f]
        push ax
        push bx
        push si
        push ds
        push cs
        pop ds
        mov bl, [drv1]
        mov si, path1
        mov ax, 0D601h
        int 2Fh
        pop ds
        pop si
        pop bx
        pop ax
        iret
.chain: jmp far [cs:old2f]

resident_end:

; ----------------------------------------------------------------------

main:   cld
        mov si, 81h
        call word_
        mov [cmd], di
        call drivearg
        mov [drv1], al
        mov di, path1
        call patharg
        call skip
        cmp byte [si], 13
        je .one
        call drivearg
        mov [drv2], al
        mov di, path2
        call patharg
.one:   mov di, [cmd]
        mov ax, [di]
        cmp ax, 'FL'
        je flags
        cmp ax, 'CA'
        je cancel
        cmp ax, 'GA'
        je gates
        cmp ax, 'DR'
        je driver
        cmp ax, 'RU'
        je running
        cmp ax, 'CO'
        je command
        cmp ax, 'ST'
        je state
        cmp ax, 'NE'
        je nest
        mov dx, s_usage
        jmp die

; ---- FLAGS ------------------------------------------------------------
; the flags set: CF PF AF ZF SF IF DF OF (TF clear)
FLAGSET equ 0ED5h

; nothing calls DOS between the insertion and the first AH=0Bh, which
; is VFD's safe point; the results are printed after
flags:  mov bl, [drv1]
        mov si, path1
        mov bp, 1234h
        mov cx, 5678h
        mov dx, 9ABCh
        mov di, 0DEF0h
        mov ax, FLAGSET
        push ax
        mov ax, 0D601h
        popf
        int 2Fh
        pushf
        mov [t_al], al
        mov [r_bp], bp
        mov [r_cx], cx
        mov [r_dx], dx
        mov [r_si], si
        mov [r_di], di
        mov [r_bl], bl
        mov [r_ds], ds
        pop ax
        cld
        mov [t_fl], ax
        mov bl, [drv1]
        call query
        mov [t_q], ah
        mov [t_cnt], cx
        call down                       ; VFD's safe point
        mov [t_d1], ax
        sbb al, al
        mov [t_d1c], al
        mov bl, [drv1]
        call query
        mov [t_q2], ah
        sub cx, [t_cnt]
        mov [t_n], cx
        call down                       ; nothing pending
        mov [t_d2], ax
        sbb al, al
        mov [t_d2c], al
        ; the results
        mov dx, s_insert
        mov al, [t_al]
        call putal
        mov dx, s_flkept
        mov ax, [t_fl]
        and ax, FLAGSET
        cmp ax, FLAGSET
        je .f1
        mov dx, s_flchg
.f1:    call puts
        mov dx, s_rgchg
        cmp word [r_bp], 1234h
        jne .r
        cmp word [r_cx], 5678h
        jne .r
        cmp word [r_dx], 9ABCh
        jne .r
        cmp word [r_si], path1
        jne .r
        cmp word [r_di], 0DEF0h
        jne .r
        mov al, [drv1]
        cmp [r_bl], al
        jne .r
        mov ax, cs
        cmp [r_ds], ax
        jne .r
        mov dx, s_rgkept
.r:     call puts
        mov dx, s_pend
        mov al, [t_q]
        and al, 1
        call putal
        mov dx, s_down1
        call putsn
        mov ax, [t_d1]
        mov cl, [t_d1c]
        call putfl
        mov dx, s_pendafter
        mov al, [t_q2]
        and al, 1
        call putal
        mov dx, s_count
        mov ax, [t_n]
        call putax
        mov dx, s_down2
        call putsn
        mov ax, [t_d2]
        mov cl, [t_d2c]
        call putfl
        jmp ok

; down: INT 21h AH=0Bh with FLAGSET; AX = the flags FAULT saw, and CF
; if FAULT saw no call
down:   mov ax, 0D701h
        int 2Fh
        mov [t_cnt], cx
        mov ax, FLAGSET
        push ax
        mov ah, 0Bh
        popf
        int 21h
        cld
        mov ax, 0D701h
        int 2Fh
        cmp cx, [t_cnt]
        je .none
        mov ax, bx
        clc
        ret
.none:  stc
        ret

; putfl: "passed on" if AX (FAULT's record) has FLAGSET's flags, else
; "changed XXXX"; CL nonzero: FAULT saw no call
putfl:  test cl, cl
        jnz .none
        and ax, FLAGSET & ~200h         ; (INT clears IF on its way)
        cmp ax, FLAGSET & ~200h
        jne .chg
        mov dx, s_kept
        jmp puts
.chg:   push ax
        mov dx, s_chg
        call putsn
        pop ax
        call puthex
        jmp nl
.none:  mov dx, s_nofault
        jmp puts

; ---- CANCEL -----------------------------------------------------------
; no DOS call until the AH=0Bh safe point; the results are printed after
cancel: mov bl, [drv1]
        call query
        mov [t_cnt], cx
        mov bl, [drv1]
        mov si, path1
        mov ax, 0D601h
        int 2Fh
        mov [g_a1], al
        mov bl, [drv1]
        mov ax, 0D602h
        int 2Fh
        mov [g_c], al
        mov bl, [drv2]
        mov si, path2
        mov ax, 0D601h
        int 2Fh
        mov [g_a2], al
        mov bl, [drv1]
        call query
        mov [g_p1], ah
        mov bl, [drv2]
        call query
        mov [g_p2], ah
        mov ah, 0Bh                     ; the safe point
        int 21h
        mov bl, [drv2]
        call query
        mov [g_q2], ah
        mov bl, [drv1]
        call query
        mov [g_q1], ah
        sub cx, [t_cnt]
        mov [t_n], cx
        mov dx, s_ask1
        mov al, [g_a1]
        call putal
        mov dx, s_cancel
        mov al, [g_c]
        call putal
        mov dx, s_ask2
        mov al, [g_a2]
        call putal
        mov dx, s_pend1
        mov al, [g_p1]
        and al, 1
        call putal
        mov dx, s_pend2
        mov al, [g_p2]
        and al, 1
        call putal
        mov dx, s_in2
        mov al, [g_q2]
        shr al, 1
        and al, 1
        call putal
        mov dx, s_pend1
        mov al, [g_q1]
        and al, 1
        call putal
        mov dx, s_count
        mov ax, [t_n]
        call putax
        jmp ok

; ---- GATES ------------------------------------------------------------
; no DOS call but the AH=0Bh ones under test until the end; each gate's
; result (pending, insertions so far) goes in g_res
gates:  mov ah, 34h                     ; InDOS (before anything pends)
        int 21h
        mov [indosp], bx
        mov [indosp + 2], es
        mov bl, [drv1]
        call query
        mov [t_cnt], cx
        mov bl, [drv1]
        mov si, path1
        mov ax, 0D601h
        int 2Fh
        mov [g_a1], al
        mov di, g_res
        call gate
        les bx, [indosp]
        inc byte [es:bx]                ; InDOS set
        mov ah, 0Bh
        int 21h
        les bx, [indosp]
        dec byte [es:bx]
        call gate
        les bx, [indosp]
        inc byte [es:bx - 1]            ; the critical error flag set
        mov ah, 0Bh
        int 21h
        les bx, [indosp]
        dec byte [es:bx - 1]
        call gate
        mov ax, 0D701h
        int 2Fh
        mov [t_cnt0b], cx
        push di                         ; inside a BIOS disk call (FAULT
        mov ah, 08h                     ; 512 makes the AH=0Bh call)
        mov dl, 80h
        int 13h
        pop di
        push cs
        pop es
        call gate
        mov ax, 0D701h
        int 2Fh
        sub cx, [t_cnt0b]
        mov [g_bios], cx
        mov ah, 0Bh                     ; nothing in the way: in
        int 21h
        call gate
        mov ah, 0Bh                     ; and only once
        int 21h
        call gate
        ; the results
        mov dx, s_ask1
        mov al, [g_a1]
        call putal
        mov si, g_res
        mov bx, s_gates
.out:   mov dx, [bx]
        test dx, dx
        jz .bios
        push bx
        push si
        call putsn
        pop si
        push si
        mov dx, s_pend
        mov al, [si]
        call putalnn
        pop si
        push si
        mov dx, s_ins
        mov ax, [si + 1]
        call putax
        pop si
        pop bx
        add si, 3
        add bx, 2
        jmp .out
.bios:  mov dx, s_bioscalls
        mov ax, [g_bios]
        call putax
        jmp ok

; gate: store at DI (and on) drive 1's "pending" (1 byte) and the
; insertions so far (1 word); no DOS call
gate:   push es
        push cs
        pop es
        mov bl, [drv1]
        call query
        mov al, ah
        and al, 1
        stosb
        mov ax, cx
        sub ax, [t_cnt]
        stosw
        pop es
        ret

; ---- DRIVER -----------------------------------------------------------
driver: mov ah, 34h
        int 21h
        mov [indosp], bx
        mov [indosp + 2], es
        mov bl, [drv1]
        call query
        mov [t_cnt], cx
        call hook13
        mov byte [mode13], 1
        mov al, [drv1]                  ; one INT 25h read: VFD's request
        mov cx, 1
        xor dx, dx
        mov bx, buf
        int 25h
        pop ax
        mov byte [mode13], 0
        call unhook13
        mov dx, s_rindos
        mov al, [r_indos]
        call putal
        mov dx, s_rask
        mov al, [r_ask]
        call putal
        mov dx, s_rbusy
        mov ax, [r_q1]
        mov al, ah
        shr al, 1
        shr al, 1
        shr al, 1
        and al, 1
        call putal
        mov dx, s_rpend
        mov ax, [r_q1]
        mov al, ah
        and al, 1
        call putal
        mov ax, [r_q2]
        sub ax, [t_cnt]
        mov dx, s_rins
        call putax
        mov ah, 0Bh                     ; now: in
        int 21h
        mov di, g_res
        call gate
        mov dx, s_after
        call putsn
        mov dx, s_pend
        mov al, [g_res]
        call putalnn
        mov dx, s_ins
        mov ax, [g_res + 1]
        call putax
        jmp ok

; ---- NEST -------------------------------------------------------------
nest:   mov dl, [drv1]                  ; d:'s driver, unit and media
        inc dl
        push ds
        mov ah, 32h
        int 21h
        mov al, [bx + 1]
        mov ah, [bx + 17h]
        les di, [bx + 13h]
        pop ds
        mov [nrq + 1], al
        mov [nrq + 0Dh], ah
        mov ax, [es:di + 6]
        mov [nstrat], ax
        mov [nstrat + 2], es
        mov ax, [es:di + 8]
        mov [nintr], ax
        mov [nintr + 2], es
        mov byte [nrq], 1Eh
        mov byte [nrq + 2], 4           ; INPUT, sector 0
        mov word [nrq + 0Eh], buf + 1024
        mov [nrq + 10h], ds
        mov word [nrq + 12h], 1
        call hook13
        mov byte [mode13], 3
        mov al, [drv1]                  ; one INT 25h read: VFD's request
        mov cx, 1
        xor dx, dx
        mov bx, buf
        int 25h
        pop ax
        sbb al, al
        and al, 1
        mov [t_al], al
        mov byte [mode13], 0
        call unhook13
        mov al, [drv1]                  ; again, with nothing in its way
        mov cx, 1
        xor dx, dx
        mov bx, buf + 512
        int 25h
        pop ax
        mov si, buf
        mov di, buf + 512
        push ds
        pop es
        mov cx, 256
        repe cmpsw
        mov al, 1
        je .same
        mov al, 0
.same:  mov [t_d1c], al
        mov dx, s_inner
        call putsn
        mov ax, [r_nest]
        push ax
        mov al, ah
        call hex2
        pop ax
        call hex2
        call nl
        mov dx, s_outer
        mov al, [t_al]
        call putal
        mov dx, s_same
        mov al, [t_d1c]
        call putal
        jmp ok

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

; ---- RUNNING ----------------------------------------------------------
running:
        mov ah, 34h
        int 21h
        mov [indosp], bx
        mov [indosp + 2], es
        mov bl, [drv1]
        call query
        mov [t_cnt], cx
        call hook13
        mov byte [mode13], 2
        mov bl, [drv1]
        mov si, path1
        mov ax, 0D601h
        int 2Fh
        mov ah, 0Bh                     ; the safe point: path1 goes in
        int 21h
        mov byte [mode13], 0
        call unhook13
        mov dx, s_rask
        mov al, [r_ask]
        call putal
        mov dx, s_rpend
        mov ax, [r_q1]
        mov al, ah
        and al, 1
        call putal
        mov bl, [drv1]
        call query
        sub cx, [t_cnt]
        mov ax, cx
        mov dx, s_count
        call putax
        jmp ok

hook13: mov ax, 3513h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov dx, int13
        mov ax, 2513h
        int 21h
        ret
unhook13:
        push ds
        lds dx, [old13]
        mov ax, 2513h
        int 21h
        pop ds
        ret

; ---- COMMAND ----------------------------------------------------------
command:
        mov ax, 352Fh
        int 21h
        mov [old2f], bx
        mov [old2f + 2], es
        mov byte [armed2f], 1
        mov dx, int2f
        mov ax, 252Fh
        int 21h
        mov dx, s_armed
        call puts
        mov ax, 3100h
        mov dx, (resident_end - $$ + 100h + 15) >> 4
        int 21h

; ---- STATE ------------------------------------------------------------
state:  mov ax, 2523h                   ; INT 23h, 24h: ours, to know them
        mov dx, my23
        int 21h
        mov ax, 2524h
        mov dx, my24
        int 21h
        mov dx, s_ctrl                  ; nothing pending: the control
        call puts
        xor si, si
        call st_one
        mov dx, s_good
        call puts
        mov si, path1
        call st_one
        mov dx, s_bad
        call puts
        mov si, path2
        call st_one
        jmp ok

; st_one: read the PSP, set a known extended error (6, closing handle
; FFFFh) and read it (AH=59h never meets the safe point); ask for SI in
; drive 1 (none if 0), offer a safe point (AH=0Bh), and compare
st_one: mov ah, 62h
        int 21h
        mov [e_psp], bx
        mov bx, 0FFFFh
        mov ah, 3Eh
        int 21h
        push si
        mov ah, 59h
        xor bx, bx
        push ds
        int 21h
        pop ds
        mov [e_ax], ax
        mov [e_bx], bx
        mov [e_ch], ch
        pop si
        test si, si
        jz .go
        mov bl, [drv1]
        mov ax, 0D601h
        int 2Fh
.go:    mov ah, 0Bh                     ; the safe point
        int 21h
        mov ah, 59h
        xor bx, bx
        push ds
        int 21h
        pop ds
        mov dx, s_errkept
        cmp ax, [e_ax]
        jne .eb
        cmp bx, [e_bx]
        jne .eb
        cmp ch, [e_ch]
        je .e1
.eb:    mov dx, s_errchg
.e1:    mov [t_msg], dx
        mov ah, 62h
        int 21h
        mov [t_psp2], bx
        mov dx, [t_msg]
        call puts
        mov dx, s_pspkept
        mov bx, [t_psp2]
        cmp bx, [e_psp]
        je .p1
        mov dx, s_pspchg
.p1:    call puts
        xor ax, ax
        mov es, ax
        mov dx, s_veckept
        cmp word [es:23h * 4], my23
        jne .vb
        cmp word [es:24h * 4], my24
        jne .vb
        mov ax, cs
        cmp [es:23h * 4 + 2], ax
        jne .vb
        cmp [es:24h * 4 + 2], ax
        je .v1
.vb:    mov dx, s_vecchg
.v1:    call puts
        mov bl, [drv1]
        call query
        mov dx, s_pend
        mov al, ah
        and al, 1
        call putal
        ret

my23:   iret
my24:   mov al, 3
        iret

; ----------------------------------------------------------------------
ok:     mov ax, 4C00h
        int 21h
die:    call puts
        mov ax, 4C02h
        int 21h

; word_: SI at a word -> DI = it (upper case, ended with 0), SI after
word_:  call skip
        mov di, si
.l:     lodsb
        cmp al, ' '
        jbe .e
        cmp al, 'a'
        jb .l
        sub byte [si - 1], 20h
        jmp .l
.e:     mov byte [si - 1], 0
        cmp al, 13
        jne .r
        dec si
        mov byte [si], 13
.r:     ret
drivearg:
        call skip
        lodsb
        or al, 20h
        sub al, 'a'
        inc si
        ret
patharg:
        call skip
.l:     lodsb
        cmp al, ' '
        jbe .e
        stosb
        jmp .l
.e:     mov byte [di], 0
        dec si
        ret
skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret

; output: puts DX ($-ended) and the line's end; putsn without it
puts:   call putsn
nl:     mov dx, s_nl
putsn:  mov ah, 9
        int 21h
        ret
; putal: DX, then AL in decimal, then the line's end
putal:  call putalnn
        jmp nl
putalnn:
        push ax
        call putsn
        pop ax
        xor ah, ah
        jmp putdec
; putax: DX, then AX in decimal, the line's end
putax:  push ax
        call putsn
        pop ax
        call putdec
        jmp nl
putdec: xor cx, cx
        mov bx, 10
.d:     xor dx, dx
        div bx
        push dx
        inc cx
        test ax, ax
        jnz .d
.o:     pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        loop .o
        ret
puthex: mov cx, 4
.h:     push cx
        mov cl, 4
        rol ax, cl
        push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 7
.p:     mov dl, al
        mov ah, 2
        int 21h
        pop ax
        pop cx
        loop .h
        ret

cmd:    dw 0
t_q:    db 0
t_q2:   db 0
t_n:    dw 0
t_d1:   dw 0
t_d2:   dw 0
t_d1c:  db 0
t_d2c:  db 0
t_msg:  dw 0
t_psp2: dw 0
g_a1:   db 0
g_a2:   db 0
g_c:    db 0
g_p1:   db 0
g_p2:   db 0
g_q1:   db 0
g_q2:   db 0
g_bios: dw 0
g_res:  times 6 * 3 db 0
s_gates: dw s_gstart, s_gindos, s_gcrit, s_gbios, s_gfree, s_gagain, 0
r_bp:   dw 0
r_cx:   dw 0
r_dx:   dw 0
r_si:   dw 0
r_di:   dw 0
r_ds:   dw 0
r_bl:   db 0
t_al:   db 0
t_fl:   dw 0
t_cnt:  dw 0
t_cnt0b: dw 0
e_ax:   dw 0
e_bx:   dw 0
e_ch:   db 0
e_psp:  dw 0
s_usage: db 'vfdx: FLAGS, CANCEL, GATES, DRIVER, RUNNING, NEST, COMMAND or STATE', 13, 10, '$'
s_nl:   db 13, 10, '$'
s_insert: db 'insert $'
s_flkept: db 'caller flags kept$'
s_flchg: db 'caller flags changed$'
s_rgkept: db 'registers kept$'
s_rgchg: db 'registers changed$'
s_pathkept: db 'pending$'
s_pathlost: db 'not pending$'
s_down1: db 'flags to DOS, safe point running: $'
s_down2: db 'flags to DOS, idle: $'
s_kept: db 'passed on$'
s_chg:  db 'changed $'
s_nofault: db 'no FAULT record$'
s_ask1: db 'ask 1 $'
s_ask2: db 'ask 2 $'
s_cancel: db 'cancel $'
s_pend1: db 'pending 1 $'
s_pend2: db 'pending 2 $'
s_in2:  db 'in 2 $'
s_count: db 'insertions $'
s_gstart: db 'asked: $'
s_bioscalls: db 'DOS calls from the BIOS disk call $'
s_pendafter: db 'pending after $'
s_gindos: db 'InDOS set: $'
s_gcrit: db 'critical error set: $'
s_gbios: db 'in a BIOS disk call: $'
s_gfree: db 'free: $'
s_gagain: db 'again: $'
s_pend: db 'pending $'
s_ins:  db ' inserted $'
s_rindos: db 'InDOS in the request $'
s_rask: db 'ask $'
s_rbusy: db 'driver busy $'
s_rpend: db 'pending then $'
s_rins: db 'inserted then $'
s_after: db 'after: $'
s_inner: db 'inner $'
s_outer: db 'outer $'
s_same: db 'same $'
s_armed: db 'armed$'
s_ctrl: db 'nothing pending:$'
s_good: db 'a good image:$'
s_bad:  db 'a refused image:$'
s_errkept: db 'extended error kept$'
s_errchg: db 'extended error changed$'
s_pspkept: db 'PSP kept$'
s_pspchg: db 'PSP changed$'
s_veckept: db 'INT 23h, 24h kept$'
s_vecchg: db 'INT 23h, 24h changed$'
buf:
