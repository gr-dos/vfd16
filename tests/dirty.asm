; dirty.asm - DIRTY.COM: disk changes asked for on a writable VFD drive
; while a file is open on it to write, then while DOS's buffers for it
; are dirty
;
; A test helper, never part of VFD.  "DIRTY d:\file image back" (image
; and back full names; back the image in d: now):
;
;   1. creates d:\file and writes 100 bytes to it ("DIRTY DATA..."),
;      leaving it open: DOS holds them in a buffer; says "dirty N", the
;      dirty buffers DOS holds for d:
;   2. asks VFD to put image in d: (INT 2Fh AX=D601h, no yes) and
;      makes a DOS call (AH=30h), where VFD's safe point runs; says
;      "open: reason XX pending P files F", from VFD's query (AL=3):
;      BH, why the change was refused (0: it was not; 14h, files open
;      to write), AH bit 0, still pending, and bit 4, files were open
;      on d: to write when it changed.  Then, each answered the same
;      way, with the yes of AX=D605h: for a generation that is not the
;      drive's ("stale: ..."); for the drive's, but asked again with
;      D601h before the safe point ("replaced: ..."); for the drive's
;      ("yes: ...": as a floppy's, the change goes on)
;   3. asks for back again, with a yes: "back: ...", the file still
;      open; then for image with the yes for the generation before
;      that change ("reuse: ...")
;   4. closes the file, back in d: (MS-DOS 4 updates its directory
;      entry, as the name there is the file's), then renames it to
;      d:\file2 (FILE with its last letter made '2').  MS-DOS 4 writes
;      its buffers at both, so to leave one dirty with no file open, as
;      a program could (FCB calls, a DOS that defers), DIRTY changes
;      the entry's name in DOS's buffer of that directory sector to
;      FILE with its last letter '3', and marks the buffer dirty:
;      "marked N" (1: found); "dirty N".  Only a write of DOS's buffers
;      can put that name on a disk: VFD's, before the disk changes,
;      puts it on the old one
;   5. asks for image again, no yes: "closed: ..."
;
; Critical errors are answered Fail.  The dirty count reads MS-DOS 4's
; buffer hash table (INC/BUFFER.INC: an entry of 8 bytes, the bucket's
; first buffer at 2, its count of dirty buffers at 6; a buffer's
; buf_ID at 4, buf_flags at 5 (buf_dirty 40h, buf_isDIR 4), its data
; at 14h), as BUFS does.
;
; Build: nasm -f bin -o dirty.com dirty.asm

        cpu 8086
        org 100h

        cld
        mov dx, int24
        mov ax, 2524h
        int 21h
        mov si, 81h                     ; the file's name, then the image's
        call skip
        mov [file], si
        call word_
        call skip
        mov [image], si
        call word_
        call skip
        mov [back], si
        call word_
        mov si, [file]
        mov al, [si]
        and al, 0DFh
        sub al, 'A'
        mov [drv], al

        mov dx, [file]                  ; 1: created, written, kept open
        xor cx, cx
        mov ah, 3Ch
        int 21h
        jc .err
        mov [fh], ax
        mov bx, ax
        mov dx, data
        mov cx, 100
        mov ah, 40h
        int 21h
        jc .err
        call dirty

        mov si, s_open                  ; 2
        mov ax, [image]
        xor bp, bp
        call ask
        mov si, s_stale
        mov ax, [image]
        mov bp, 2
        call ask
        mov si, s_repl
        mov ax, [image]
        mov bp, 4
        call ask
        mov si, s_yes
        mov ax, [image]
        mov bp, 1
        call ask
        mov si, s_back                  ; 3
        mov ax, [back]
        mov bp, 1
        call ask
        mov [saved], dx                 ; the yes it was given
        mov si, s_reuse
        mov ax, [image]
        mov bp, 3
        call ask

        mov bx, [fh]                    ; 4: closed, renamed
        mov ah, 3Eh
        int 21h
        jc .err
        mov si, [file]                  ; the new name: the last letter 2
        mov di, file2
.cp:    lodsb
        stosb
        test al, al
        jnz .cp
        mov byte [di - 2], '2'
        push ds
        pop es
        mov dx, [file]
        mov di, file2
        mov ah, 56h
        int 21h
        jc .err
        call mark
        call dirty

        mov si, s_closed                ; 5
        mov ax, [image]
        xor bp, bp
        call ask
        mov ax, 4C00h
        int 21h
.err:   push ax
        mov dx, s_err
        mov ah, 9
        int 21h
        pop ax
        call hex2
        call nl
        mov ax, 4C02h
        int 21h

; ask: the image AX asked for, a DOS call, and VFD's answer, after
; SI's label.  BP: 0 no yes (D601h); with a yes (D605h) for the drive's
; generation (1), one more (2), saved (3); 4 the drive's, then D601h.
; DX = the drive's generation before the request.
ask:    push ax
        mov dx, si
        mov ah, 9
        int 21h
        mov bl, [drv]                   ; the generation
        mov ax, 0D606h
        int 2Fh
        mov [gen], dx
        pop si
        mov bl, [drv]
        mov ax, 0D601h
        test bp, bp
        jz .go
        mov al, 5
        cmp bp, 2
        jne .g3
        inc dx
.g3:    cmp bp, 3
        jne .g4
        mov dx, [saved]
.g4:    cmp bp, 4
        jne .go
        int 2Fh
        mov bl, [drv]
        mov ax, 0D601h
.go:    int 2Fh
        mov ah, 30h                     ; the safe point
        int 21h
        mov bl, [drv]
        mov ax, 0D603h
        int 2Fh
        push ax
        mov dx, s_reason
        mov ah, 9
        int 21h
        mov al, bh
        call hex2
        mov dx, s_pend
        mov ah, 9
        int 21h
        pop ax
        push ax
        mov al, ah
        and al, 1
        add al, '0'
        mov dl, al
        mov ah, 2
        int 21h
        mov dx, s_files
        mov ah, 9
        int 21h
        pop ax
        mov al, ah
        mov cl, 4
        shr al, cl
        and al, 1
        add al, '0'
        mov dl, al
        mov ah, 2
        int 21h
        call nl
        mov dx, [gen]
        ret

; mark: the entry named file2 in a directory buffer of drv's renamed
; to its last letter '3', the buffer marked dirty; "marked N"
mark:   mov si, file2                   ; file2's last part, as a
.last:  mov bx, si                      ; directory entry's name
.lp:    lodsb
        test al, al
        jz .gotl
        cmp al, '\'
        jne .lp
        jmp .last
.gotl:  mov di, fcbname
        mov cx, 11
        mov al, ' '
        rep stosb
        mov si, bx
        mov di, fcbname
        mov cx, 8
.nm:    lodsb
        test al, al
        jz .nmd
        cmp al, '.'
        je .ext
        call upper
        stosb
        loop .nm
.sk:    lodsb                           ; a name longer than 8
        test al, al
        jz .nmd
        cmp al, '.'
        jne .sk
.ext:   mov di, fcbname + 8
        mov cx, 3
.ex:    lodsb
        test al, al
        jz .nmd
        call upper
        stosb
        loop .ex
.nmd:   mov word [marked], 0
        mov ah, 52h
        int 21h
        les bx, [es:bx + 12h]
        mov cx, [es:bx + 4]
        les bx, [es:bx]
.hash:  jcxz .done
        push cx
        push es
        push bx
        mov [bucket], bx
        mov [bucket + 2], es
        les di, [es:bx + 2]
        mov [first], di
.buf:   mov al, [es:di + 4]
        cmp al, [drv]
        jne .next
        test byte [es:di + 5], 4        ; a directory sector
        jz .next
        push di
        lea bx, [di + 14h]              ; its 16 entries
        mov dx, 16
.ent:   mov si, fcbname
        push di
        mov di, bx
        mov cx, 11
        repe cmpsb
        pop di
        je .hit
        add bx, 32
        dec dx
        jnz .ent
        pop di
        jmp .next
.hit:   mov byte [es:bx + 10], '3'
        pop di
        test byte [es:di + 5], 40h
        jnz .was
        or byte [es:di + 5], 40h
        push es
        push di
        les si, [bucket]
        inc byte [es:si + 6]            ; the bucket's dirty count
        pop di
        pop es
.was:   inc word [marked]
.next:  mov di, [es:di]
        cmp di, [first]
        jne .buf
        pop bx
        pop es
        pop cx
        add bx, 8
        dec cx
        jmp .hash
.done:  push cs
        pop es
        mov dx, s_marked
        mov ah, 9
        int 21h
        mov al, [marked]
        call hex2
        jmp nl

upper:  cmp al, 'a'
        jb .u
        cmp al, 'z'
        ja .u
        sub al, 20h
.u:     ret

; dirty: "dirty N", DOS's dirty buffers for drv
dirty:  mov ah, 52h
        int 21h
        les bx, [es:bx + 12h]           ; SysBuffinfo
        mov cx, [es:bx + 4]             ; hash entries
        les bx, [es:bx]                 ; the hash table
        xor dx, dx
.hash:  jcxz .done
        push es
        push bx
        les di, [es:bx + 2]             ; the bucket's first buffer
        mov si, di
.buf:   mov al, [es:di + 4]             ; buf_ID
        cmp al, [drv]
        jne .next
        test byte [es:di + 5], 40h      ; buf_dirty
        jz .next
        inc dx
.next:  mov di, [es:di]                 ; buf_next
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

word_:  lodsb
        cmp al, ' '
        ja word_
        mov byte [si - 1], 0
        ret
skip:   lodsb
        cmp al, ' '
        je skip
        dec si
        ret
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

file:   dw 0
image:  dw 0
back:   dw 0
drv:    db 0
fh:     dw 0
data:   db 'DIRTY DATA, WRITTEN BEFORE THE DISK CHANGE: '
        db 'THEY BELONG TO THE OLD DISK, AND ONLY THERE.  ', 13, 10
        times 100 - ($ - data) db '.'
s_open: db 'open: $'
s_closed: db 'closed: $'
s_back: db 'back: $'
s_stale: db 'stale: $'
s_repl: db 'replaced: $'
s_yes:  db 'yes: $'
s_reuse: db 'reuse: $'
gen:    dw 0
saved:  dw 0
s_files: db ' files $'
s_reason: db 'reason $'
s_pend: db ' pending $'
s_dirty: db 'dirty $'
s_marked: db 'marked $'
fcbname: times 11 db ' '
marked: dw 0
first:  dw 0
bucket: dd 0
s_err:  db 'error $'
s_nl:   db 13, 10, '$'
file2:  times 80 db 0
