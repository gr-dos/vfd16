; lowmem.asm - LOWMEM.COM: run a program with little memory free
;
; A test helper, never part of VFD.  "LOWMEM k path [args]" takes for
; itself all of the largest free block of memory but k KB, then runs
; path (a full name, .COM or .EXE) with args, so that it gets about k
; KB (less its environment's copy), and ends with its exit status.
; "error XX" (DOS's error, hex) and status 3 if it cannot.
;
; Build: nasm -f bin -o lowmem.com lowmem.asm

        cpu 8086
        org 100h

        cld
        mov sp, stacktop
        mov ah, 4Ah                     ; just this program
        mov bx, (theend - $$ + 100h + 15) >> 4
        int 21h
        jc err
        mov si, 81h                     ; k
.sk:    lodsb
        cmp al, ' '
        je .sk
        xor bx, bx
.d:     sub al, '0'
        cmp al, 9
        ja .k
        xor ah, ah
        push ax
        mov ax, 10
        mul bx
        pop bx
        add bx, ax
        lodsb
        jmp .d
.k:     mov cl, 6                       ; in paragraphs
        shl bx, cl
        mov [keep], bx
        dec si                          ; the program's name
.sk2:   lodsb
        cmp al, ' '
        je .sk2
        dec si
        mov [prog], si
.nm:    lodsb
        cmp al, ' '
        je .nme
        cmp al, 0Dh
        jne .nm
.nme:   mov byte [si - 1], 0
        mov di, tail + 1                ; its arguments: " args", CR
        cmp al, 0Dh
        je .end
        mov byte [di], ' '
        inc di
.cp:    lodsb
        stosb
        cmp al, 0Dh
        jne .cp
        jmp .cnt
.end:   mov byte [di], 0Dh
        inc di
.cnt:   mov ax, di
        sub ax, tail + 2
        mov [tail], al

        mov ah, 48h                     ; the largest block's size
        mov bx, 0FFFFh
        int 21h
        sub bx, [keep]
        jbe .run
        mov ah, 48h                     ; all of it but k KB, kept
        int 21h
        jc err

.run:   mov [savesp], sp
        mov ax, cs
        mov [pb + 4], ax
        mov [pb + 8], ax
        mov [pb + 12], ax
        mov bx, pb
        mov dx, [prog]
        mov ax, 4B00h
        int 21h
        cli
        mov sp, [cs:savesp]
        mov ax, cs
        mov ss, ax
        mov ds, ax
        mov es, ax
        sti
        jc err
        mov ah, 4Dh
        int 21h
        mov ah, 4Ch
        int 21h

err:    push ax
        mov dx, s_err
        mov ah, 9
        int 21h
        pop ax
        call hex2
        mov dx, s_nl
        mov ah, 9
        int 21h
        mov ax, 4C03h
        int 21h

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

pb:     dw 0                            ; the environment: ours
        dw tail, 0
        dw 5Ch, 0
        dw 6Ch, 0
s_err:  db 'error $'
s_nl:   db 13, 10, '$'
keep:   dw 0
prog:   dw 0
savesp: dw 0
tail:   times 130 db 0
        times 256 db 0
stacktop:
theend:
