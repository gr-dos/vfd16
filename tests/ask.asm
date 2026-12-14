; ask.asm - ASK.COM: VFD's query for a drive (INT 2Fh AX=D603h)
;
; A test helper, never part of VFD.  "ASK d:" prints
;
;   reason XX pending P image I files F dirty NN
;
; from VFD's query: BH, why the drive's last insertion was refused (0:
; it was not); AH bit 0, one pending; bit 1, an image in the drive; bit
; 4, files were open on the drive to write when its last change took
; its image out.  Then DOS's dirty buffers for d: (MS-DOS 4's buffer
; hash table, as DIRTY reads it).  Status 0, or 2 if d: is not a VFD
; drive ("not VFD").
;
; Build: nasm -f bin -o ask.com ask.asm

        cpu 8086
        org 100h

        mov bl, [82h]                   ; "d:" after one blank
        and bl, 0DFh
        sub bl, 'A'
        mov [drv], bl
        mov ax, 0D603h
        int 2Fh
        test al, al
        jz .ok
        mov dx, s_notvfd
        mov ah, 9
        int 21h
        mov ax, 4C02h
        int 21h
.ok:    mov [q], ax
        mov al, bh
        call hex2
        mov [s_r + 7], ax
        mov al, [q + 1]
        mov bl, 1
        mov di, s_r + 18
        call bit
        mov bl, 2
        mov di, s_r + 26
        call bit
        mov bl, 10h
        mov di, s_r + 34
        call bit
        call dirty
        mov al, dl
        call hex2
        mov [s_r + 42], ax
        push cs
        pop es
        mov dx, s_r
        mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h

; dirty: DL = DOS's dirty buffers for drv (MS-DOS 4: SysBuffinfo at
; List of Lists + 12h; a hash entry of 8 bytes, its first buffer at 2;
; a buffer's next at 0, buf_ID at 4, buf_flags at 5, buf_dirty 40h)
dirty:  mov ah, 52h
        int 21h
        les bx, [es:bx + 12h]
        mov cx, [es:bx + 4]
        les bx, [es:bx]
        xor dx, dx
.hash:  jcxz .r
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
.r:     ret

; bit: '1' at DI if bit BL of AL is set, else '0'
bit:    mov byte [di], '0'
        test al, bl
        jz .r
        mov byte [di], '1'
.r:     ret

; hex2: AL as two hex digits in AL (first), AH
hex2:   mov ah, al
        and ah, 0Fh
        shr al, 1
        shr al, 1
        shr al, 1
        shr al, 1
        add ax, '00'
        cmp al, '9'
        jbe .a
        add al, 7
.a:     cmp ah, '9'
        jbe .b
        add ah, 7
.b:     ret

q:        dw 0
drv:      db 0
s_r:      db 'reason XX pending 0 image 0 files 0 dirty XX', 13, 10, '$'
s_notvfd: db 'not VFD', 13, 10, '$'
