; hostop.asm - HOSTOP.COM: one operation on a file, critical errors failed
;
; A test helper, never part of VFD.  "HOSTOP op path [path2]" does one
; DOS operation on the file, with an INT 24h handler that answers Fail,
; and prints "ok" or "error N" (DOS's error code).  Status 0 either way.
;
;   D  delete (41h)               R  rename to path2 (56h)
;   T  create over it: truncate (3Ch)
;   W  open for writing (3D01h), then close
;   X  set its attributes to read-only (4301h, CX=1)
;   O  open for reading (3D00h), then close
;   P  open for reading, read its first 100 bytes, close: DOS reads a
;      part of a sector through one of its buffers, which keeps it
;   F  delete through an FCB (29h parse, 13h delete), as old programs do
;
; Build: nasm -f bin -o hostop.com hostop.asm

        cpu 8086
        org 100h

        mov ax, 2524h
        mov dx, int24
        int 21h
        mov si, 81h
.sk:    lodsb
        cmp al, ' '
        je .sk
        mov [op], al
.sk2:   lodsb
        cmp al, ' '
        je .sk2
        dec si
        mov [p1], si
.e1:    lodsb
        cmp al, ' '
        ja .e1
        mov byte [si - 1], 0
        cmp al, 0Dh
        je .go
.sk3:   lodsb
        cmp al, ' '
        je .sk3
        dec si
        mov [p2], si
.e2:    lodsb
        cmp al, ' '
        ja .e2
        mov byte [si - 1], 0
.go:    mov dx, [p1]
        mov al, [op]
        cmp al, 'D'
        je .del
        cmp al, 'R'
        je .ren
        cmp al, 'T'
        je .trunc
        cmp al, 'W'
        je .wr
        cmp al, 'X'
        je .attr
        cmp al, 'F'
        je .fcb
        cmp al, 'P'
        je .part
        mov ax, 3D00h
        jmp .open
.part:  mov ax, 3D00h
        int 21h
        jc .res
        mov bx, ax
        mov dx, pbuf
        mov cx, 100
        mov ah, 3Fh
        int 21h
        jc .res
        mov ah, 3Eh
        int 21h
        jmp .res
.del:   mov ah, 41h
        int 21h
        jmp .res
.ren:   push ds
        pop es
        mov di, [p2]
        mov ah, 56h
        int 21h
        jmp .res
.trunc: mov ah, 3Ch
        xor cx, cx
        int 21h
        jmp .close
.wr:    mov ax, 3D01h
.open:  int 21h
.close: jc .res
        mov bx, ax
        mov ah, 3Eh
        int 21h
        jmp .res
.fcb:   mov si, dx                      ; "C:\DIR\NAME" -> drive, then
        mov ah, 3Bh                     ; change to its directory
        mov bx, si
.last:  mov al, [bx]                    ; BX: after the last '\'
        inc bx
        test al, al
        jz .split
        cmp al, '\'
        jne .last
        mov [lastsep], bx
        jmp .last
.split: mov bx, [lastsep]
        mov byte [bx - 1], 0
        push bx
        mov dx, si
        int 21h                         ; CHDIR to the directory
        pop si
        jc .res
        push ds
        pop es
        mov di, fcb
        mov ax, 2900h
        int 21h                         ; parse NAME into the FCB
        mov dx, fcb
        mov ah, 13h
        int 21h
        push ax
        mov dx, root
        mov ah, 3Bh
        int 21h                         ; back to the root
        pop ax
        cmp al, 0FFh
        jne .res                        ; CF clear: ok
        mov ax, 2
        stc
        jmp .res
.attr:  mov ax, 4301h
        mov cx, 1
        int 21h
.res:   jc .err
        mov dx, s_ok
        jmp .p
.err:   mov bl, 10
        div bl
        add ax, '00'
        mov [num], ax
        mov dx, s_err
.p:     mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h

int24:  mov al, 3
        iret

op:     db 0
lastsep: dw 0
root:   db '\', 0
fcb:    times 37 db 0
p1:     dw 0
p2:     dw 0
s_ok:   db 'ok', 13, 10, '$'
s_err:  db 'error '
num:    db '00', 13, 10, '$'
pbuf:
