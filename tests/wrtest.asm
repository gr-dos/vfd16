; wrtest.asm - WRTEST.COM: try to create a file, with critical errors failed
;
; A test helper, never part of VFD.  "WRTEST A:\NEW.TXT" installs an
; INT 24h handler that answers every critical error with Fail (DOS 3.1
; or later), then creates the file, writes a line to it and closes it.
; It prints which step failed and the DOS error code:
;
;   created           everything worked (status 1: a read-only drive
;                     should not have let it)
;   refused STEP N    STEP (create, write or close) failed with error N
;                     (status 0)
;
; It ends with a disk reset (INT 21h AH=0Dh), so that a buffer DOS could
; not write is not left dirty.
;
; Build: nasm -f bin -o wrtest.com wrtest.asm

        cpu 8086
        org 100h

        mov ax, 2524h
        mov dx, int24
        int 21h
        ; the name: the command tail, from its first non-blank
        mov si, 81h
.skip:  lodsb
        cmp al, ' '
        je .skip
        dec si
        mov dx, si
.end:   lodsb
        cmp al, 0Dh
        je .term
        cmp al, ' '
        jne .end
.term:  mov byte [si - 1], 0
        mov ah, 3Ch
        xor cx, cx
        int 21h
        mov si, s_create
        jc refused
        mov bx, ax
        mov ah, 40h
        mov cx, line_len
        mov dx, line
        int 21h
        mov si, s_write
        jc refused
        mov ah, 3Eh
        int 21h
        mov si, s_close
        jc refused
        mov ah, 0Dh
        int 21h
        mov dx, s_created
        mov ah, 9
        int 21h
        mov ax, 4C01h
        int 21h

refused:
        push ax
        mov ah, 0Dh
        int 21h
        mov dx, s_refused
        mov ah, 9
        int 21h
        mov dx, si
        int 21h
        pop ax
        mov bl, 10
        div bl
        add ax, '00'
        mov [num], ax
        mov dx, num
        mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h

int24:  mov al, 3
        iret

line:      db 'written', 13, 10
line_len   equ $ - line
s_created: db 'created', 13, 10, '$'
s_refused: db 'refused $'
s_create:  db 'create $'
s_write:   db 'write $'
s_close:   db 'close $'
num:       db '00', 13, 10, '$'
