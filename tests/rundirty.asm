; rundirty.asm - RUNDIRTY.COM: run a command while a file is open to
; write on a drive and DOS holds its bytes in a dirty buffer
;
; A test helper, never part of VFD.  "RUNDIRTY d:\file command ..."
; opens d:\file (which must exist) to write, deny none, and keeps it
; open; marks a buffer DOS holds for d: dirty, in memory, as DIRTY
; does (opening the file read its directory sector into one: DOS would
; write it back as it is), so that nothing is written to d: before the
; command runs; says "dirty NN", DOS's dirty buffers for d:; runs the
; command through C:\COMMAND.COM /C (whose exit status is always 0,
; not the command's); closes the file; status 0.  It has to be one process: MS-DOS 4 writes
; every dirty buffer at each process's exit (CTRLC.ASM, reset_return),
; so a buffer made dirty by a program that has ended is clean again.
; A write DOS cannot make frees the buffer (BUF.ASM, CHECKFLUSH), so
; the command's first write of DOS's buffers for d: is the one that can
; fail.  Critical errors are answered Fail; "error XX" (DOS's error,
; hex) and status 3 if the file or the command will not go.
;
; Build: nasm -f bin -o rundirty.com rundirty.asm

        cpu 8086
        org 100h

        cld
        mov sp, stacktop
        mov dx, int24
        mov ax, 2524h
        int 21h
        mov ah, 4Ah                     ; the memory after the stack back
        mov bx, (theend - $$ + 100h + 15) >> 4
        int 21h
        jc err
        mov si, 81h                     ; the file's name
.sk:    lodsb
        cmp al, ' '
        je .sk
        dec si
        mov dx, si
.nm:    lodsb
        cmp al, ' '
        ja .nm
        mov byte [si - 1], 0
        dec si                          ; the command after it
        mov bx, dx
        mov al, [bx]
        and al, 0DFh
        sub al, 'A'
        mov [drv], al
.sk2:   inc si
        cmp byte [si], ' '
        je .sk2
        mov di, tail + 5                ; " /C command", CR
.cp:    lodsb
        stosb
        cmp al, 0Dh
        jne .cp
        mov ax, di
        sub ax, tail + 2
        mov [tail], al

        mov ax, 3D41h                   ; opened, kept open
        int 21h
        jc err
        mov [fh], ax
        call mark
        call dirty

        mov [savesp], sp
        mov ax, cs
        mov [pb + 4], ax
        mov [pb + 8], ax
        mov [pb + 12], ax
        mov bx, pb
        mov dx, comspec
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
        mov bx, [fh]
        mov ah, 3Eh
        int 21h
        mov ax, 4C00h
        int 21h

err:    push ax
        mov dx, s_err
        mov ah, 9
        int 21h
        pop ax
        call hex2
        call nl
        mov ax, 4C03h
        int 21h

; mark: the first buffer DOS holds for drv marked dirty (buf_flags
; 40h), and its bucket's count of dirty buffers (at 6) counted up
mark:   mov ah, 52h
        int 21h
        les bx, [es:bx + 12h]
        mov cx, [es:bx + 4]
        les bx, [es:bx]
.hash:  jcxz .r
        push es
        push bx
        mov [bucket], bx
        mov [bucket + 2], es
        les di, [es:bx + 2]
        mov si, di
.buf:   mov al, [es:di + 4]
        cmp al, [drv]
        jne .next
        test byte [es:di + 5], 40h
        jnz .next
        or byte [es:di + 5], 40h
        les bx, [bucket]
        inc byte [es:bx + 6]
        pop bx
        pop es
.r:     ret
.next:  mov di, [es:di]
        cmp di, si
        jne .buf
        pop bx
        pop es
        add bx, 8
        dec cx
        jmp .hash

; dirty: "dirty NN", DOS's dirty buffers for drv (MS-DOS 4's buffer hash
; table, as DIRTY reads it)
dirty:  mov ah, 52h
        int 21h
        les bx, [es:bx + 12h]
        mov cx, [es:bx + 4]
        les bx, [es:bx]
        xor dx, dx
.hash:  jcxz .done
        push es
        push bx
        les di, [es:bx + 2]
        mov si, di
.buf:   mov al, [es:di + 4]
        cmp al, [drv]
        jne .next
        test byte [es:di + 5], 40h
        jz .next
        inc dx
.next:  mov di, [es:di]
        cmp di, si
        jne .buf
        pop bx
        pop es
        add bx, 8
        dec cx
        jmp .hash
.done:  push cs
        pop es
        push dx
        mov dx, s_dirty
        mov ah, 9
        int 21h
        pop ax
        call hex2
        jmp nl

int24:  mov al, 3
        iret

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
nl:     mov dx, s_nl
        mov ah, 9
        int 21h
        ret

comspec: db 'C:\COMMAND.COM', 0
pb:     dw 0                            ; the environment: ours
        dw tail, 0
        dw 5Ch, 0
        dw 6Ch, 0
bucket: dd 0
s_dirty: db 'dirty $'
s_err:  db 'error $'
s_nl:   db 13, 10, '$'
drv:    db 0
fh:     dw 0
savesp: dw 0
tail:   db 0, ' /C '
        times 128 db 0
        times 256 db 0
stacktop:
theend:
