; kbspy.asm - KBSPY.COM: a keyboard TSR beneath VFD, for VFD's tests
;
; A test helper, never part of VFD.  Loaded before VFD, it hooks INT 9,
; 15h, 16h and 21h, so that VFD's hooks pass calls on to it, and checks
; that they reach it as they left the caller: at each entry the live
; flags must be the flags the INT pushed (but for IF and TF, which the
; CPU clears).  It keeps the scan codes the BIOS offers at INT 15h
; AH=4Fh.  It can also make the BIOS say it does not call INT 15h AH=4Fh
; (INT 15h AH=C0h's feature byte 1, bit 4 clear), and make one directory
; search fail.
;
;   KBSPY LOAD          stay resident
;   KBSPY REPORT        for INT 9, 15h and 16h: called since the last
;                       report, and how many calls came with flags
;                       changed; the last 16 scan codes at INT 15h
;                       AH=4Fh; then a call of an unused INT 15h
;                       function (AH=E9h) with every arithmetic flag and
;                       DF set, and with none: did it arrive with those
;                       flags and registers?  The counts start again.
;   KBSPY HOLD          from inside an INT 13h call (AH=E9h: KBSPY's,
;                       beneath VFD's INT 13h hook, so that VFD holds
;                       the chooser off), write "h1" to the debug port
;                       and wait for a key (INT 16h AH=00h), counting
;                       the AH=01h and 11h calls that reach KBSPY (VFD
;                       asking the BIOS while it waits) and the timer
;                       ticks; then, out of it, write "h2" and wait for
;                       a key again.  Says "held: key XXXX, peeks N,
;                       ticks T", "then: key XX"
;   KBSPY NOC0          INT 15h AH=C0h says INT 9 does not call AH=4Fh
;   KBSPY C0            it tells the truth again
;   KBSPY FAIL 4E code  the next search of a "*.*" (FindFirst, INT 21h
;                       AH=4Eh) fails with DOS error code (decimal)
;   KBSPY FAIL 4F code n  after the next such FindFirst, the nth
;                       FindNext (AH=4Fh) fails with code
;
; Build: nasm -f bin -o kbspy.com kbspy.asm

        cpu 8086
        org 100h

        jmp main

old9:   dd 0
old15:  dd 0
old16:  dd 0
old21:  dd 0
old13:  dd 0
pk:     dw 0                            ; INT 16h AH=01h, 11h calls
t0:     dw 0
n9:     dw 0                            ; calls, and calls whose flags
b9:     dw 0                            ; were changed
n15:    dw 0
b15:    dw 0
n16:    dw 0
b16:    dw 0
n4f:    dw 0
ring:   times 16 db 0                   ; scan codes at AH=4Fh
ringp:  db 0
noc0:   db 0
c0tab:  times 16 db 0                   ; INT 15h AH=C0h's table, bit 4
                                        ; of the feature byte clear
f_ah:   db 0                            ; armed: 4Eh or 4Fh, else 0
f_seen: db 0                            ; 4Fh: the FindFirst seen
f_code: dw 0
f_n:    dw 0
f_cnt:  dw 0
r_fl:   dw 0                            ; AH=E9h's record
r_bx:   dw 0
r_cx:   dw 0
r_dx:   dw 0
r_si:   dw 0
r_di:   dw 0
r_bp:   dw 0
r_ds:   dw 0
r_es:   dw 0

; CHECK count, bad: at a hook's entry, count the call, and count it as
; bad if the live flags are not those the INT pushed.  Flags kept.
%macro CHECK 2
        pushf
        push bp
        mov bp, sp
        push ax
        inc word [cs:%1]
        mov ax, [bp + 2]                ; live
        xor ax, [bp + 8]                ; pushed by the INT
        test ax, 0CD5h                  ; OF DF SF ZF AF PF CF
        jz %%ok
        inc word [cs:%2]
%%ok:   pop ax
        pop bp
        popf
%endmacro

int9:   CHECK n9, b9
        jmp far [cs:old9]

int16:  CHECK n16, b16
        pushf
        cmp ah, 01h
        je .p
        cmp ah, 11h
        jne .c
.p:     inc word [cs:pk]
.c:     popf
        jmp far [cs:old16]

int13:  pushf
        cmp ah, 0E9h
        je .hold
        popf
        jmp far [cs:old13]
.hold:  popf
        sti
        push ds
        xor bx, bx
        mov ds, bx
        mov word [cs:pk], 0
        mov bx, [46Ch]
        mov [cs:t0], bx
        xor ah, ah
        int 16h
        mov cx, [46Ch]
        sub cx, [cs:t0]
        mov bx, [cs:pk]
        pop ds
        iret

int15:  CHECK n15, b15
        pushf
        cmp ah, 4Fh
        je .k
        cmp ah, 0C0h
        je .c0
        cmp ah, 0E9h
        je .e9
.ch:    popf
        jmp far [cs:old15]
.k:     inc word [cs:n4f]
        push bx
        mov bl, [cs:ringp]
        xor bh, bh
        mov [cs:ring + bx], al
        inc bl
        and bl, 15
        mov [cs:ringp], bl
        pop bx
        jmp .ch
.c0:    cmp byte [cs:noc0], 0
        je .ch
        popf
        push cs
        pop es
        mov bx, c0tab
        xor ah, ah
        push bp
        mov bp, sp
        and byte [bp + 6], 0FEh         ; CF clear
        pop bp
        iret
.e9:    cmp al, 0F0h
        jne .rec
        popf
        push cs                         ; installed: ES = here
        pop es
        mov ax, 5350h
        iret
.rec:   popf                            ; the flags as they came
        pushf
        pop word [cs:r_fl]
        mov [cs:r_bx], bx
        mov [cs:r_cx], cx
        mov [cs:r_dx], dx
        mov [cs:r_si], si
        mov [cs:r_di], di
        mov [cs:r_bp], bp
        mov [cs:r_ds], ds
        mov [cs:r_es], es
        iret

int21:  pushf
        cmp byte [cs:f_ah], 0
        je .ch
        cmp ah, 4Eh
        je .ff
        cmp ah, 4Fh
        je .fn
.ch:    popf
        jmp far [cs:old21]
.ff:    push si                         ; a search of "*.*"?
        mov si, dx
.e:     cmp byte [si], 0
        je .end
        inc si
        jmp .e
.end:   cmp si, dx
        je .no
        cmp word [si - 3], '*.'
        jne .no
        cmp byte [si - 1], '*'
        jne .no
        pop si
        cmp byte [cs:f_ah], 4Eh
        je .fire
        mov byte [cs:f_seen], 1
        mov word [cs:f_cnt], 0
        jmp .ch
.no:    pop si
        jmp .ch
.fn:    cmp byte [cs:f_ah], 4Fh
        jne .ch
        cmp byte [cs:f_seen], 0
        je .ch
        inc word [cs:f_cnt]
        push ax
        mov ax, [cs:f_cnt]
        cmp ax, [cs:f_n]
        pop ax
        jne .ch
.fire:  mov byte [cs:f_ah], 0
        mov byte [cs:f_seen], 0
        popf
        mov ax, [cs:f_code]
        push bp
        mov bp, sp
        or byte [bp + 6], 1             ; CF set
        pop bp
        iret

resident_end:

; ----------------------------------------------------------------------

main:   cld
        mov si, 81h
        call word_
        mov ax, [di]
        cmp ax, 'LO'
        je load
        cmp ax, 'NO'
        je setnoc0
        cmp ax, 'C0'
        je setc0
        cmp ax, 'FA'
        je fail
        cmp ax, 'RE'
        je report
        cmp ax, 'HO'
        je hold
usage:  mov dx, s_usage
die:    call puts
        mov ax, 4C02h
        int 21h

; find: ES = the resident copy, or die
find:   mov ax, 0E9F0h
        int 15h
        cmp ax, 5350h
        je .r
        mov dx, s_notld
        jmp die
.r:     ret

load:   mov ax, 0E9F0h
        int 15h
        cmp ax, 5350h
        jne .new
        mov dx, s_already
        jmp die
.new:   mov ah, 0C0h                    ; the BIOS's table, to change
        stc
        int 15h
        jc .tab
        test ah, ah
        jnz .tab
        push ds
        push es
        pop ds
        mov si, bx
        push cs
        pop es
        mov di, c0tab
        mov cx, 16
        rep movsb
        pop ds
.tab:   and byte [c0tab + 5], 0EFh
        mov ax, 3509h
        int 21h
        mov [old9], bx
        mov [old9 + 2], es
        mov ax, 3515h
        int 21h
        mov [old15], bx
        mov [old15 + 2], es
        mov ax, 3516h
        int 21h
        mov [old16], bx
        mov [old16 + 2], es
        mov ax, 3521h
        int 21h
        mov [old21], bx
        mov [old21 + 2], es
        mov ax, 3513h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov ax, 2513h
        mov dx, int13
        int 21h
        mov ax, 2509h
        mov dx, int9
        int 21h
        mov ax, 2515h
        mov dx, int15
        int 21h
        mov ax, 2516h
        mov dx, int16
        int 21h
        mov ax, 2521h
        mov dx, int21
        int 21h
        mov dx, s_loaded
        call puts
        mov dx, resident_end + 15
        mov cl, 4
        shr dx, cl
        mov ax, 3100h
        int 21h

setnoc0:
        call find
        mov byte [es:noc0], 1
        jmp ok
setc0:  call find
        mov byte [es:noc0], 0
        jmp ok

fail:   call find
        call word_
        mov ax, [di]
        mov bl, 4Eh
        cmp ax, '4E'
        je .w
        mov bl, 4Fh
        cmp ax, '4F'
        jne usage
.w:     push bx
        call number
        mov [es:f_code], ax
        pop bx
        mov word [es:f_n], 0
        cmp bl, 4Fh
        jne .arm
        push bx
        call number
        mov [es:f_n], ax
        pop bx
.arm:   mov byte [es:f_seen], 0
        mov [es:f_ah], bl
ok:     mov ax, 4C00h
        int 21h

; ---- HOLD -------------------------------------------------------------
hold:   call find
        mov si, s_h1
        call marker
        mov ah, 0E9h
        int 13h
        mov [h_key], ax
        mov [h_pk], bx
        mov [h_tk], cx
        mov si, s_h2
        call marker
        xor ah, ah
        int 16h
        mov [h_key2], ah
        mov dx, s_held
        call putsn
        mov al, [h_key + 1]
        call puthex2
        mov al, [h_key]
        call puthex2
        mov dx, s_peeks
        call putsn
        mov ax, [h_pk]
        call putdec
        mov dx, s_ticks
        call putsn
        mov ax, [h_tk]
        call putdec
        call nl
        mov dx, s_then
        call putsn
        mov al, [h_key2]
        call puthex2
        call nl
        jmp ok

; marker: the string at SI and a newline to port E9h
marker: mov dx, 0E9h
.l:     lodsb
        test al, al
        jz .nl
        out dx, al
        jmp .l
.nl:    mov al, 10
        out dx, al
        ret

; ---- REPORT -----------------------------------------------------------
report: call find
        mov dx, s_9
        mov si, n9
        call counts
        mov dx, s_15
        mov si, n15
        call counts
        mov dx, s_16
        mov si, n16
        call counts
        mov dx, s_4f
        call putsn
        cmp word [es:n4f], 0
        mov dx, s_called
        jne .c
        mov dx, s_notc
.c:     call puts
        mov dx, s_scans
        call putsn
        mov bl, [es:ringp]
        mov cx, 16
.r:     xor bh, bh
        mov al, [es:ring + bx]
        push bx
        push cx
        call puthex2
        mov dl, ' '
        mov ah, 2
        int 21h
        pop cx
        pop bx
        inc bl
        and bl, 15
        loop .r
        call nl
        mov word [t_set], 0ED7h         ; every arithmetic flag, DF, IF
        mov dx, s_e9set
        call e9
        mov word [t_set], 0202h         ; none (but IF)
        mov dx, s_e9clr
        call e9
        xor ax, ax                      ; the counts start again
        mov di, n9
        mov cx, 7
        rep stosw
        jmp ok

; counts: DX the name; SI the count and bad count in the resident copy
counts: call putsn
        cmp word [es:si], 0
        mov dx, s_called
        jne .c
        mov dx, s_notc
.c:     call putsn
        mov dx, s_fchg
        call putsn
        mov ax, [es:si + 2]
        call putdec
        jmp nl

; e9: INT 15h AH=E9h with the flags t_set and known registers: did they
; reach KBSPY so?
e9:     call putsn
        push ds
        push es
        mov [t_sp], sp
        mov bx, 1111h
        mov cx, 2222h
        mov dx, 3333h
        mov si, 4444h
        mov di, 5555h
        mov bp, 6666h
        push word [t_set]
        mov ax, 7777h
        mov es, ax
        mov ax, 8888h
        push ax
        mov ax, 0E901h
        pop ds
        popf
        int 15h
        cli
        cld
        push cs
        pop ds
        sti
        pop es
        pop ds
        mov ax, [es:r_fl]
        xor ax, [t_set]
        test ax, 0CD5h
        mov dx, s_fkept
        jz .f
        mov dx, s_fchgd
.f:     call putsn
        mov si, r_bx
        mov di, expect
        mov cx, 8
.l:     mov ax, [es:si]
        cmp ax, [di]
        jne .bad
        add si, 2
        add di, 2
        loop .l
        mov dx, s_rkept
        jmp puts
.bad:   mov dx, s_rchg
        jmp puts

expect: dw 1111h, 2222h, 3333h, 4444h, 5555h, 6666h, 8888h, 7777h

; number: a decimal operand -> AX
number: call skip
        xor ax, ax
.l:     mov bl, [si]
        sub bl, '0'
        cmp bl, 9
        ja .e
        mov bh, 10
        mul bh
        add al, bl
        adc ah, 0
        inc si
        jmp .l
.e:     ret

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
putdec: xor cx, cx
        mov bx, 10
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

h_key:  dw 0
h_pk:   dw 0
h_tk:   dw 0
h_key2: db 0
s_h1:   db 'h1', 0
s_h2:   db 'h2', 0
s_held: db 'held: key $'
s_peeks: db ', peeks $'
s_ticks: db ', ticks $'
s_then: db 'then: key $'
t_set:  dw 0
t_sp:   dw 0
s_usage: db 'kbspy: LOAD, REPORT, HOLD, NOC0, C0, FAIL 4E code, FAIL 4F code n', 13, 10, '$'
s_notld: db 'kbspy: not loaded', 13, 10, '$'
s_already: db 'kbspy: already loaded', 13, 10, '$'
s_loaded: db 'kbspy loaded$'
s_nl:   db 13, 10, '$'
s_9:    db 'int9: $'
s_15:   db 'int15: $'
s_16:   db 'int16: $'
s_4f:   db 'int15 4Fh: $'
s_called: db 'called$'
s_notc: db 'not called$'
s_fchg: db ', flags changed $'
s_scans: db 'scan codes: $'
s_e9set: db 'int15 E9h, flags set: $'
s_e9clr: db 'int15 E9h, flags clear: $'
s_fkept: db 'flags kept, $'
s_fchgd: db 'flags changed, $'
s_rkept: db 'registers kept$'
s_rchg: db 'registers changed$'
