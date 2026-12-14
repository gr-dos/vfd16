; bufs.asm - BUFS.COM: count DOS's buffers that hold a drive's sectors
;
; A test helper, never part of VFD.  "BUFS d:" prints "buffers for d: N",
; N being the buffers DOS 4 has tagged with the drive (buf_ID), from its
; buffer hash table (list of lists +12h: the hash table and its count;
; each entry's bucket is a circular list of buffer headers).  MS-DOS
; 4.00's layout (INC/BUFFER.INC, INC/SYSVAR.INC); needs DOS 4.
; "BUFS d: first count" (decimal) counts only those holding one of the
; drive's sectors first to first + count - 1 (buf_sector, a dword at 6).
;
; Build: nasm -f bin -o bufs.com bufs.asm

        cpu 8086
        org 100h

        mov si, 81h
.sk:    lodsb
        cmp al, ' '
        je .sk
        and al, 0DFh
        mov [s_drv], al
        sub al, 'A'
        mov [drv], al
        inc si                          ; ':'
        call num
        mov [first], ax
        call num
        test ax, ax                     ; no range: every sector
        jnz .rng
        dec ax
        mov word [first], 0
.rng:   mov [range], ax
        mov ah, 52h
        int 21h
        les bx, [es:bx + 12h]           ; SysBuffinfo
        mov cx, [es:bx + 4]             ; hash entries
        les bx, [es:bx]                 ; the hash table
        xor dx, dx                      ; the count
.hash:  jcxz .done
        push es
        push bx
        les di, [es:bx + 2]             ; the bucket's first buffer
        mov si, di
.buf:   mov al, [es:di + 4]             ; buf_ID
        cmp al, [drv]
        jne .next
        cmp word [es:di + 8], 0         ; buf_sector - first < range
        jne .next
        mov ax, [es:di + 6]
        sub ax, [first]
        cmp ax, [range]
        jae .next
        inc dx
.next:  mov di, [es:di]                 ; buf_next
        cmp di, si
        jne .buf
        pop bx
        pop es
        add bx, 8
        dec cx
        jmp .hash
.done:  mov [count], dx
        mov dx, s_msg
        mov ah, 9
        int 21h
        mov ax, [count]
        mov bl, 10
        div bl
        add ax, '00'
        mov [s_num], ax
        mov dx, s_num
        cmp byte [s_num], '0'
        jne .two
        inc dx
.two:   mov ah, 9
        int 21h
        mov ax, 4C00h
        int 21h

num:    lodsb                           ; a decimal number, 0 if none
        cmp al, ' '
        je num
        dec si
        xor bx, bx
.d:     lodsb
        sub al, '0'
        cmp al, 9
        ja .e
        xor ah, ah
        xchg ax, bx
        mov cx, 10
        mul cx
        add bx, ax
        jmp .d
.e:     dec si
        mov ax, bx
        ret

drv:    db 0
first:  dw 0
range:  dw 0
count:  dw 0
s_msg:  db 'buffers for '
s_drv:  db 'A: $'
s_num:  db '00', 13, 10, '$'
