; vfd.asm - VFD.COM, vfd16's virtual floppy drive (M7: read-write)
;
; A resident virtual floppy drive for real-mode DOS, backed by
; a raw floppy image file on a local FAT12/FAT16 hard disk (see
; docs/design.md):
;
;   * Up to two drive letters, including A: and B: on a machine with
;     no floppy drive: the program goes resident and points each
;     drive's entry in DOS's
;     current directory structure (CDS) at a drive parameter block (DPB)
;     whose driver is VFD's own block device driver.  The DPB also goes
;     in DOS's chain of DPBs, where DOS looks drives up by number.  A
;     letter DOS has no drive for is added; a "phantom" floppy (A: or B:
;     on IO.SYS's driver with no such drive in the BIOS, which MS-DOS 4
;     keeps on a machine with no floppy drive, and B: beside a single
;     real A:) is replaced; a real floppy drive only when told
;     (--replace); any other drive DOS uses is refused.  UNLOAD puts
;     everything back as it was and frees the memory.
;
;   * Backing-file access without re-entering DOS: MOUNT, an ordinary
;     program running at the prompt, finds the image's clusters (the
;     file's first cluster from its system file table entry, then the
;     host drive's FAT) and records them as runs of host sectors
;     ("extents").  It then reads the whole image both ways, through DOS
;     and through the extents, and mounts nothing unless they agree.
;     After that the driver serves a sector by calling the host drive's
;     own block device driver: no INT 21h, INT 25h or INT 13h from
;     inside a DOS request.
;
;   * The image stays where the extents say for as long as it is
;     mounted (design.md, D9): VFD keeps it open, from the resident
;     copy's PSP, denying others write access, and MOUNT refuses unless
;     DOS enforces that (SHARE).  Then nothing that goes through DOS can
;     delete, truncate, rename or rewrite it, so its clusters can't be
;     given to another file.
;
;   * Media change: MOUNT of another image on the same drive, and EJECT,
;     make the next media check answer "changed", so DOS drops its
;     buffers and asks for the new BPB, which may be of another format.
;
;   * Changing disks from inside a running program (M4, for the
;     chooser): INSERT, or INT 2Fh AL=1 from anywhere, only records the
;     image.  It goes in at the next safe point, the entry of an INT 21h
;     call made while DOS is idle, where the resident copy opens and
;     holds it and checks it as MOUNT does (examine), all with DOS's
;     own calls and never inside a request.  A refused image leaves the
;     drive empty, with the reason in STATUS.
;
;   * The chooser (M5): MOUNT of a directory lists its images, at the
;     prompt.  Ctrl+Alt+F12 (F10 without an enhanced keyboard), taken
;     from the BIOS's keyboard interrupt (INT 15h AH=4Fh, or INT 9 on an
;     XT), opens a popup over the running text-mode program at its next
;     keyboard call (INT 16h); Enter asks for the image chosen, as
;     INSERT does.  It does no disk I/O, and puts the screen back.
;
;   * The hotkey (M6): VFD HOTKEY makes it another (Ctrl, Alt, Shift and
;     a key).  The chooser keeps the keys typed ahead for the program,
;     and puts the keyboard's toggles back.
;
;   * Writes (M7): MOUNT --rw makes the drive writable.  A write goes
;     in place to the image's sectors, through the extents and the host
;     drive's driver, as a read does, and is done when that driver
;     returns; nothing is allocated or extended.  Only on the supported
;     configuration (design.md, D11): DOS 4.00, the host drive on
;     IO.SYS's own driver (checked again before every write), the image
;     held read/write denying all others, DOS's buffers dropped after
;     MOUNT's checks.  Before a --rw drive's image comes out (a disk
;     change, EJECT, UNLOAD), DOS's buffers are written to it, and no
;     file may be open on it to write; else it stays in.  A written
;     image's date and time are made those of when it came out.
;     Without --rw, writes are refused with "write protect".
;
; Needs DOS 3.10 or later (the CDS) and SHARE; tested on GR-DOS (MS-DOS
; 4.00).
;
; Build: nasm -f bin -DVERSION='"0.01"' -o vfd.com vfd.asm
;
; Usage: VFD MOUNT d: image|directory [--replace] [--rw] |
;        VFD INSERT d: image |
;        VFD REFRESH | VFD HOTKEY [combination] | VFD EJECT d: |
;        VFD STATUS | VFD UNLOAD | VFD --help
;
; Every message goes to standard output, so that the tests can check it.
; Exit status: 0 done, 1 bad usage, 2 the operation failed.

        cpu 8086
        org 100h

%ifndef VERSION
%define VERSION "unknown"
%endif

MAXEXT  equ 64                  ; most extents an image may have
NSLOT   equ 2                   ; drives VFD serves
MPX_ID  equ 0D6h                ; INT 2Fh multiplex number
STKFILL equ 0A5h                ; what VFD's stacks start filled with
KBMAX   equ 32                  ; keys typed ahead the chooser keeps
MAXCAT  equ 64                  ; most images the chooser lists
CATDIRSZ equ 68                 ; the directory's full name, and its 0
CROWS   equ 15                  ; the chooser's list lines
CWID    equ 40                  ; and its width, frame included
CHGT    equ CROWS + 2           ; and height

; One drive VFD serves, a "slot": first what MOUNT sets (S.mounted up to
; S.mend: a MOUNT on a resident VFD copies just that into the slot, with
; interrupts off), then what attaching the drive to DOS changed, for
; UNLOAD to put back, and the drive's DPB.  The driver's unit number is
; the slot's.
struc S
.mounted:   resb 1              ; 1: an image is in the drive
.changed:   resb 1              ; 1: the next media check says "changed"
.pending:   resb 1              ; 1: ppath goes in at the next safe point
.reason:    resb 1              ; why the last insertion was refused (E_)
.drive:     resb 1              ; the drive (0 = A:)
.hostdrv:   resb 1              ; the drive the image is on
.hostunit:  resb 1              ; its unit on its driver
.rw:        resb 1              ; 1: mounted --rw (M7): writes go to the
                                ; image (each image put in the drive)
.hostdpb:   resd 1              ; its DPB, where the driver is looked up
                                ; at every request (design.md, D11 S2)
.dpbdrv:    resw 1              ; dpb_driver_addr's offset in a DPB
.imghandle: resw 1              ; the image, open in the resident PSP
.imgsecs:   resw 1              ; sectors in the image
.nextent:   resw 1
.extents:   resb MAXEXT * 6     ; dword host sector, word count
.bpb:       resb 26             ; the image's BPB, as BUILD BPB returns it
.imgpath:   resb 128
.wrote:     resb 1              ; 1: written since it went in (its date
                                ; and time are set when it comes out)
.stamperr:  resb 1              ; the DOS error setting them failed with,
                                ; for the image the last insertion took
                                ; out (0: none; STATUS reports it)
.openwr:    resb 1              ; 1: files were open on the drive for
                                ; writing when the last insertion took
                                ; its image out (STATUS says so)
.mend:
.order:     resb 1              ; 0: free; else 1, 2: the order attached
.oldnumio:  resb 1              ; the number of block drives before
.setnumio:  resb 1              ; and after attaching
.force:     resb 1              ; 1: the pending insertion may take out
                                ; an image with files open on it to
                                ; write, if .fgen is still .gen (INT
                                ; 2Fh AL=5: the user said yes to it)
.gen:       resw 1              ; counted up at every change of the
                                ; image in the drive (or out of it)
.fgen:      resw 1              ; the .gen the user said yes for
.olddpb:    resd 1              ; the DPB ours replaced in the chain, or 0
.oldlink:   resd 1              ; the link in the chain pointing at ours
.oldcds:    resb 58h            ; DOS's CDS entry for the drive
.dpb:       resb 40             ; the drive's DPB (DOS keeps it up to date)
endstruc

; Why an image was refused (MOUNT) or an insertion failed: the transient
; part's errmsg table has the message for each.
E_NOSFT    equ 1                ; (MOUNT says these without the name)
E_NOTLOCAL equ 2
E_SELFHOST equ 3
E_ONVFD    equ 4
E_SECSIZE  equ 5
E_NOSHARE  equ 6
E_NOPROBE  equ 7
E_OPEN     equ 8
E_BADSIZE  equ 9
E_BADBPB   equ 10
E_NOBPB    equ 11
E_FRAG     equ 12
E_CHAIN    equ 13
E_FATCOPIES equ 14
E_READFAT  equ 15
E_READIMG  equ 16
E_DIFFER   equ 17
E_CRIT     equ 18
E_CLEANUP  equ 19               ; an image VFD is done with will still not close
                                ; (from here on, the drive keeps its image)
E_WFILES   equ 20               ; files open for writing on a --rw drive,
                                ; and the user did not say yes to the
                                ; change (INT 2Fh AL=5; MOUNT, INSERT,
                                ; EJECT ask, or take --force)
E_FLUSH    equ 21               ; DOS's buffers could not be written to it
E_DOSVER   equ 22               ; --rw: not a DOS version VFD has tested
E_DRIVER   equ 23               ; --rw: the host not on IO.SYS's driver
E_NORW     equ 24               ; --rw: the image will not open read/write
E_XLINK    equ 25               ; --rw: another file shares its clusters
E_VOLCHK   equ 26               ; --rw: the host's directories cannot be
                                ; walked to check that

        jmp main

; ======================================================================
; Resident part: everything up to resident_end stays in memory.
; ======================================================================

        align 2
devhdr: dw -1, -1               ; not in the device chain
        dw 2040h                ; block device; the driver, not the FAT,
                                ; gives the media byte (no FAT read for
                                ; BUILD BPB); generic IOCTL (CHKDSK asks
                                ; for the device parameters)
        dw strategy
        dw interrupt
        db NSLOT                ; units
        db 'VFD16  '

reqptr:   dd 0                  ; DOS's request header
old2f:    dd 0
old21:    dd 0
old13:    dd 0
old9:     dd 0
old16:    dd 0
old15:    dd 0
indos:    dd 0                  ; DOS's InDOS flag (the critical error
                                ; flag is the byte before it, DOS 3.1+)
work:     db 0                  ; 1: an insertion is pending
inserts:  dw 0                  ; insertions carried out (INT 2Fh AL=3)
; handles of the resident PSP that DOS would not close (FFFFh: none),
; kept until a close succeeds.  Every insertion, MOUNT, EJECT and
; UNLOAD first closes them all, and goes on only if the table is empty;
; then it adds at most NLEAK (an insertion: the sharing probe's handle,
; a refused image's, the old image's; MOUNT: one), so no entry is ever
; overwritten.
NLEAK     equ 3
leaks:    times NLEAK dw 0FFFFh
inwork:   db 0                  ; 1: the safe point is running
cliact:   db 0                  ; 1: a VFD command is running
busy13:   db 0                  ; INT 13h calls in progress
drvbusy:  db 0                  ; 1: VFD's driver is serving a request
pslot:    dw 0                  ; the slot ppath is for
ppath:    times 128 db 0        ; the image to insert (INSERT, the chooser)
rcrit:    db 0                  ; a critical error in the safe point
iosysdrv: dd 0                  ; IO.SYS's block driver: the last block
                                ; device in DOS's device chain, in
                                ; IO.SYS's segment (find_iosys), or 0
firstdrv: dd 0                  ; the first DPB's driver when VFD was
                                ; installed (phantom: VFD's DPB may be
                                ; first later)
curreq:   dd 0                  ; the request the driver is serving
iocmd:    db 4                  ; img_io's: INPUT (4), OUTPUT (8), OUTPUT
                                ; with verify (9)
sfsize:   dw 0                  ; an SFT entry's size (DOS 3, 4: check_dos)
tdpb:     dd 0                  ; files_open's DPB
fowr:     db 0                  ; files_open: 1, only those open to write
owr:      db 0                  ; insert: files open on the drive to write
iforce:   db 0                  ; insert: the slot's .force and .fgen,
ifgen:    dw 0                  ; as the request came
rlol:     dd 0                  ; DOS's list of lists (check_dos), for
                                ; files_open from the chooser, which
                                ; may not call DOS
savess:   dw 0
savesp:   dw 0
rd_sec:   dw 0
rd_left:  dw 0
rd_done:  dw 0
hostpkt:  times 32 db 0         ; request header for the host driver
hstrat:   dd 0                  ; the host driver's entries, for one call
hintr:    dd 0

; examine's work (MOUNT's, in the transient copy, and the safe point's)
handle:   dw 0                  ; the image, open in the current PSP
vfdseg:   dw 0                  ; the resident VFD's segment, or 0
firclus:  dw 0
fsize:    dd 0
stdbpb:   dw 0                  ; the standard format of the image's size
spc:      dw 0                  ; the host's sectors a cluster
shift:    db 0, 0
firstfat: dw 0
firstsec: dw 0
maxclus:  dw 0
fatsecs:  dw 0
nfats:    db 0, 0
need:     dw 0
clus:     dw 0
fnclus:   dw 0
fnoff:    dw 0
fnsec:    dw 0
fnval:    dw 0
cache0:   dw 0                  ; the host sector in buf0 (FFFFh: none)
cache1:   dw 0                  ; and in buf1
xsec:     dw 0
spss:     dw 0                  ; the safe point's caller's stack
spsp:     dw 0
spsp_psp: dw 0                  ; the caller's PSP
sv23:     dd 0
sv24:     dd 0
dpl:      times 11 dw 0         ; the caller's extended error (5D0Ah)

slots:    times NSLOT * S_size db 0

; the chooser (M5): the catalog MOUNT of a directory made, at the prompt
; (design.md, "Directory catalog"), and the popup's state
hotscan:  db 58h                ; the hotkey's key (scan code): F12 (58h),
                                ; or F10 (44h) with no enhanced keyboard,
                                ; until VFD HOTKEY changes it
hotmods:  db 0Ch                ; and its modifiers, exactly: Ctrl 04h,
                                ; Alt 08h, Shift (either) 01h
kbmode:   db 0                  ; where the hotkey is taken: 1 at INT 15h
                                ; AH=4Fh (the BIOS says it calls it: AT
                                ; and later), 2 at INT 9 (an IBM PC or
                                ; XT by its model byte, whose keyboard
                                ; latch can be read twice), 0 nowhere:
                                ; no hotkey
popreq:   db 0                  ; 1: the hotkey was pressed
hotdown:  db 0                  ; 1: and is still down
inchoose: db 0                  ; 1: the chooser is open
catslot:  dw 0                  ; the slot the catalog is for (0: none)
catn:     db 0                  ; images listed
catmore:  dw 0                  ; and found past MAXCAT, not listed
catdir:   times CATDIRSZ db 0   ; the directory's full name
catalog:  times MAXCAT * 12 db 0  ; each: FCB-style name (11), format
ktog:     db 0                  ; the chooser: the toggles it found,
kbn:      dw 0                  ; and the keys typed ahead (kb_take)
kbsave:   times KBMAX dw 0
csel:     db 0                  ; the line selected
bpi:      db 0                  ; build_path's entry
ctop:     db 0                  ; the first line shown
ccur:     db 0                  ; the image in the drive (FFh: none)
cfr:      db 0                  ; the frame's attribute
vseg:     dw 0                  ; video memory
vcols:    dw 0                  ; columns
vstart:   dw 0                  ; the page's start in video memory
vorig:    dw 0                  ; the popup's top left, in it
vpage:    db 0, 0
curpos:   dw 0                  ; the cursor's position and shape
curshape: dw 0
chss:     dw 0                  ; the caller's stack
chsp:     dw 0
chpath:   times CATDIRSZ + 14 db 0  ; the image chosen: catdir\NAME.EXT
lbuf:     times CWID db 0         ; a line being drawn
sizes:    db ' 160K', ' 180K', ' 320K', ' 360K', ' 720K', ' 1.2M', '1.44M', '2.88M'

; ----------------------------------------------------------------------
; INT 2Fh, AH=MPX_ID.  Every call returns with the caller's flags (IRET);
; other calls are passed on with them too.
;   AL=0  installation check: AL=FFh, BX:CX = 'VF','D1', ES = the
;         resident segment.
;   AL=1  insert: BL = a VFD drive (0 = A:), DS:SI = the image's full
;         name (ASCIIZ, at most 127 characters).  Only recorded, with
;         interrupts off, so it may be called from an interrupt handler
;         (M5's chooser): the image goes in at the next safe point (see
;         int21).  One at a time: asked again for the same drive before
;         then, the later image wins.  AL=0 recorded, 1 not a VFD drive,
;         2 name too long, 3 busy (another drive's insertion pending, or
;         one going in now).  On a --rw drive with files open on it to
;         write, the insertion is refused at the safe point (E_WFILES):
;         a program writing through them after the change would write
;         to the next disk, which can damage its image.
;   AL=2  cancel: BL = a VFD drive; its pending insertion, if any, is
;         dropped.  AL=0, or 1 not a VFD drive.  Also from an interrupt.
;   AL=3  query: BL = a VFD drive.  AL=0, or 1 not a VFD drive; AH bit 0
;         an insertion pending for it, bit 1 an image in it, bit 2 an
;         insertion going in now (any drive), bit 3 the driver busy,
;         bit 4 files were open on it for writing when its last
;         insertion took its image out (M8: not a refusal, as with a
;         floppy; since the review, only with a yes); BH = why its last
;         insertion was refused (E_, 0 none); CX = the insertions
;         carried out so far (any drive).
;   AL=4  stacks: AL=0; BX, CX, DX = the bytes of the driver's, the safe
;         point's and the chooser's stacks never used so far (for the
;         tests: 0, one has been filled).
;   AL=5  insert, the user having said yes to a change with files open
;         on the drive to write: as AL=1, DX = the drive's generation
;         (AL=6) when the user was asked.  The insertion goes on
;         with such files open only if the generation is still DX at
;         the safe point (no change since); the yes is for this
;         request alone: a later AL=1 or AL=5 for the drive, a cancel,
;         or the insertion carried out drop it.
;   AL=6  generation: BL = a VFD drive.  AL=0, DX = its generation,
;         counted up at every change of the image in it (or out of
;         it); or AL=1, not a VFD drive.  Also from an interrupt.

int2f:  pushf
        cmp ah, MPX_ID
        jne .chain
        cmp al, 6
        ja .chain
        popf
        push di
        push es
        cld
        cmp al, 4
        je .stacks
        cmp al, 0
        jne .slot
        pop es
        pop di
        mov al, 0FFh
        mov bx, 'VF'
        mov cx, 'D1'
        push cs
        pop es
        iret
.chain: popf
        jmp far [cs:old2f]
.slot:  push cs                         ; DI = BL's slot
        pop es
        mov di, slots
        push cx
        mov cx, NSLOT
.find:  cmp byte [es:di + S.order], 0
        je .nexts
        cmp [es:di + S.drive], bl
        je .found
.nexts: add di, S_size
        loop .find
        pop cx
        mov al, 1
        jmp .ret
.found: pop cx
        cmp al, 2
        jb .insert
        je .cancel
        cmp al, 5
        je .insert
        ja .gen
        mov ah, [es:di + S.pending]     ; query
        cmp byte [es:di + S.mounted], 0
        je .q1
        or ah, 2
.q1:    cmp byte [es:inwork], 0
        je .q2
        or ah, 4
.q2:    cmp byte [es:drvbusy], 0
        je .q3
        or ah, 8
.q3:    cmp byte [es:di + S.openwr], 0
        je .q4
        or ah, 10h
.q4:    mov bh, [es:di + S.reason]
        mov cx, [es:inserts]
        mov al, 0
        jmp .ret
.gen:   mov dx, [es:di + S.gen]
        mov al, 0
        jmp .ret
.cancel:
        call cancel
        mov al, 0
        jmp .ret
.stacks:
        push si
        mov si, drvstack
        mov di, stacktop
        call stack_unused
        mov bx, ax
        mov si, spstack
        mov di, spstacktop
        call stack_unused
        mov cx, ax
        mov si, chstack
        mov di, chstacktop
        call stack_unused
        mov dx, ax
        pop si
        mov al, 0
        jmp .ret
.insert:
        push bx
        push cx
        push si
        mov ah, al                      ; 1, or 5: with a yes
        mov bx, di
        cli
        mov al, 3                       ; another drive's is pending, or
        cmp byte [es:inwork], 0         ; going in now
        jne .busy
        cmp byte [es:work], 0
        je .free
        cmp bx, [es:pslot]
        jne .busy
.free:  mov di, ppath
        mov cx, 128
.copy:  lodsb
        stosb
        test al, al
        loopnz .copy
        jz .ok
        mov di, bx                      ; too long: nothing
        call cancel
        mov al, 2
        jmp .busy
.ok:    mov [es:pslot], bx
        mov byte [es:bx + S.pending], 1
        mov byte [es:bx + S.force], 0   ; this request's yes, or none
        cmp ah, 5
        jne .noyes
        mov byte [es:bx + S.force], 1
        mov [es:bx + S.fgen], dx
.noyes: mov byte [es:work], 1
        mov al, 0
.busy:  mov ah, MPX_ID
        pop si
        pop cx
        pop bx
.ret:   pop es
        pop di
        iret

; stack_unused: AX = the bytes from CS:SI up to CS:DI still STKFILL (a
; stack's never used, from its bottom).  SI destroyed.
stack_unused:
        mov ax, si
.l:     cmp si, di
        jae .e
        cmp byte [cs:si], STKFILL
        jne .e
        inc si
        jmp .l
.e:     sub si, ax
        mov ax, si
        ret

; cancel: drop slot DI's (ES = CS) pending insertion, keeping work and
; pslot in step; interrupts off meanwhile
cancel: pushf
        cli
        mov byte [es:di + S.force], 0   ; a yes is for its request alone
        cmp byte [es:di + S.pending], 0
        je .r
        mov byte [es:di + S.pending], 0
        cmp di, [es:pslot]
        jne .r
        mov byte [es:work], 0
.r:     popf
        ret

; ----------------------------------------------------------------------
; INT 13h: counts the calls in progress, so that the safe point never
; reads a host disk while a BIOS disk call is under way (an INT 21h made
; from an interrupt handler that interrupted one).  The BIOS gets the
; caller's flags.

int13:  pushf
        inc byte [cs:busy13]
        popf
        pushf
        call far [cs:old13]
        pushf
        dec byte [cs:busy13]
        popf
        retf 2

; ----------------------------------------------------------------------
; The hotkey (Ctrl+Alt+F12, or F10), while there is a catalog, is taken
; from the keyboard and recorded (popreq); nothing else is done there.
; Every other key goes on to the BIOS, the hotkey too when there is no
; catalog.  Where the BIOS's INT 9 offers each scan code to INT 15h
; AH=4Fh (it says so: AT and later), it is taken there: the BIOS has
; read the keyboard, and is told to drop the key (CF clear).  On an IBM
; PC or XT (its model byte), whose BIOS does not, INT 9 looks at the
; scan code first (port 60h, which an XT's keyboard latch keeps for the
; BIOS to read again; not so an AT's controller, where a read takes
; the byte).  On anything else there is no hotkey (kbmode 0).  Whatever
; is passed on gets the caller's registers and flags, as they came.

int15:  pushf
        cmp ah, 4Fh
        jne .chain
        cmp byte [cs:kbmode], 1
        jne .chain
        call ishot
        jne .chain
        popf
        push bp
        mov bp, sp
        and byte [bp + 6], 0FEh         ; CF clear: the BIOS drops it
        pop bp                          ; (the only flag changed)
        iret
.chain: popf
        jmp far [cs:old15]

int9:   pushf
        cmp byte [cs:kbmode], 2
        jne .chain
        push ax
        in al, 60h
        call ishot
        jne .pchain
        in al, 61h                      ; taken: acknowledge it to the
        mov ah, al                      ; keyboard, the XT's way, and
        or al, 80h                      ; end the interrupt
        out 61h, al
        mov al, ah
        out 61h, al
        mov al, 20h
        out 20h, al
        pop ax
        popf
        iret
.pchain:
        pop ax
.chain: popf
        jmp far [cs:old9]

; ishot: is scan code AL the hotkey, with exactly its modifiers down
; (Ctrl, Alt, either Shift) and a catalog to choose from?  ZF if so:
; the key is taken, and the chooser asked for (popreq).  Once taken, the
; key is taken until it is released, whatever the modifiers do meanwhile
; (its repeats ask for nothing more; letting them through would type
; it); a press after that needs the modifiers again.  Its release goes
; on to the BIOS, which ignores it.
ishot:  push ax
        mov ah, [cs:hotscan]
        or ah, 80h
        cmp al, ah
        jne .make
        mov byte [cs:hotdown], 0        ; released
        jmp .not
.make:  cmp al, [cs:hotscan]
        jne .not
        cmp byte [cs:hotdown], 0        ; held down since it was taken:
        jne .hot                        ; taken, whatever the modifiers
        push ds
        xor ax, ax
        mov ds, ax
        mov al, [417h]                  ; the shift flags: Ctrl, Alt and
        pop ds                          ; Shift (either: 01h)
        mov ah, al
        and al, 0Ch
        test ah, 03h
        jz .ns
        or al, 01h
.ns:    cmp al, [cs:hotmods]
        jne .not
        cmp word [cs:catslot], 0
        je .not
        mov byte [cs:hotdown], 1
        mov byte [cs:popreq], 1
.hot:   pop ax
        cmp al, al                      ; ZF
        ret
.not:   pop ax
        or sp, sp                       ; ZF clear (SP is never 0)
        ret

; ----------------------------------------------------------------------
; INT 16h: where the chooser opens.  A program waiting for a key (AH=00h
; or 10h, as an installer asking for the next disk does) waits here, so
; that the hotkey is seen at once: the BIOS is asked whether a key is
; there (AH=01h, 11h), and if not the CPU halts until the next interrupt.
; At every read or check of the keyboard, a hotkey pressed opens the
; chooser (trychoose).  The BIOS gets the caller's registers and flags.
; With no catalog every call goes straight to the BIOS.

int16:  pushf
        cmp word [cs:catslot], 0
        je .chain
        cmp ah, 00h
        je .wait
        cmp ah, 10h
        je .wait
        cmp ah, 01h
        je .peek
        cmp ah, 11h
        je .peek
.chain: popf
        jmp far [cs:old16]
.peek:  call trychoose
        jmp .chain
.wait:  call trychoose
        push ax
        inc ah                          ; 01h, 11h: a key there?
        pushf
        call far [cs:old16]
        pop ax
        jnz .chain                      ; yes: the BIOS reads it
        cli                             ; none: but did one come since
        push ds                         ; the BIOS looked (its buffer's
        push ax                         ; head and tail), or the hotkey?
        xor ax, ax
        mov ds, ax
        mov ax, [41Ah]
        cmp ax, [41Ch]
        pop ax
        pop ds
        jne .wait
        call chooseok                   ; the chooser could open now?
        je .wait                        ; (a request held off by
                                        ; something busy waits, asleep:
                                        ; each interrupt wakes the loop
                                        ; to look again)
        sti                             ; interrupts on only as HLT runs:
        hlt                             ; one now wakes it
        jmp .wait

; trychoose: open the chooser if the hotkey was pressed and VFD is not
; busy: no request being served, no BIOS disk call, no insertion going
; in, no VFD command running, the chooser not already open; else later.
; It does no disk I/O and calls no DOS (D5), so DOS may be busy.  On its
; own stack; every register kept.
trychoose:
        call chooseok
        jne .r
        pushf
        cli
        mov byte [cs:inchoose], 1
        mov byte [cs:popreq], 0
        mov [cs:chss], ss
        mov [cs:chsp], sp
        push cs
        pop ss
        mov sp, chstacktop
        sti
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push bp
        push ds
        push es
        push cs
        pop ds
        cld
        call chooser
        pop es
        pop ds
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        cli
        mov ss, [cs:chss]
        mov sp, [cs:chsp]
        mov byte [cs:popreq], 0         ; the hotkey again inside: no
        mov byte [cs:inchoose], 0
        popf
.r:     ret

; chooseok: ZF if the hotkey was pressed and nothing stands in the way
; of the chooser opening now (trychoose's conditions); else ZF clear.
; Registers kept.
chooseok:
        cmp byte [cs:popreq], 0
        je .no
        push ax
        mov al, [cs:inchoose]
        or al, [cs:drvbusy]
        or al, [cs:busy13]
        or al, [cs:inwork]
        or al, [cs:cliact]
        pop ax
        ret
.no:    or sp, sp                       ; ZF clear (SP is never 0)
        ret

; chooser: the popup.  Text modes only (0 to 3, and 7), on a screen
; and page it fits in: else nothing is touched.  The area under it, the cursor's position and
; shape are saved and put back.  Keys come from the BIOS (old16): Up,
; Down, PgUp, PgDn, Home, End move; Enter asks for the image (INT 2Fh
; AL=1: recorded, in at the next safe point) and closes; Esc closes.
chooser:
        xor ax, ax
        mov es, ax
        mov al, [es:449h]               ; the video mode
        mov bx, 0B800h
        mov cl, 1Fh                     ; white on blue
        cmp al, 3
        jbe .text
        mov bx, 0B000h
        mov cl, 07h
        cmp al, 7
        je .text
.no:    ret                             ; graphics: declined
.text:  mov [vseg], bx
        mov [cfr], cl
        mov al, [es:462h]               ; the page: one of 8
        cmp al, 8
        jae .no
        mov [vpage], al
        mov ax, [es:44Ah]               ; columns: CWID at least
        cmp ax, CWID
        jb .no
        mov [vcols], ax
        mov cl, 25                      ; rows: 25 on a BIOS that does not
        cmp byte [es:487h], 0           ; keep them (no EGA's state: a
        je .rows                        ; CGA's or MDA's), else the BIOS's
        mov cl, [es:484h]               ; (rows - 1)
        inc cl
        jz .no
.rows:  cmp cl, CHGT                    ; CHGT at least (CL kept below)
        jb .no
        mov al, cl                      ; the screen's bytes: within the
        xor ah, ah                      ; page size the BIOS keeps (BDA
        mul word [vcols]                ; 44Ch)
        test dx, dx
        jnz .no
        shl ax, 1
        jc .no
        mov bx, [es:44Ch]
        cmp ax, bx
        ja .no
        mov al, [vpage]                 ; the page starts where the BIOS
        xor ah, ah                      ; puts it (page x size, BDA 44Eh),
        mul bx                          ; even, and ends inside the
        test dx, dx                     ; adapter's memory: 32K on an EGA
        jnz .no                         ; or later (BDA 487h), else 16K
        cmp ax, [es:44Eh]               ; (CGA, B800h) or 4K (MDA, B000h)
        jne .no
        test al, 1
        jnz .no
        mov [vstart], ax
        add ax, bx
        jc .no
        mov dx, 8000h
        cmp byte [es:487h], 0
        jne .lim
        mov dx, 4000h
        cmp word [vseg], 0B800h
        je .lim
        mov dx, 1000h
.lim:   cmp ax, dx
        ja .no
        sub cl, CHGT                    ; the popup's top left: centred
        shr cl, 1
        mov al, cl
        xor ah, ah
        mul word [vcols]
        mov bx, [vcols]
        sub bx, CWID
        shr bx, 1
        add ax, bx
        shl ax, 1
        add ax, [vstart]
        mov [vorig], ax
        call kb_take                    ; the keyboard first: if the
        jc .no                          ; BIOS's buffer will not do, no
        mov ah, 3                       ; the cursor, then hidden
        mov bh, [vpage]
        int 10h
        mov [curpos], dx
        mov [curshape], cx
        mov ah, 1
        mov cx, 2000h
        int 10h
        call area_save
        call find_current
        mov al, [ccur]
        cmp al, [catn]
        jb .sel
        xor al, al
.sel:   mov [csel], al
        mov byte [ctop], 0
.loop:  call scroll
        call draw
        xor ah, ah                      ; a key
        pushf
        call far [cs:old16]
        cmp ah, 01h                     ; Esc (any shift: AH)
        je .done
        cmp ah, 1Ch                     ; Enter
        je .enter
        cmp ah, 0E0h                    ; keypad Enter (AH=10h's way)
        je .kpe
        mov bl, [csel]
        mov bh, [catn]
        dec bh                          ; the last line (FFh: none)
        cmp ah, 48h
        je .up
        cmp ah, 50h
        je .down
        cmp ah, 49h
        je .pgup
        cmp ah, 51h
        je .pgdn
        cmp ah, 47h
        je .home
        cmp ah, 4Fh
        je .end
        jmp .loop
.kpe:   cmp al, 0Dh
        je .enter
        jmp .loop
.up:    sub bl, 1
        jnc .set
.home:  xor bl, bl
        jmp .set
.down:  cmp bl, bh
        jge .loop
        inc bl
        jmp .set
.pgup:  sub bl, CROWS
        jnc .set
        xor bl, bl
        jmp .set
.pgdn:  cmp bh, 0FFh
        je .loop
        add bl, CROWS
        cmp bl, bh
        jbe .set
.end:   mov bl, bh
        cmp bl, 0FFh
        je .loop
.set:   mov [csel], bl
        jmp .loop
.enter: cmp byte [catn], 0
        je .loop
        mov al, [csel]
        call build_path
        call risky                      ; files open to write: ask first
        mov ax, MPX_ID << 8 | 1
        jnc .ask
        call confirm
        jc .loop                        ; no: back to the list
        mov ax, MPX_ID << 8 | 5         ; yes, for this generation (DX)
.ask:   mov bx, [catslot]
        mov bl, [bx + S.drive]
        mov si, chpath
        int 2Fh
        test al, al
        jz .done
        mov ax, 0E07h                   ; refused (busy): a beep, and
        mov bh, [vpage]                 ; the chooser stays
        int 10h
        jmp .loop
.done:  call area_restore
        mov ah, 1
        mov cx, [curshape]
        int 10h
        mov ah, 2
        mov bh, [vpage]
        mov dx, [curpos]
        int 10h
        jmp kb_give                     ; the keyboard the program's again

; risky: CF if the catalog's drive is --rw, has an image, and a file is
; open on it to write (files_open, from memory: DOS may be busy), DX =
; its generation, read first.  What it sees may change before the safe
; point, which looks again, and refuses a change it was not told yes to.
risky:  mov bx, [catslot]
        mov dx, [bx + S.gen]
        cmp byte [bx + S.rw], 0
        je .no
        cmp byte [bx + S.mounted], 0
        je .no
        push dx
        lea ax, [bx + S.dpb]
        mov dx, cs
        mov byte [fowr], 1
        call files_open
        mov byte [fowr], 0
        pop dx
        ret
.no:    clc
        ret

; confirm: the question over the list, until Y (CF clear, yes), or N,
; Esc or Enter (CF, no: the default).  Other keys do nothing.  DX kept.
confirm:
        push dx
        mov dl, 1
.row:   push dx
        push ds
        pop es
        mov di, lbuf
        mov cx, CWID
        mov al, ' '
        rep stosb
        mov byte [lbuf], 0BAh
        mov byte [lbuf + CWID - 1], 0BAh
        mov bl, dl
        xor bh, bh
        shl bx, 1
        mov si, [m_ask - 2 + bx]
        test si, si
        jz .put
        mov di, lbuf + 3
        call lcopy
.put:   pop dx
        push dx
        mov ah, [cfr]
        call putline
        pop dx
        inc dl
        cmp dl, CROWS + 1
        jb .row
.key:   xor ah, ah
        pushf
        call far [cs:old16]
        cmp ah, 01h                     ; Esc
        je .no
        cmp al, 0Dh                     ; Enter (either)
        je .no
        and al, 0DFh
        cmp al, 'N'
        je .no
        cmp al, 'Y'
        jne .key
        pop dx
        clc
        ret
.no:    pop dx
        stc
        ret

; kb_take: the program's keyboard state, kept from the chooser before it
; touches anything: the lock and Insert toggles (BDA 417h, bits 4 to 7),
; and the keys typed ahead in the BIOS's buffer, which is emptied, so
; that the chooser reads only keys typed at it.  CF (and nothing
; changed) if the buffer is not one VFD can use (kbring), or holds more
; than KBMAX keys: the chooser does not open.
kb_take:
        push ds
        push bp
        mov ax, 40h
        mov ds, ax
        cli
        call kbring
        jc .r
        cmp cx, KBMAX
        ja .bad
        mov [cs:kbn], cx
        mov al, [17h]
        and al, 0F0h
        mov [cs:ktog], al
        mov [1Ah], di                   ; head = tail: empty
        xor bp, bp
.c:     jcxz .e
        mov ax, [si]
        mov [cs:kbsave + bp], ax
        add bp, 2
        add si, 2
        cmp si, dx
        jb .w
        mov si, bx
.w:     dec cx
        jmp .c
.e:     clc
        jmp .r
.bad:   stc
.r:     sti
        pop bp
        pop ds
        ret

; kb_give: the chooser's last act, after the screen and cursor are back:
; the toggles as they were, and the keys typed ahead back in the buffer,
; ahead of any typed since (as the chooser closed).  The saved keys come
; first: if the buffer cannot hold them all, the newest keys go (those
; typed since first, then the latest of the saved ones).  If the buffer
; is no longer one VFD can use, it is left alone (the keys are lost).
; The BIOS's own state of the keys held down (BDA 418h, 496h) is not
; touched: it is the keyboard's as it is now.
kb_give:
        push ds
        push bp
        mov ax, 40h
        mov ds, ax
        cli
        mov al, [17h]
        and al, 0Fh
        or al, [cs:ktog]
        mov [17h], al
        call kbring
        jc .r
        mov ax, dx                      ; the most it holds
        sub ax, bx
        shr ax, 1
        dec ax
        mov bp, [cs:kbn]                ; the saved keys: as many as fit
        cmp bp, ax
        jbe .k
        mov bp, ax
.k:     sub ax, bp                      ; room for those typed since:
        cmp cx, ax                      ; the newest go
        jbe .back
        mov cx, ax
        mov di, si
.adv:   jcxz .tail
        add di, 2
        cmp di, dx
        jb .a
        mov di, bx
.a:     dec cx
        jmp .adv
.tail:  mov [1Ch], di
.back:  mov cx, bp                      ; the head back over the saved
        shl bp, 1                       ; keys, the last of them first
.b:     jcxz .head
        sub si, 2
        cmp si, bx
        jae .s
        mov si, dx
        sub si, 2
.s:     sub bp, 2
        mov ax, [cs:kbsave + bp]
        mov [si], ax
        dec cx
        jmp .b
.head:  mov [1Ah], si
.r:     sti
        pop bp
        pop ds
        ret

; kbring: the BIOS's keyboard buffer (DS = 40h, interrupts off): BX its
; start, DX its end (offsets in 40h), SI the head, DI the tail, CX the
; keys in it; CF if it is not one VFD can use, and then it is not to be
; touched.  The buffer is the PC's (1Eh to 3Eh: BDA 480h and 482h say
; so, or are both 0 on a BIOS that does not keep them), or one put by a
; keyboard enhancer at 200h or above (in 40h: past the BIOS's and DOS's
; data, 400h to 5FFh), with room for 16 keys at least; its start and
; end even, the head and tail inside it, on a key.
kbring:
        mov bx, [80h]
        mov dx, [82h]
        mov ax, bx
        or ax, dx
        jnz .given
        mov bx, 1Eh                     ; not kept: the PC's own
        mov dx, 3Eh
.given: cmp bx, 1Eh
        jne .ext
        cmp dx, 3Eh
        je .ptrs
.ext:   cmp bx, 200h
        jb .bad
        mov ax, dx
        sub ax, bx
        jb .bad
        cmp ax, 32
        jb .bad
        mov ax, bx
        or ax, dx
        test al, 1
        jnz .bad
.ptrs:  mov ax, [1Ah]
        call kbin
        jc .r
        mov si, ax
        mov ax, [1Ch]
        call kbin
        jc .r
        mov di, ax
        mov cx, di                      ; the keys: (tail - head) / 2,
        sub cx, si                      ; around the end
        jae .n
        add cx, dx
        sub cx, bx
.n:     shr cx, 1
        clc
.r:     ret
.bad:   stc
        ret

; kbin: CF unless AX is a key's place in the buffer BX to DX
kbin:   cmp ax, bx
        jb .bad
        cmp ax, dx
        jae .bad
        test al, 1
        jnz .bad
        clc
        ret
.bad:   stc
        ret

; scroll: ctop such that csel is shown
scroll: mov al, [csel]
        cmp al, [ctop]
        jae .below
        mov [ctop], al
        ret
.below: sub al, CROWS - 1
        jbe .r
        cmp al, [ctop]
        jbe .r
        mov [ctop], al
.r:     ret

; build_path: chpath = catdir\ and entry AL's name, NAME.EXT
build_path:
        mov [bpi], al
        push ds
        pop es
        mov di, chpath
        mov si, catdir
.dir:   lodsb
        stosb
        test al, al
        jnz .dir
        dec di
        cmp byte [di - 1], '\'
        je .name
        mov al, '\'
        stosb
.name:  mov al, [bpi]
        call entry_si
        mov cx, 8
.n:     lodsb
        cmp al, ' '
        je .ext
        stosb
        loop .n
.ext:   mov al, [bpi]
        call entry_si
        add si, 8
        cmp byte [si], ' '
        je .end
        mov al, '.'
        stosb
        mov cx, 3
.e:     lodsb
        cmp al, ' '
        je .end
        stosb
        loop .e
.end:   mov byte [di], 0
        ret

; entry_si: SI = the catalog entry csel... AL keeps its number
entry_si:
        push ax
        mov ah, 12
        mul ah
        add ax, catalog
        mov si, ax
        pop ax
        ret

; find_current: ccur = the entry whose full name is the image in the
; catalog's drive, or FFh
find_current:
        mov byte [ccur], 0FFh
        mov bx, [catslot]
        cmp byte [bx + S.mounted], 0
        je .r
        xor al, al
.l:     cmp al, [catn]
        jae .r
        push ax
        call build_path
        mov si, chpath
        mov bx, [catslot]
        lea di, [bx + S.imgpath]
.c:     mov ah, [si]                    ; as DOS compares names: a-z
        call upper_ah                   ; as A-Z (the name the insertion
        mov dl, ah                      ; call was given is kept as it
        mov ah, [di]                    ; came)
        call upper_ah
        cmp ah, dl
        jne .no
        inc si
        inc di
        test ah, ah
        jnz .c
        pop ax
        mov [ccur], al
        ret
.no:    pop ax
        inc al
        jmp .l
.r:     ret

upper_ah:
        cmp ah, 'a'
        jb .r
        cmp ah, 'z'
        ja .r
        sub ah, 20h
.r:     ret

; area_save, area_restore: the screen under the popup, to and from chbuf
area_save:
        push ds
        mov si, [vorig]
        mov di, chbuf
        push ds
        pop es
        mov dx, [vcols]
        mov ds, [vseg]
        mov bx, CHGT
.l:     push si
        mov cx, CWID
        rep movsw
        pop si
        add si, dx
        add si, dx
        dec bx
        jnz .l
        pop ds
        ret
area_restore:
        mov di, [vorig]
        mov si, chbuf
        mov dx, [vcols]
        mov es, [vseg]
        mov bx, CHGT
.l:     push di
        mov cx, CWID
        rep movsw
        pop di
        add di, dx
        add di, dx
        dec bx
        jnz .l
        ret

; draw: the frame, the title, the list and the help line
draw:   mov di, lbuf                    ; the top: the drive and directory
        mov al, 0C9h
        mov ah, 0BBh
        call frameline
        mov di, lbuf + 2
        mov si, m_ctitle
        call lcopy
        mov bx, [catslot]
        mov al, [bx + S.drive]
        add al, 'A'
        stosb
        mov al, ':'
        stosb
        mov al, ' '
        stosb
        mov si, catdir                  ; as much as fits, from its end
        call strlen_si
        cmp cx, CWID - 13
        jbe .dir
        add si, cx
        sub si, CWID - 16
        mov ax, '..'
        stosw
        stosb
.dir:   call lcopy
        mov al, ' '
        stosb
        xor dl, dl
        mov ah, [cfr]
        call putline
        mov dl, 1                       ; the list
.row:   push dx
        push ds
        pop es
        mov di, lbuf
        mov cx, CWID
        mov al, ' '
        rep stosb
        mov byte [lbuf], 0BAh
        mov byte [lbuf + CWID - 1], 0BAh
        mov al, dl
        dec al
        add al, [ctop]
        mov ah, [cfr]
        cmp byte [catn], 0
        jne .some
        cmp dl, 1
        jne .out
        mov si, m_cnone
        mov di, lbuf + 3
        call lcopy
        jmp .out
.some:  cmp al, [catn]
        jae .out
        cmp al, [csel]
        jne .mark
        mov ah, 70h                     ; the line selected
.mark:  push ax
        cmp al, [ccur]
        jne .nm
        mov byte [lbuf + 2], '*'        ; the image in the drive
.nm:    call entry_si
        mov di, lbuf + 4
        mov cx, 8
        rep movsb
        mov byte [di], ' '
        inc di
        movsw
        movsb
        lodsb                           ; its size
        mov ah, 5
        mul ah
        mov si, ax
        add si, sizes
        mov di, lbuf + 19
        mov cx, 5
        rep movsb
        pop ax
.out:   pop dx
        push dx
        call putline
        pop dx
        inc dl
        cmp dl, CROWS + 1
        jb .row
        mov di, lbuf                    ; the bottom: the mode and keys
        mov al, 0C8h
        mov ah, 0BCh
        call frameline
        mov di, lbuf + 2
        mov si, m_chelp                 ; read-only, or --rw
        mov bx, [catslot]
        cmp byte [bx + S.rw], 0
        je .mode
        mov si, m_chelpw
.mode:  call lcopy
        mov dl, CHGT - 1
        mov ah, [cfr]
        jmp putline

; frameline: lbuf = AL, CWID - 2 double lines, AH
frameline:
        push ax
        push ds
        pop es
        stosb
        mov cx, CWID - 2
        mov al, 0CDh
        rep stosb
        pop ax
        mov al, ah
        stosb
        ret

; lcopy: the ASCIIZ string at SI to DI (no 0); strlen_si: CX = its length
lcopy:  push ds
        pop es
.l:     lodsb
        test al, al
        jz .r
        stosb
        jmp .l
.r:     ret
strlen_si:
        push si
        xor cx, cx
.l:     lodsb
        test al, al
        jz .r
        inc cx
        jmp .l
.r:     pop si
        ret

; putline: lbuf to the popup's line DL, its inside in attribute AH,
; its frame in cfr
putline:
        mov bh, ah
        mov al, dl
        xor ah, ah
        mul word [vcols]
        shl ax, 1
        add ax, [vorig]
        mov di, ax
        mov es, [vseg]
        mov si, lbuf
        mov ah, [cfr]
        lodsb
        stosw
        mov ah, bh
        mov cx, CWID - 2
.l:     lodsb
        stosw
        loop .l
        mov ah, [cfr]
        lodsb
        stosw
        ret

m_ctitle: db ' VFD ', 0
m_cnone:  db 'no images', 0
m_chelp:  db ' read-only ', 0CDh, ' ', 18h, 19h, ' Enter Esc ', 0
m_chelpw: db ' read-write ', 0CDh, ' ', 18h, 19h, ' Enter Esc ', 0
; the chooser's question (confirm), a line of the list each (0: blank)
m_ask:    dw 0, m_ask1, m_ask2, m_ask3, m_ask4, m_ask5, 0, m_ask6, 0
          dw m_ask7, 0, 0, 0, 0, 0
m_ask1:   db 'Files are open for writing on', 0
m_ask2:   db 'this drive. A program writing', 0
m_ask3:   db 'through them after the change', 0
m_ask4:   db 'writes to the next disk, which', 0
m_ask5:   db 'can damage its image.', 0
m_ask6:   db 'Change the disk anyway?', 0
m_ask7:   db 'Y yes      N, Esc, Enter no', 0

; ----------------------------------------------------------------------
; INT 21h: the safe point.  An insertion (INT 2Fh AL=1, or VFD INSERT)
; is carried out at the entry of the next INT 21h call made while DOS is
; idle: InDOS and the critical error flag 0, no INT 13h call in
; progress, VFD's driver not serving a request, no VFD command running,
; not from inside the safe point.  There DOS may be called, as a TSR may
; at the prompt: the image is opened and held in the resident PSP (D9)
; and checked as MOUNT checks it (sharecheck, examine), and the drive
; switches with "changed" for DOS's next media check.  No request of
; the drive is in progress then, so none is ever split across images.
; AH=59h is let through first, so that the extended error it reads is
; the caller's.  DOS gets the caller's registers and flags, as they were.

int21:  pushf
        cmp byte [cs:work], 0
        jne .maybe
.chain: popf
        jmp far [cs:old21]
.maybe: cmp ah, 59h
        je .chain
        cmp byte [cs:inwork], 0
        jne .chain
        cmp byte [cs:cliact], 0
        jne .chain
        cmp byte [cs:busy13], 0
        jne .chain
        cmp byte [cs:drvbusy], 0        ; (INT 25h may leave InDOS 0)
        jne .chain
        push ds
        push bx
        lds bx, [cs:indos]
        cmp word [bx - 1], 0            ; the critical error flag, InDOS
        pop bx
        pop ds
        jne .chain
        call safepoint
        jmp .chain

safepoint:
        mov byte [cs:inwork], 1
        mov [cs:spss], ss
        mov [cs:spsp], sp
        push cs                         ; its own stack (see stacktop)
        pop ss
        mov sp, spstacktop
        sti
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push bp
        push ds
        push es
        push cs
        pop ds
        cld
        mov ah, 59h                     ; the caller's extended error
        xor bx, bx
        push ds
        int 21h
        pop ds
        mov [dpl], ax
        mov [dpl + 2], bx
        mov [dpl + 4], cx
        mov [dpl + 10], di
        mov [dpl + 14], es
        xor ax, ax                      ; INT 23h, 24h: ours
        mov es, ax
        cli
        mov ax, [es:23h * 4]
        mov [sv23], ax
        mov ax, [es:23h * 4 + 2]
        mov [sv23 + 2], ax
        mov ax, [es:24h * 4]
        mov [sv24], ax
        mov ax, [es:24h * 4 + 2]
        mov [sv24 + 2], ax
        mov word [es:23h * 4], rint23
        mov [es:23h * 4 + 2], cs
        mov word [es:24h * 4], rint24
        mov [es:24h * 4 + 2], cs
        sti
        mov ah, 51h                     ; the caller's PSP; ours
        int 21h
        mov [spsp_psp], bx
        mov bx, cs
        mov ah, 50h
        int 21h
.again: mov byte [work], 0
        mov bp, slots
.slot:  cmp byte [bp + S.order], 0
        je .next
        cmp byte [bp + S.pending], 0
        je .next
        call insert
.next:  add bp, S_size
        cmp bp, slots + NSLOT * S_size
        jb .slot
        cmp byte [work], 0              ; one more came in meanwhile
        jne .again
        mov bx, [spsp_psp]
        mov ah, 50h
        int 21h
        xor ax, ax
        mov es, ax
        cli
        mov ax, [sv23]
        mov [es:23h * 4], ax
        mov ax, [sv23 + 2]
        mov [es:23h * 4 + 2], ax
        mov ax, [sv24]
        mov [es:24h * 4], ax
        mov ax, [sv24 + 2]
        mov [es:24h * 4 + 2], ax
        sti
        mov dx, dpl                     ; the caller's extended error back
        mov ax, 5D0Ah
        int 21h
        pop es
        pop ds
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        cli
        mov ss, [cs:spss]
        mov sp, [cs:spsp]
        mov byte [cs:inwork], 0
        ret

rint23: iret

rint24: mov byte [cs:rcrit], 1
        mov al, 3                       ; fail
        test ah, 08h
        jnz .r
        mov al, 0                       ; ignore
        test ah, 20h
        jnz .r
        mov al, 3
.r:     iret

; insert: slot BP's ppath goes in.  First, every handle DOS would not
; close before (leaks) is closed: if one still will not, the insertion
; is refused and the drive keeps its image (E_CLEANUP), so that no more
; handles pile up.  Then the image in the drive comes out, so that a
; refused one leaves the drive empty, never half switched; the new one
; is opened, its sharing checked (sharecheck, as MOUNT does) and it is
; examined; every handle no longer used (the probe's, if sharing let it
; open; a refused image's; the old image's) is closed, or kept in leaks
; if DOS will not: at most three, the table's size.  DS = SS = CS.
insert:
        push cs
        pop es
        mov al, [bp + S.force]          ; the request's yes, if any (no
        mov [iforce], al                ; request comes in meanwhile:
        mov ax, [bp + S.fgen]           ; inwork refuses it)
        mov [ifgen], ax
        mov byte [bp + S.stamperr], 0
        mov byte [bp + S.openwr], 0
        mov di, bp
        call cancel
        call retry_leaks
        jnc .clean
        mov al, E_CLEANUP
.kept:  mov [bp + S.reason], al         ; the drive keeps its image
        jmp .count
.clean: cmp byte [bp + S.rw], 0          ; a --rw drive's image, before it
        je .out                         ; comes out: files open on it to
        cmp byte [bp + S.mounted], 0    ; write stop it (E_WFILES) unless
        je .out                         ; the user said yes to this change
        lea ax, [bp + S.dpb]            ; of this image (AL=5: the drive's
        mov dx, cs                      ; generation as it was asked; the
        mov byte [fowr], 1              ; chooser and the commands ask, an
        call files_open                 ; installer may hold one open while
        mov byte [fowr], 0              ; it asks for the next disk); then
        mov byte [owr], 0               ; DOS's buffers written to it, or
        jnc .flush                      ; it stays in (E_FLUSH).  STATUS
        mov al, E_WFILES                ; says files were open, once the
        cmp byte [iforce], 0            ; image is out
        je .kept
        mov dx, [ifgen]
        cmp dx, [bp + S.gen]
        jne .kept
        mov byte [owr], 1
.flush: mov byte [rcrit], 0
        mov ah, 0Dh
        int 21h
        mov al, E_FLUSH
        cmp byte [rcrit], 0
        jne .kept
        mov al, [owr]
        mov [bp + S.openwr], al
        cmp byte [bp + S.wrote], 0      ; written: its date and time now;
        je .out                         ; if DOS will not set them, the
        mov bx, [bp + S.imghandle]      ; change goes on (the image is
        call stamp                      ; written: only its date is old),
        jnc .out                        ; and STATUS says so
        mov [bp + S.stamperr], al
.out:   cli
        mov byte [bp + S.mounted], 0
        mov byte [bp + S.changed], 1
        mov byte [bp + S.wrote], 0
        inc word [bp + S.gen]
        mov si, ppath
        lea di, [bp + S.imgpath]
        mov cx, 64
        rep movsw
        sti
        mov byte [rcrit], 0
        mov ah, 0Dh                     ; DOS's FAT and directory on disk
        int 21h
        lea dx, [bp + S.imgpath]
        call open_mode                  ; held as MOUNT holds it (D9)
        int 21h
        jnc .opened
        mov al, E_OPEN
        cmp byte [bp + S.rw], 0
        je .refused
        mov al, E_NORW
        jmp .refused
.opened:
        mov [handle], ax
        lea dx, [bp + S.imgpath]
        call sharecheck
        jc .refclose
        mov ax, cs
        mov [vfdseg], ax
        call examine
        jc .refclose
        call spotcheck
        jc .refclose
        mov al, E_CRIT
        cmp byte [rcrit], 0
        jne .refclose
        cmp byte [bp + S.rw], 0         ; --rw: DOS's buffers dropped
        je .commit                      ; again, as MOUNT does after its
        mov ah, 0Dh                     ; verify: the checks above read
        int 21h                         ; image sectors through DOS, and
        mov al, E_CRIT                  ; none may stay in a buffer once
        cmp byte [rcrit], 0             ; VFD can write them (D11 S5)
        jne .refclose
.commit:
        mov byte [bp + S.reason], 0
        mov ax, [handle]
        cli
        xchg ax, [bp + S.imghandle]
        mov byte [bp + S.mounted], 1
        mov byte [bp + S.changed], 1
        sti
        jmp .old
.refclose:
        push ax
        mov bx, [handle]
        call close_or_keep
        pop ax
.refused:
        mov [bp + S.reason], al
        mov ax, 0FFFFh
        xchg ax, [bp + S.imghandle]
.old:   mov bx, ax                      ; the image that was in the drive
        call close_or_keep
.count: inc word [inserts]
        ret

; close_or_keep: close handle BX (of the current PSP; FFFFh: none); if
; DOS will not, keep it in a free entry of leaks.  Callers start with
; the table empty and add at most NLEAK (see leaks); were it full all
; the same, nothing is overwritten.
close_or_keep:
        cmp bx, 0FFFFh
        je .r
        mov ah, 3Eh
        int 21h
        jnc .r
        mov si, leaks
.find:  cmp word [si], 0FFFFh
        je .keep
        inc si
        inc si
        cmp si, leaks + NLEAK * 2
        jb .find
        ret
.keep:  mov [si], bx
.r:     ret

; retry_leaks: close every handle in leaks (of the current PSP).  CF if
; one still will not.
retry_leaks:
        mov si, leaks
        mov cx, NLEAK
        clc
        pushf
.l:     mov bx, [si]
        cmp bx, 0FFFFh
        je .n
        mov ah, 3Eh
        push cx
        int 21h
        pop cx
        jc .still
        mov word [si], 0FFFFh
        jmp .n
.still: popf
        stc
        pushf
.n:     inc si
        inc si
        loop .l
        popf
        ret

; files_open: CF if a file is open on the drive whose DPB is DX:AX (an
; SFT entry in use, not a device or a network file, on that DPB).  No
; DOS call (rlol), so that the chooser can ask too: from inside DOS,
; what it sees may be about to change, and the safe point looks again.
files_open:
        push es
        mov [tdpb], ax
        mov [tdpb + 2], dx
        les di, [rlol]
        les di, [es:di + 4]             ; the first SFT block
.blk:   cmp di, 0FFFFh
        je .none
        mov cx, [es:di + 4]
        lea si, [di + 6]
.ent:   jcxz .nextb
        cmp word [es:si], 0             ; sf_ref_count
        je .skip
        cmp byte [fowr], 0              ; open to write: write, read and
        je .any                         ; write, or an FCB's (sf_mode)
        test word [es:si + 2], 8003h
        jz .skip
.any:
        test word [es:si + 5], 8080h    ; network, device
        jnz .skip
        mov ax, [es:si + 7]             ; sf_devptr
        cmp ax, [tdpb]
        jne .skip
        mov ax, [es:si + 9]
        cmp ax, [tdpb + 2]
        jne .skip
        pop es
        stc
        ret
.skip:  add si, [sfsize]
        dec cx
        jmp .ent
.nextb: les di, [es:di]
        jmp .blk
.none:  pop es
        clc
        ret

; stamp: handle BX's date and time made now (INT 21h AX=5701h), as for
; a file DOS wrote: VFD writes an image around DOS, which would leave
; them as they were (design.md, "Writable media").  Of the current PSP.
stamp:  push bx
        mov ah, 2Ah                     ; CX year, DH month, DL day
        int 21h
        sub cx, 1980
        mov ax, cx
        mov cl, 4
        shl ax, cl
        or al, dh
        mov cl, 5
        shl ax, cl
        or al, dl
        push ax
        mov ah, 2Ch                     ; CH hours, CL minutes, DH seconds
        int 21h
        mov al, ch
        xor ah, ah
        mov bl, cl
        mov cl, 6
        shl ax, cl
        or al, bl
        mov cl, 5
        shl ax, cl
        shr dh, 1
        or al, dh
        mov cx, ax
        pop dx
        pop bx
        mov ax, 5701h
        int 21h
        ret

; open_mode: AX = the INT 21h open for slot BP's image: read-only,
; denying others write (3D20h); on a --rw drive read/write, denying
; others all access (3D12h; D9, D11 S4)
open_mode:
        mov ax, 3D20h
        cmp byte [bp + S.rw], 0
        je .r
        mov ax, 3D12h
.r:     ret

; sharecheck: is file sharing enforced, for the image open as handle,
; whose name is DS:DX?  SHARE must say it is installed, and a second
; open of the image, denying all, must be refused while the handle is
; open, as a sharing violation (extended error 20h) and not for any
; other reason; nothing is written.  The extended error is first set to
; a known one (6, closing handle FFFFh), so that a refusal DOS did not
; make cannot inherit an old 20h.  MOUNT (D9) and every insertion.  CF
; and AL = E_NOSHARE or E_NOPROBE.
sharecheck:
        push dx
        mov ax, 1000h                   ; SHARE's installation check
        int 2Fh
        pop dx
        cmp al, 0FFh
        jne .noshare
        push dx
        mov bx, 0FFFFh
        mov ah, 3Eh
        int 21h
        pop dx
        mov ax, 3D10h
        int 21h
        jc .refused
        mov bx, ax                      ; not refused: no sharing
        call close_or_keep
.noshare:
        mov al, E_NOSHARE
        stc
        ret
.refused:
        push ds
        push bp
        mov ah, 59h                     ; why?
        xor bx, bx
        int 21h
        pop bp
        pop ds
        cmp ax, 20h                     ; a sharing violation
        je .ok
        mov al, E_NOPROBE
        stc
        ret
.ok:    clc
        ret

strategy:
        mov [cs:reqptr], bx
        mov [cs:reqptr + 2], es
        retf

; The driver is not reentrant: a request that comes while it serves one
; (from an interrupt handler's DOS call, or INT 25h, 26h) is refused,
; "not ready", on its caller's stack, and the one in progress goes on
; (curreq, not reqptr, which the second request's strategy call
; changed).  It may run inside the safe point (whose DOS calls may
; write a --rw drive's buffers), on its own stack (see stacktop).

interrupt:
        pushf
        cli
        cmp byte [cs:drvbusy], 0
        jne .again
        mov byte [cs:drvbusy], 1        ; no safe point inside a request
        mov [cs:savess], ss
        mov [cs:savesp], sp
        push cs
        pop ss
        mov sp, stacktop
        push word [cs:reqptr]
        pop word [cs:curreq]
        push word [cs:reqptr + 2]
        pop word [cs:curreq + 2]
        sti
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push bp
        push ds
        push es
        cld
        push cs
        pop ds
        les bx, [curreq]
        mov ax, 8101h                   ; unknown unit
        mov bp, slots
%if NSLOT != 2
%error "the unit's slot below assumes two"
%endif
        cmp byte [es:bx + 1], 1
        ja .done
        jb .unit0
        add bp, S_size
.unit0: mov al, [es:bx + 2]
        cmp al, 1
        je .media
        cmp al, 2
        je .bpb
        cmp al, 4
        je .read
        cmp al, 8
        je .write
        cmp al, 9
        je .write
        cmp al, 13h
        je .ioctl
        cmp al, 17h                     ; get, set logical drive map
        je .map
        cmp al, 18h
        je .map
        mov ax, 8103h                   ; unknown command
        jmp .done

.map:   mov byte [es:bx + 1], 0         ; no other letter for the unit
        mov ax, 0100h
        jmp .done

; generic IOCTL: only GET DEVICE PARAMETERS (category 08h, 60h), with
; the image's BPB, whatever the special functions ask
.ioctl: mov ax, 8103h
        cmp word [es:bx + 0Dh], 6008h
        jne .done
        mov ax, 8102h
        cmp byte [bp + S.mounted], 0
        je .done
        mov ax, [bp + S.bpb + 13]       ; cylinders: sectors / (sectors a
        mul word [bp + S.bpb + 15]      ; track * heads); MOUNT allows only
        mov cx, ax                      ; a format's own geometry, but a
        mov ax, 810Ch                   ; bad one fails here (general
        test dx, dx                     ; failure), never divides by 0
        jnz .gfail
        jcxz .gfail
        mov ax, [bp + S.imgsecs]
        div cx
        mov si, ax
        les di, [es:bx + 13h]
        mov ax, [bp + S.imgsecs]        ; the device type, by its size
        mov dl, 0                       ; 160K to 360K
        cmp ax, 720
        jbe .type
        mov dl, 1                       ; 1.2M
        cmp ax, 2400
        je .type
        mov dl, 2                       ; 720K
        cmp ax, 1440
        je .type
        mov dl, 7                       ; 1.44M
        cmp ax, 2880
        je .type
        mov dl, 9                       ; 2.88M
.type:  mov [es:di + 1], dl
        mov word [es:di + 2], 0         ; removable, no change line
        mov [es:di + 4], si             ; cylinders
        mov byte [es:di + 6], 0         ; media type
        add di, 7
        lea si, [bp + S.bpb]
        mov cx, 25
        rep movsb
        xor ax, ax
        mov cx, 3
        rep stosw
        mov ax, 0100h
.gfail: jmp .done

.media: mov ah, 1                       ; not changed
        cmp byte [bp + S.mounted], 0
        je .mchg
        cmp byte [bp + S.changed], 0
        je .mset
.mchg:  mov byte [bp + S.changed], 0
        mov ah, 0FFh                    ; changed
.mset:  mov [es:bx + 0Eh], ah
        mov ax, 0100h
        jmp .done

.bpb:   mov ax, 8102h                   ; not ready
        cmp byte [bp + S.mounted], 0
        je .done
        lea ax, [bp + S.bpb]
        mov [es:bx + 12h], ax
        mov [es:bx + 14h], cs
        mov ax, 0100h
        jmp .done

; WRITE, WRITE with verify (M7): only on a --rw drive, and only while
; the host drive is still served by IO.SYS's own driver (design.md, D11
; S2: else something between DOS and that driver could hold sectors VFD
; would write around); else "write protect".  In place, through the
; extents, as reads are.
.write: mov ah, al                      ; 8 or 9: the host's command
        mov al, 02h                     ; not ready
        cmp byte [bp + S.mounted], 0
        je .wnone
        mov al, 00h                     ; write protect
        cmp byte [bp + S.rw], 0
        je .wnone
        call host_ours
        jne .wnone
        mov [iocmd], ah
        mov byte [bp + S.wrote], 1
        jmp .rd
.wnone: mov ah, 81h
        mov word [es:bx + 12h], 0
        jmp .done

.read:  mov ax, 8102h
        cmp byte [bp + S.mounted], 0
        jne .rd4
        mov word [es:bx + 12h], 0
        jmp .done
.rd4:   mov byte [iocmd], 4
.rd:    mov cx, [es:bx + 12h]
        mov dx, [es:bx + 14h]
        les di, [es:bx + 0Eh]
        call img_io
        mov byte [iocmd], 4             ; a write's command never outlives
                                        ; it: the checks read with host_read
        les bx, [curreq]
        mov [es:bx + 12h], cx
        mov ah, 81h
        jc .done
        mov ax, 0100h

.done:  les bx, [curreq]
        mov [es:bx + 3], ax
        pop es
        pop ds
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        cli
        mov ss, [cs:savess]
        mov sp, [cs:savesp]
        mov byte [cs:drvbusy], 0
        popf
        retf
.again: push ds
        push bx
        lds bx, [cs:reqptr]
        mov word [bx + 3], 8102h        ; done, error: not ready
        pop bx
        pop ds
        popf
        retf

; host_ours: ZF if slot BP's host drive is still served by IO.SYS's own
; block driver, the one VFD found when it was installed (D11 S2): its
; DPB's driver address, now.  Registers kept.
host_ours:
        push bx
        push si
        push es
        mov bx, [bp + S.dpbdrv]
        les si, [bp + S.hostdpb]
        les si, [es:si + bx]
        mov bx, es
        cmp si, [iosysdrv]
        jne .r
        cmp bx, [iosysdrv + 2]
.r:     pop es
        pop si
        pop bx
        ret

; ----------------------------------------------------------------------
; img_read: read CX image sectors from sector DX to ES:DI, through the
; extents of slot BP; img_io: the same with iocmd's command (a write
; takes them from ES:DI).  DS = SS = CS.  Returns CX = sectors done; CF
; and AL = device error code on failure.  Destroys AX, BX, DX, SI, DI,
; ES.  A write that fails part way leaves the sectors before it written:
; the count says how many, those of the host requests done and of the
; one that failed as far as the host driver vouches for (host_read), so
; it never says more than were done.

img_read:
        mov byte [iocmd], 4
img_io:
        mov [rd_sec], dx
        mov [rd_left], cx
        mov word [rd_done], 0
        mov ax, dx
        add ax, cx
        jc .nf
        cmp ax, [bp + S.imgsecs]
        ja .nf
.loop:  cmp word [rd_left], 0
        je .ok
        lea si, [bp + S.extents]
        mov cx, [bp + S.nextent]
        mov ax, [rd_sec]
.find:  jcxz .nf
        cmp ax, [si + 4]
        jb .found
        sub ax, [si + 4]
        add si, 6
        dec cx
        jmp .find
.found: mov cx, [si + 4]                ; sectors left in this extent
        sub cx, ax
        cmp cx, [rd_left]
        jbe .c1
        mov cx, [rd_left]
.c1:    cmp cx, 64                      ; at most 32 KB a call
        jbe .c2
        mov cx, 64
.c2:    mov bx, ax
        mov ax, [si]
        mov dx, [si + 2]
        add ax, bx
        adc dx, 0
        push cx                         ; ES:DI with DI < 16
        mov bx, di
        mov cl, 4
        shr bx, cl
        mov cx, es
        add cx, bx
        mov es, cx
        and di, 0Fh
        pop cx
        call host_read
        jc .herr
        add [rd_done], cx
        add [rd_sec], cx
        sub [rd_left], cx
        mov bx, cx
        push cx
        mov cl, 9
        shl bx, cl
        pop cx
        add di, bx
        jmp .loop
.ok:    mov cx, [rd_done]
        clc
        ret
.herr:  add [rd_done], cx                ; the failed request's done
        jmp .err
.nf:    mov al, 8                       ; sector not found
.err:   mov cx, [rd_done]
        stc
        ret

; ----------------------------------------------------------------------
; host_read: read (iocmd: or write) CX sectors from host sector DX:AX to
; ES:DI by calling the host drive (slot BP's) device driver, looked up in
; its DPB now.  DS = SS = CS.  CF and AL = error code on failure (the
; driver's; or fewer sectors done than asked with no error: read fault,
; write fault), and CX = the sectors done as far as the driver vouches
; for: the count it returned if fewer than asked; else 0, since a driver
; that fails may leave the count it was given as it was, and one that
; says more than asked cannot be believed.  Preserves BX, DX, SI, DI,
; BP, ES (and CX, on success).

host_read:
        push bx
        push cx
        push dx
        push si
        push di
        push bp
        push es
        mov byte [hostpkt], 1Eh
        mov bl, [bp + S.hostunit]
        mov [hostpkt + 1], bl
        mov bl, [iocmd]                 ; INPUT, OUTPUT (with verify)
        mov [hostpkt + 2], bl
        mov word [hostpkt + 3], 0
        mov [hostpkt + 0Eh], di
        mov [hostpkt + 10h], es
        mov [hostpkt + 12h], cx
        mov word [hostpkt + 16h], 0
        mov word [hostpkt + 18h], 0
        mov [hostpkt + 1Ah], ax
        mov [hostpkt + 1Ch], dx
        mov bx, [bp + S.dpbdrv]
        les si, [bp + S.hostdpb]
        mov cl, [es:si + bx + 4]        ; dpb_media
        mov [hostpkt + 0Dh], cl
        les si, [es:si + bx]            ; the driver's header
        mov cx, [es:si + 6]
        mov [hstrat], cx
        mov [hstrat + 2], es
        mov cx, [es:si + 8]
        mov [hintr], cx
        mov [hintr + 2], es
        test dx, dx
        jnz .huge
        cmp ax, 0FFFFh
        je .huge
        mov [hostpkt + 14h], ax
        jmp .call
.huge:  test word [es:si + 4], 2        ; 32-bit sector numbers
        jnz .big
        mov word [hostpkt + 3], 8008h   ; sector not found, nothing done
        mov word [hostpkt + 12h], 0
        jmp .back
.big:   mov word [hostpkt + 14h], 0FFFFh
.call:  push ds
        push cs
        pop es
        mov bx, hostpkt
        call far [cs:hstrat]
        call far [cs:hintr]
        pop ds
.back:  pop es
        pop bp
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        mov ax, [hostpkt + 3]
        test ah, 80h
        jnz .fail
        cmp [hostpkt + 12h], cx
        jne .short
        clc
        ret
.short: mov al, 0Bh                     ; read fault
        cmp byte [iocmd], 4
        je .fail
        mov al, 0Ah                     ; write fault
.fail:  cmp [hostpkt + 12h], cx
        mov cx, [hostpkt + 12h]
        jb .done                        ; fewer than asked: believed
        xor cx, cx
.done:  stc
        ret

; ----------------------------------------------------------------------
; examine: the image open as handle (in the current PSP), for slot BP:
; its SFT, its host drive, its size and BPB, and its extents, into the
; slot.  MOUNT runs it at the prompt (with vfdseg the resident copy's
; segment, or 0), and the safe point for an insertion.  DS = SS = CS,
; S.drive and S.dpbdrv set.  CF and AL = an E_ code if refused.

examine:
        mov bx, [handle]
        mov ax, 1220h                   ; the file's SFT entry
        int 2Fh
        jc .nosft
        mov bl, [es:di]
        xor bh, bh
        mov ax, 1216h
        int 2Fh
        jnc .gotsft
.nosft: mov al, E_NOSFT
        jmp .err
.gotsft:
        mov al, E_NOTLOCAL
        test word [es:di + 5], 8080h    ; sf_flags: remote, or a device
        jnz .err
        mov al, [es:di + 5]
        and al, 3Fh
        mov [bp + S.hostdrv], al
        cmp al, [bp + S.drive]
        mov al, E_SELFHOST
        je .err
        mov ax, [es:di + 0Bh]           ; sf_firclus
        mov [firclus], ax
        mov ax, [es:di + 11h]           ; sf_size
        mov [fsize], ax
        mov ax, [es:di + 13h]
        mov [fsize + 2], ax
        les si, [es:di + 7]             ; sf_devptr: the host's DPB
        mov [bp + S.hostdpb], si
        mov [bp + S.hostdpb + 2], es
        ; not on any VFD drive, under any letter (SUBST, JOIN): reading
        ; it would call VFD's driver from inside itself, and a change or
        ; eject of that drive would pull it from under this one
        mov ax, [vfdseg]
        test ax, ax
        jz .notvfd
        mov bx, [bp + S.dpbdrv]
        cmp word [es:si + bx], devhdr
        jne .notvfd
        cmp [es:si + bx + 2], ax
        jne .notvfd
        mov al, E_ONVFD
        jmp .err
.notvfd:
        cmp byte [bp + S.rw], 0         ; --rw: the supported configuration
        je .geom                        ; (design.md, D11): S1, a DOS
        mov ah, 30h                     ; version VFD has tested, MS-DOS
        int 21h                         ; or IBM's 4.00 (OEM FFh, 0)
        cmp ax, 0004h
        jne .dosver
        test bh, bh
        jz .s2
        cmp bh, 0FFh
        jne .dosver
.s2:    call host_ours                  ; S2: the host served by IO.SYS's
        mov al, E_DRIVER                ; own driver
        jne .err
.geom:  call image_geometry
        jc .ret
        ; the host drive, from its DPB
        les si, [bp + S.hostdpb]
        mov al, E_SECSIZE
        cmp word [es:si + 2], 512
        jne .err
        mov al, [es:si + 1]
        mov [bp + S.hostunit], al
        mov al, [es:si + 4]
        inc al
        xor ah, ah
        mov [spc], ax
        mov al, [es:si + 5]
        mov [shift], al
        mov ax, [es:si + 6]
        mov [firstfat], ax
        mov ax, [es:si + 0Bh]
        mov [firstsec], ax
        mov ax, [es:si + 0Dh]
        mov [maxclus], ax
        mov al, [es:si + 8]             ; FATs
        mov [nfats], al
        mov ax, [es:si + 0Fh]           ; sectors a FAT: a word from DOS 4,
        cmp word [bp + S.dpbdrv], 13h   ; a byte before
        je .fatw
        xor ah, ah
.fatw:  mov [fatsecs], ax
        call find_extents
        jc .ret
        cmp byte [bp + S.rw], 0         ; --rw: its clusters its own
        je .ret                         ; (CF clear)
        jmp xlink_check
.dosver:
        mov al, E_DOSVER
.err:   stc
.ret:   ret

; ----------------------------------------------------------------------
; image_geometry: check the image's size and take its BPB.  The size
; must be a standard floppy's.  A boot sector with a BPB (512 bytes a
; sector) must agree with that size, be self-consistent and have the
; format's geometry, and is used; a contradictory or damaged one is
; refused.  A boot sector with no BPB is accepted only for the DOS 1
; formats (160K, 180K, 320K, 360K) whose first FAT byte is the format's
; media byte, followed by FFh FFh; their standard BPB is used.  The
; sectors are read through DOS, into buf0.  CF and AL = an E_ code.

image_geometry:
        push cs
        pop es
        mov al, E_BADSIZE
        test word [fsize], 01FFh
        jnz .err
        mov ax, [fsize]                 ; sectors = size / 512
        mov dx, [fsize + 2]
        mov cx, 9
.div:   shr dx, 1
        rcr ax, 1
        loop .div
        test dx, dx
        jnz .badsize
        mov [bp + S.imgsecs], ax
        mov si, formats
.find:  cmp word [si + 8], 0            ; total sectors in the table BPB
        je .badsize
        cmp ax, [si + 8]
        je .found
        add si, 25
        jmp .find
.found: mov [stdbpb], si
        call read0                      ; the boot sector
        jc .badsize
        mov si, buf0 + 0Bh
        cmp word [si], 512              ; a BPB, by its bytes per sector
        jne .nobpb
        mov al, [si + 2]                ; sectors per cluster: 1, 2, ... 128
        test al, al
        jz .badbpb
        mov ah, al
        dec ah
        test al, ah
        jnz .badbpb
        cmp word [si + 3], 0            ; reserved sectors
        je .badbpb
        mov al, [si + 5]                ; FATs: 1 or 2
        dec al
        cmp al, 1
        ja .badbpb
        mov ax, [si + 6]                ; root entries: whole sectors
        test ax, ax
        jz .badbpb
        test ax, 0Fh
        jnz .badbpb
        mov ax, [bp + S.imgsecs]
        cmp [si + 8], ax                ; total sectors: the image's
        jne .badbpb
        mov al, [si + 0Ah]              ; media: F0h, or F8h to FFh
        cmp al, 0F0h
        je .media
        cmp al, 0F8h
        jb .badbpb
.media:
        mov ax, [si + 0Bh]              ; FAT sectors
        test ax, ax
        jz .badbpb
        ; reserved + FATs * FAT sectors + root sectors < total
        mov cl, [si + 5]
        xor ch, ch
        mul cx
        test dx, dx
        jnz .badbpb
        add ax, [si + 3]
        jc .badbpb
        mov dx, [si + 6]
        mov cl, 4
        shr dx, cl                      ; root sectors = entries / 16
        add ax, dx
        jc .badbpb
        cmp ax, [bp + S.imgsecs]
        jae .badbpb
        ; the data clusters: FAT12's, as every floppy's, so at most
        ; 4084, and the FAT must have an entry for each, and the two
        ; reserved ones
        neg ax
        add ax, [bp + S.imgsecs]        ; data sectors
        xor dx, dx
        mov cl, [si + 2]
        xor ch, ch
        div cx
        test ax, ax
        jz .badbpb
        cmp ax, 4084
        ja .badbpb
        add ax, 2                       ; entries
        mov dx, ax                      ; bytes = entries * 1.5, up
        inc dx
        shr dx, 1
        add ax, dx
        add ax, 511
        mov cl, 9
        shr ax, cl
        cmp ax, [si + 0Bh]
        ja .badbpb
        mov di, [stdbpb]                ; the geometry: the format's own
        mov ax, [si + 0Dh]              ; sectors a track
        cmp ax, [di + 13]
        jne .badbpb
        mov ax, [si + 0Fh]              ; heads
        cmp ax, [di + 15]
        jne .badbpb
        lea di, [bp + S.bpb]
        mov cx, 25
        rep movsb
        xor ax, ax                      ; hidden sectors 0, no big total
        mov [bp + S.bpb + 17], ax
        mov [bp + S.bpb + 19], ax
        mov [bp + S.bpb + 21], ax
        mov [bp + S.bpb + 23], ax
        clc
        ret
.nobpb: mov si, [stdbpb]
        cmp word [si + 8], 720          ; DOS 1 formats: up to 360K
        ja .badnobpb
        mov ax, 1                       ; the first FAT sector
        call read0n
        jc .badsize
        mov si, [stdbpb]
        mov al, [si + 10]               ; FAT starts media, FFh, FFh
        cmp [buf0], al
        jne .badnobpb
        cmp word [buf0 + 1], 0FFFFh
        jne .badnobpb
        lea di, [bp + S.bpb]
        mov cx, 25
        rep movsb
        clc
        ret
.badsize:
        mov al, E_BADSIZE
        jmp .err
.badbpb:
        mov al, E_BADBPB
        jmp .err
.badnobpb:
        mov al, E_NOBPB
.err:   stc
        ret

; read0: image sector AX (read0 alone: sector 0) to buf0, through DOS.
; CF on failure.  The FAT cache no longer holds buf0.
read0:  xor ax, ax
read0n: mov word [cache0], 0FFFFh
        push si
        mov dx, buf0
        call readdos
        pop si
        ret

; readdos: image sector AX to DS:DX, through DOS (handle).  CF on
; failure, or a short read.
readdos:
        push dx
        mov dx, ax                      ; byte offset: CX:DX = AX * 512
        mov cl, 9
        shl dx, cl
        mov cl, 7
        shr ax, cl
        mov cx, ax
        mov bx, [handle]
        mov ax, 4200h
        int 21h
        pop dx
        jc .r
        mov bx, [handle]
        mov cx, 512
        mov ah, 3Fh
        int 21h
        jc .r
        cmp ax, 512
        je .r                           ; equal: CF clear
        stc
.r:     ret

; ----------------------------------------------------------------------
; find_extents: follow the file's cluster chain in the host's FAT and
; record the host sectors that hold the image's sectors, into slot BP.
; The whole chain is checked, since DOS and VFD would agree on a damaged
; one and a compare could not tell: every cluster in it is a data
; cluster of the volume (the special values, free 0, reserved 1 and
; FFF0h-FFF6h, and bad FFF7h, are told apart before the range is
; checked), none comes twice (its first sector is in no extent so far),
; it ends (FFF8h-FFFFh) exactly after the clusters the file's size
; needs, and every copy of the FAT says the same of each.  CF and AL =
; an E_ code.

find_extents:
        mov word [bp + S.nextent], 0
        mov word [cache0], 0FFFFh
        mov word [cache1], 0FFFFh
        mov ax, [bp + S.imgsecs]
        mov [need], ax
        mov ax, [firclus]
.next:  cmp ax, 0FFF0h                  ; reserved, bad, or an early end
        jae .bad
        cmp ax, 2                       ; free, or reserved
        jb .bad
        cmp ax, [maxclus]
        ja .bad
        mov [clus], ax
        ; host sector = firstsec + (cluster - 2) << shift
        sub ax, 2
        xor dx, dx
        mov cl, [shift]
        xor ch, ch
        jcxz .noshift
.sh:    shl ax, 1
        rcl dx, 1
        loop .sh
.noshift:
        add ax, [firstsec]
        adc dx, 0
        lea si, [bp + S.extents]        ; seen before: a loop
        mov cx, [bp + S.nextent]
.dup:   jcxz .new1
        mov bx, ax
        mov di, dx
        sub bx, [si]
        sbb di, [si + 2]
        jnz .dnext
        cmp bx, [si + 4]
        jb .bad
.dnext: add si, 6
        loop .dup
.new1:  mov cx, [spc]                   ; sectors of this cluster we need
        cmp cx, [need]
        jbe .take
        mov cx, [need]
.take:  sub [need], cx
        ; extend the last extent (SI, after the loop), or start one
        cmp word [bp + S.nextent], 0
        je .new
        sub si, 6
        mov bx, [si]
        mov di, [si + 2]
        add bx, [si + 4]
        adc di, 0
        cmp bx, ax
        jne .new
        cmp di, dx
        jne .new
        add [si + 4], cx
        jmp .more
.new:   mov bx, [bp + S.nextent]
        cmp bx, MAXEXT
        jb .room
        mov al, E_FRAG
        stc
        ret
.room:  mov si, bx
        shl si, 1
        add si, bx
        shl si, 1
        lea si, [bp + si + S.extents]
        mov [si], ax
        mov [si + 2], dx
        mov [si + 4], cx
        inc word [bp + S.nextent]
.more:  mov ax, [clus]
        call fat_next
        jc .ret
        cmp word [need], 0
        jne .next
        cmp ax, 0FFF8h                  ; the end, and no more
        jb .bad
        clc
.ret:   ret
.bad:   mov al, E_CHAIN
        stc
        ret

; fat_next: AX = cluster -> AX = the next one in the host's FAT, the
; same in every copy of it (each entry compared exactly); FAT12's
; special values as FAT16's.  The first FAT is cached in buf0, the
; others in buf1.  CF and AL = E_.
fat_next:
        mov [fnclus], ax
        mov bx, ax
        cmp word [maxclus], 0FF5h
        ja .fat16
        shr bx, 1                       ; FAT12: offset = 1.5 * cluster
        add bx, ax
        mov dx, bx
        mov cl, 9
        shr dx, cl
        and bx, 01FFh
        jmp .read
.fat16: mov dl, ah                      ; offset = 2 * cluster
        xor dh, dh
        xor bh, bh
        shl bx, 1
.read:  mov [fnoff], bx
        mov [fnsec], dx
        mov ax, dx
        add ax, [firstfat]
        mov si, cache0
        mov di, buf0
        call fat_entry
        jc .ret
        mov [fnval], dx
        mov cx, 1
.copy:  cmp cl, [nfats]
        jae .same
        mov ax, [fatsecs]
        mul cx
        add ax, [fnsec]
        add ax, [firstfat]
        push cx
        mov si, cache1
        mov di, buf1
        call fat_entry
        pop cx
        jc .ret
        cmp dx, [fnval]
        jne .differ
        inc cx
        jmp .copy
.same:  mov ax, [fnval]
        clc
.ret:   ret
.differ:
        mov al, E_FATCOPIES
        stc
        ret

; fat_entry: the entry for cluster fnclus at offset fnoff of host sector
; AX (a FAT12 entry at offset 511 goes on in the next sector), through
; the 512-byte buffer DI whose host sector is cached in [SI] -> DX.  CF
; and AL = E_READFAT.
fat_entry:
        call fat_load
        jc .r
        mov bx, [fnoff]
        mov dl, [di + bx]
        cmp bx, 511
        jb .one
        inc ax
        call fat_load
        jc .r
        mov dh, [di]
        jmp .val
.one:   mov dh, [di + bx + 1]
.val:   cmp word [maxclus], 0FF5h
        ja .got
        test byte [fnclus], 1
        jz .even
        mov cl, 4
        shr dx, cl
        jmp .f12
.even:  and dx, 0FFFh
.f12:   cmp dx, 0FF0h
        jb .got
        or dx, 0F000h                   ; FAT12's special values as FAT16's
.got:   clc
.r:     ret

; fat_load: host sector AX into buffer DI, unless [SI] says it is there
fat_load:
        cmp ax, [si]
        je .ok
        mov [si], ax
        push ax
        push dx
        push cx
        xor dx, dx
        mov cx, 1
        push cs
        pop es
        call host_read
        pop cx
        pop dx
        pop ax
        jnc .ok
        mov word [si], 0FFFFh
        mov al, E_READFAT
        stc
        ret
.ok:    clc
        ret

; ----------------------------------------------------------------------
; spotcheck: the first sector of every extent of slot BP, read through
; DOS (handle) and through the extent, must be the same.  MOUNT compares
; every sector (verify); an insertion, which must be quick, this.  CF and
; AL = an E_ code.

spotcheck:
        lea si, [bp + S.extents]
        mov cx, [bp + S.nextent]
        mov word [xsec], 0
.loop:  jcxz .ok
        push cx
        push si
        mov ax, [xsec]
        mov dx, buf1
        call readdos
        jc .rerr
        pop si
        push si
        mov ax, [si]
        mov dx, [si + 2]
        mov word [cache0], 0FFFFh
        mov word [cache1], 0FFFFh
        mov cx, 1
        push cs
        pop es
        mov di, buf0
        call host_read                  ; through the extent
        jc .rerr
        mov si, buf0                    ; and through DOS (buf1): the same
        mov di, buf1
        mov cx, 256
        repe cmpsw
        pop si
        pop cx
        jne .differ
        mov ax, [si + 4]
        add [xsec], ax
        add si, 6
        dec cx
        jmp .loop
.ok:    clc
        ret
.rerr:  pop si
        pop cx
        mov al, E_READIMG
        stc
        ret
.differ:
        mov al, E_DIFFER
        stc
        ret

; ----------------------------------------------------------------------
; xlink_check: --rw only (design.md, D11, "Clusters of its own"): no
; other file or directory on the host volume shares a cluster with the
; image open as handle, whose chain find_extents has checked (slot BP's
; extents).  D9's deny-all handle protects the file, not its clusters:
; on a cross-linked volume another file's chain can run into them, and
; VFD's writes would change that file.  Read through the host driver,
; as the FAT is (DOS's buffers are written first: MOUNT and insert do):
;   - the FAT, every entry, every copy the same: exactly as many point
;     into the image's clusters as its own chain has links (one fewer
;     than its clusters), and none at its first;
;   - every directory, from the root down: no entry in use, a file's
;     or a directory's, starts in the image's clusters, but the image's
;     own, once.
; Every chain starts in a directory entry and goes on through FAT
; entries, so no other can reach the image's clusters.  A lost chain
; (no entry) running into them shows in the count.  CF and AL = E_XLINK
; if a cluster is shared, E_VOLCHK if the directories cannot be walked
; (a damaged chain or entry, nested deeper than DIRDEPTH, more
; directory clusters than the volume has), or fat_next's E_ code.

xlink_check:
        mov ax, [bp + S.imgsecs]        ; the chain's links: its clusters,
        xor dx, dx                      ; less one
        div word [spc]
        test dx, dx
        jz .n
        inc ax
.n:     dec ax
        mov [xl_links], ax
        mov word [xl_cnt], 0
        mov ax, 2                       ; every cluster's FAT entry
.fat:   cmp ax, [maxclus]
        ja .fatend
        push ax
        call fat_next
        jc .faterr
        cmp ax, 2                       ; free, reserved, bad, the end
        jb .fnext
        cmp ax, [maxclus]
        ja .fnext
        cmp ax, [firclus]               ; nothing leads to its first
        je .sharedp
        call in_image
        jnc .fnext
        inc word [xl_cnt]
.fnext: pop ax
        inc ax
        jmp .fat
.faterr:
        pop bx
        stc
        ret
.sharedp:
        pop ax
.shared:
        mov al, E_XLINK
        stc
        ret
.fatend:
        mov ax, [xl_cnt]
        cmp ax, [xl_links]
        jne .shared

        les si, [bp + S.hostdpb]        ; the root directory (DOS 4's DPB,
        mov ax, [es:si + 11h]           ; as --rw requires): its first
        mov [xl_root], ax               ; sector, and its sectors
        mov ax, [es:si + 9]
        add ax, 15
        mov cl, 4
        shr ax, cl
        mov [xl_rootn], ax
        mov word [xl_own], 0
        mov word [xl_dirs], 0
        mov di, dirstk                  ; the walk: a frame a directory
        mov [dirsp], di                 ; (cluster, 0 the root; sector in
        xor ax, ax                      ; it; entry in the sector)
        mov [di], ax
        mov [di + 2], ax
        mov [di + 4], ax
.sector:
        call dir_sector                 ; the frame's sector to dirbuf
        jnc .entry
        test al, al
        jnz .err                        ; AL = E_
.up:    mov di, [dirsp]                 ; the directory's end: back to
        cmp di, dirstk                  ; its parent, whose sector is
        je .walked                      ; read again
        sub di, 6
        mov [dirsp], di
        jmp .sector
.entry: mov di, [dirsp]
        mov si, [di + 4]
        cmp si, 16
        jb .ent
        mov word [di + 4], 0            ; the next sector
        inc word [di + 2]
        jmp .sector
.ent:   inc word [di + 4]
        mov cl, 5
        shl si, cl
        add si, dirbuf
        mov al, [si]
        test al, al                     ; the directory's end
        jz .up
        cmp al, 0E5h                    ; deleted
        je .entry
        cmp al, '.'                     ; . and ..
        je .entry
        mov al, [si + 0Bh]
        cmp al, 0Fh                     ; a long name's part
        je .entry
        test al, 08h                    ; the volume label
        jnz .entry
        mov ax, [si + 1Ah]              ; its first cluster
        test ax, ax
        jnz .clus
        test byte [si + 0Bh], 10h       ; an empty file; a directory
        jz .entry                       ; always has one
        jmp .bad
.clus:  cmp ax, 2
        jb .bad
        cmp ax, [maxclus]
        ja .bad
        call in_image
        jnc .other
        cmp ax, [firclus]               ; the image's own entry, once,
        jne .shared                     ; a file's
        test byte [si + 0Bh], 10h
        jnz .shared
        inc word [xl_own]
        cmp word [xl_own], 1
        ja .shared
        jmp .entry
.other: test byte [si + 0Bh], 10h       ; a directory: walked now
        jz .entry
        mov di, [dirsp]
        add di, 6
        cmp di, dirstk + DIRDEPTH * 6
        jae .bad
        mov [dirsp], di
        mov [di], ax
        mov word [di + 2], 0
        mov word [di + 4], 0
        call dir_count
        jc .bad
        jmp .sector
.walked:
        cmp word [xl_own], 1            ; the image's entry was seen
        jne .bad
        clc
        ret
.bad:   mov al, E_VOLCHK
.err:   stc
        ret

; dir_sector: the sector of the walk's frame (dirsp) read into dirbuf;
; a subdirectory's next cluster taken when one is done.  CF at the
; directory's last sector, with AL = 0; or AL = an E_ code.
dir_sector:
        mov di, [dirsp]
        mov ax, [di]
        test ax, ax
        jnz .sub
        mov ax, [di + 2]                ; the root: its sectors
        cmp ax, [xl_rootn]
        jae .end
        add ax, [xl_root]
        xor dx, dx
        jmp .read
.sub:   mov ax, [di + 2]
        cmp ax, [spc]
        jb .in
        mov ax, [di]                    ; the next cluster
        call fat_next
        jc .err
        cmp ax, 0FFF8h
        jae .end
        cmp ax, 2
        jb .bad
        cmp ax, [maxclus]
        ja .bad
        mov di, [dirsp]
        mov [di], ax
        mov word [di + 2], 0
        call dir_count
        jc .bad
.in:    mov ax, [di]                    ; firstsec + (cluster - 2) << shift
        sub ax, 2                       ; + the sector in it
        xor dx, dx
        mov cl, [shift]
        xor ch, ch
        jcxz .ns
.sh:    shl ax, 1
        rcl dx, 1
        loop .sh
.ns:    add ax, [firstsec]
        adc dx, 0
        add ax, [di + 2]
        adc dx, 0
.read:  mov cx, 1
        push cs
        pop es
        mov di, dirbuf
        call host_read
        jnc .r
.bad:   mov al, E_VOLCHK
.err:   stc
        ret
.end:   xor al, al
        stc
.r:     ret

; dir_count: one more directory cluster walked; CF if there are more
; than the volume has clusters (a loop).  DI kept.
dir_count:
        inc word [xl_dirs]
        mov ax, [maxclus]
        cmp ax, [xl_dirs]               ; CF: maxclus < dirs
        ret

; in_image: CF if cluster AX is one of the image's (its first sector in
; one of slot BP's extents).  Registers kept.
in_image:
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        sub ax, 2
        xor dx, dx
        mov cl, [shift]
        xor ch, ch
        jcxz .ns
.sh:    shl ax, 1
        rcl dx, 1
        loop .sh
.ns:    add ax, [firstsec]
        adc dx, 0
        lea si, [bp + S.extents]
        mov cx, [bp + S.nextent]
.l:     jcxz .no
        mov bx, ax
        mov di, dx
        sub bx, [si]
        sbb di, [si + 2]
        jnz .nx                         ; before it, or 64K or more past
        cmp bx, [si + 4]
        jb .yes
.nx:    add si, 6
        dec cx
        jmp .l
.yes:   stc
        jmp .r
.no:    clc
.r:     pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; the standard formats, as BPBs: the sizes an image may have
%macro fmt 9
        dw 512
        db %1
        dw 1
        db 2
        dw %2, %3
        db %4
        dw %5, %6, %7
        dd 0, 0
%endmacro
formats:
        fmt 1,  64,  320, 0FEh, 1,  8, 1, 0, 0  ; 160K
        fmt 1,  64,  360, 0FCh, 2,  9, 1, 0, 0  ; 180K
        fmt 2, 112,  640, 0FFh, 1,  8, 2, 0, 0  ; 320K
        fmt 2, 112,  720, 0FDh, 2,  9, 2, 0, 0  ; 360K
        fmt 2, 112, 1440, 0F9h, 3,  9, 2, 0, 0  ; 720K
        fmt 1, 224, 2400, 0F9h, 7, 15, 2, 0, 0  ; 1.2M
        fmt 1, 224, 2880, 0F0h, 9, 18, 2, 0, 0  ; 1.44M
        fmt 2, 240, 5760, 0F0h, 9, 36, 2, 0, 0  ; 2.88M
        dw 0, 0, 0, 0, 0                ; the end: total sectors 0

buf0:     times 512 db 0            ; the first FAT, the boot sector
buf1:     times 512 db 0            ; the other FATs; the spot check
dirbuf:   times 512 db 0            ; xlink_check's directory sector
DIRDEPTH  equ 32                    ; its directories in one another (a
                                    ; DOS path, 64 characters, has fewer)
dirstk:   times DIRDEPTH * 6 db 0   ; and the walk's frames
dirsp:    dw 0
xl_links: dw 0
xl_cnt:   dw 0
xl_own:   dw 0
xl_dirs:  dw 0
xl_root:  dw 0
xl_rootn: dw 0
chbuf:    times CWID * CHGT * 2 db 0    ; the screen under the chooser

; VFD's three stacks, each its own: the chooser's, the safe point's and
; the driver's.  Each runs on its own only, so none depends on what DOS
; or a hook keeps on another: the driver may run inside the safe point
; (a --rw drive's buffers written by its DOS calls), and on its own
; stack it never meets what DOS and INT 24h keep on the safe point's.
; The driver's holds the host driver (IO.SYS), INT 13h and its hooks,
; and hardware interrupts under it; the safe point's every INT 21h hook
; above VFD, DOS's saved registers and a critical error's INT 24h.
; Each starts filled with STKFILL, and INT 2Fh AL=4 says how much of
; each was never used, for the tests (stack_unused).
          align 2
chstack:  times 512 db STKFILL      ; the chooser's (interrupts nest on
chstacktop:                         ; it while it waits)
spstack:  times 512 db STKFILL      ; the safe point's
spstacktop:
drvstack: times 768 db STKFILL      ; the driver's
stacktop:
resident_end:

; The transient program works on slot 0 of its own copy (which becomes
; the resident one's slot 0 when it installs), by these names.
stg       equ slots
mounted   equ stg + S.mounted
changed   equ stg + S.changed
drive     equ stg + S.drive
hostdrv   equ stg + S.hostdrv
hostunit  equ stg + S.hostunit
hostdpb   equ stg + S.hostdpb
dpbdrv    equ stg + S.dpbdrv
imghandle equ stg + S.imghandle
imgsecs   equ stg + S.imgsecs
nextent   equ stg + S.nextent
extents   equ stg + S.extents
bpb       equ stg + S.bpb
imgpath   equ stg + S.imgpath
order     equ stg + S.order
oldnumio  equ stg + S.oldnumio
setnumio  equ stg + S.setnumio
olddpb    equ stg + S.olddpb
oldlink   equ stg + S.oldlink
oldcds    equ stg + S.oldcds
dpb       equ stg + S.dpb

; ======================================================================
; Transient part: the command line program.
; ======================================================================

main:
        cld
        mov di, bss_start               ; DOS does not clear it
        mov cx, bss_end - bss_start
        xor al, al
        rep stosb
        mov ah, 30h
        int 21h
        mov [dosmaj], al
        mov [dosmin], ah
        call parse_args

        cmp word [argc], 0
        je cmd_status
        mov si, [argv]
        mov di, s_help
        call streq
        je cmd_help
        mov di, s_h
        call streq
        je cmd_help
        mov di, s_q
        call streq
        je cmd_help
        mov di, s_sq
        call streq
        je cmd_help
        mov di, s_version
        call streq
        je cmd_version
        mov di, s_mount
        call streq
        je cmd_mount
        mov di, s_eject
        call streq
        je cmd_eject
        mov di, s_statusw
        call streq
        je cmd_status
        mov di, s_unload
        call streq
        je cmd_unload
        mov di, s_insert
        call streq
        je cmd_insert
        mov di, s_refresh
        call streq
        je cmd_refresh
        mov di, s_hotkey
        call streq
        je cmd_hotkey
        mov dx, m_badcmd
        jmp usage_error

cmd_help:
        mov si, m_usage
        call puts
        mov al, 0
        jmp exit

cmd_version:
        mov si, m_version
        call puts
        mov al, 0
        jmp exit

; bad usage: "vfd: MESSAGE 'ARG'" and the --help hint, status 1
usage_error:
        push si
        mov si, m_prefix
        call puts
        mov si, dx
        call puts
        mov si, m_q1
        call puts
        pop si
        call puts
        mov si, m_q2
        call puts
        mov si, m_try
        call puts
        mov al, 1
        jmp exit

; failure: "vfd: MESSAGE", status 2
fail:   push dx
        mov si, m_prefix
        call puts
        pop si
        call puts
        mov si, m_nl
        call puts
        mov al, 2
        jmp exit

exit:   cmp byte [stmperr], 0           ; an image's date not set: said,
        je .st                          ; and status 2 at least
        push ax
        call stamp_line
        pop ax
        cmp al, 2
        jae .st
        mov al, 2
.st:    mov cx, [actseg]                ; a VFD command no longer runs
        jcxz .x
        mov es, cx
        mov byte [es:cliact], 0
.x:     mov ah, 4Ch
        int 21h

; ----------------------------------------------------------------------
; checks common to every command

check_dos:
        mov al, [dosmaj]
        cmp al, 3
        jb .old
        ja .ok
        cmp byte [dosmin], 10
        jb .old
.ok:    push es
        mov ah, 52h                     ; the list of lists, for files_open
        int 21h
        mov [rlol], bx
        mov [rlol + 2], es
        pop es
        mov al, [dosmaj]
        mov word [cdssize], 51h         ; DOS 3.x
        mov word [drvoff], 12h          ; dpb_driver_addr, DOS 2 and 3
        mov word [sfsize], 35h          ; an SFT entry
        cmp al, 4
        jb .done
        mov word [cdssize], 58h
        mov word [drvoff], 13h
        mov word [sfsize], 3Bh
.done:  ret
.old:   mov dx, m_olddos
        jmp fail

; parse_drive: SI = "X:" -> AL = drive index; else usage error
parse_drive:
        mov al, [si]
        cmp al, 'A'
        jb .bad
        cmp al, 'Z'
        ja .bad
        cmp word [si + 1], ':'          ; ':' then the terminator
        jne .bad
        sub al, 'A'
        ret
.bad:   mov dx, m_baddrive
        jmp usage_error

; find_resident: CF clear and ES = resident segment if installed
find_resident:
        mov ax, MPX_ID << 8
        xor bx, bx
        xor cx, cx
        int 2Fh
        cmp al, 0FFh
        jne .no
        cmp bx, 'VF'
        jne .no
        cmp cx, 'D1'
        jne .no
        mov byte [es:cliact], 1         ; no safe point in a VFD command
        mov [actseg], es
        clc
        ret
.no:    push cs
        pop es
        stc
        ret

; ----------------------------------------------------------------------
; Ctrl-C and critical errors while VFD runs a command: Ctrl-C is ignored,
; and a critical error fails the call (or is ignored, if DOS does not
; allow failing it), so DOS never aborts the process.  That matters
; because VFD sometimes makes the resident copy's PSP the current one,
; to open or close the image there; an abort then would end the
; resident copy.  DOS puts both vectors back from the PSP at exit.
; Every critical error is recorded in criterr: an ignored one may leave
; DOS reporting success with wrong data, so MOUNT and EJECT check it
; (crit_check) before they change anything, and refuse.

int23:  iret

int24:  mov byte [cs:criterr], 1
        mov al, 3                       ; fail
        test ah, 08h
        jnz .r
        mov al, 0                       ; ignore
        test ah, 20h
        jnz .r
        mov al, 3
.r:     iret

guard:  mov byte [criterr], 0
        mov dx, int23
        mov ax, 2523h
        int 21h
        mov dx, int24
        mov ax, 2524h
        int 21h
        ret

; find_iosys: DX:AX = IO.SYS's own block driver (D11 S2), from DOS's
; chain of device drivers, which no DPB can change: the last block
; device in it (CONFIG.SYS's drivers come before IO.SYS's own, which
; end the chain), if it is in IO.SYS's segment (70h, where DOS 3 and 4
; load it); else 0:0, which no DPB has, so --rw is refused.  A layer
; that has put itself in DPBs (the first one's too) before VFD is
; installed is never taken for IO.SYS.  AX, DX only.
find_iosys:
        push bx
        push cx
        push di
        push es
        mov ah, 52h
        int 21h
        lea di, [bx + 22h]              ; the NUL device's header
        xor ax, ax
        xor dx, dx
        mov cx, 1000                    ; a damaged chain ends somewhere
.walk:  test byte [es:di + 5], 80h      ; attribute bit 15: a character
        jnz .next                       ; device
        mov ax, di
        mov dx, es
.next:  cmp word [es:di], 0FFFFh
        je .end
        les di, [es:di]
        loop .walk
        jmp .no
.end:   cmp dx, 70h
        je .r
.no:    xor ax, ax
        xor dx, dx
.r:     pop es
        pop di
        pop cx
        pop bx
        ret

; res_open: open imgpath as MOUNT did (open_mode), in the resident
; copy's PSP (segment ES).  CF, or AX = the handle there.  --rw: the
; image is held denying all, so a second open would be refused; MOUNT's
; own handle is handed over instead (give_res).
res_open:
        cmp byte [stg + S.rw], 0
        jne give_res
        push bx
        push dx
        mov bx, es
        mov ah, 50h
        int 21h
        mov dx, imgpath
        push bp
        mov bp, stg
        call open_mode
        pop bp
        int 21h
        pushf
        push ax
        mov bx, cs
        mov ah, 50h
        int 21h
        pop ax
        popf
        pop dx
        pop bx
        ret

; give_res: MOUNT's handle (handle) shared with the resident copy (ES,
; its PSP), as DOS shares one with a child at EXEC: a free entry of the
; resident PSP's file table gets the same SFT entry, whose count of
; handles goes up by one, and whose owner (sf_PID, 31h: DOS 4, which
; --rw requires) becomes the resident PSP, so that neither DOS nor SHARE
; closes it when MOUNT exits (they close the SFT entries the exiting
; process owns).  MOUNT's own handle is closed as usual later, the count
; back down: the image is never without a handle denying all.  CF if
; the resident's table is full, or DOS cannot say; else AX = the handle
; there.  Registers but AX kept.
give_res:
        push bx
        push cx
        push dx
        push di
        push es
        mov [gr_rseg], es
        mov bx, [handle]                ; MOUNT's handle: its SFT entry
        mov ax, 1220h
        int 2Fh
        jc .no
        mov dl, [es:di]
        mov es, [gr_rseg]               ; a free entry in the resident's
        mov cx, [es:32h]                ; file table
        les di, [es:34h]
        xor bx, bx
.free:  cmp byte [es:di + bx], 0FFh
        je .got
        inc bx
        cmp bx, cx
        jb .free
        jmp .no
.got:   mov [gr_jft], di
        mov [gr_jft + 2], es
        mov [gr_h], bx
        mov bl, dl
        xor bh, bh
        push dx
        mov ax, 1216h                   ; the SFT entry
        int 2Fh
        pop dx
        jc .no
        mov ax, [gr_rseg]
        mov bx, [gr_h]
        cli
        inc word [es:di]                ; sf_ref_count
        mov [es:di + 31h], ax           ; sf_PID: the resident copy's
        les di, [gr_jft]
        mov [es:di + bx], dl
        sti
        mov ax, bx
        clc
        jmp .r
.no:    stc
.r:     pop es
        pop di
        pop dx
        pop cx
        pop bx
        ret

; res_close: close handle BX of the resident copy's PSP (segment ES).
; CF and AX = DOS's error if the close failed (FFFFh, no handle: CF
; clear).
res_close:
        cmp bx, 0FFFFh
        je .r                           ; equal: CF clear
        push bx
        mov bx, es
        mov ah, 50h
        int 21h
        pop bx
        mov ah, 3Eh
        int 21h
        pushf
        push ax
        mov bx, cs
        mov ah, 50h
        int 21h
        pop ax
        popf
.r:     ret

; ----------------------------------------------------------------------
; VFD MOUNT d: image

cmd_mount:
        call check_dos
        mov cx, [argc]                  ; the options after d: and the
        cmp cx, 3                       ; image: --replace, --rw, --force,
        jb .nops                        ; each once
        cmp cx, 6
        ja .nops
        mov bx, argv + 6
        sub cx, 3
.opt:   jcxz .n3
        mov si, [bx]
        mov di, s_replace
        call streq
        jne .rw
        cmp byte [replace], 0
        jne .badopt
        mov byte [replace], 1
        jmp .onext
.rw:    mov di, s_force
        call streq
        jne .rw2
        cmp byte [force], 0
        jne .badopt
        mov byte [force], 1
        jmp .onext
.rw2:   mov di, s_rw
        call streq
        jne .badopt
        cmp byte [stg + S.rw], 0
        jne .badopt
        mov byte [stg + S.rw], 1
.onext: add bx, 2
        dec cx
        jmp .opt
.badopt:
        mov dx, m_badopt
        jmp usage_error
.nops:  mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n3:    mov si, [argv + 2]
        call parse_drive
        mov [drive], al
        call guard

        ; the image's full name
        mov si, [argv + 4]
        push cs
        pop es
        mov di, imgpath
        mov ah, 60h
        int 21h
        jnc .named
        mov dx, m_noopen
        jmp fail_name
.named:
        call dir_check                  ; a directory: its first image

        ; write DOS's dirty buffers, so that the FAT and the image on
        ; the disk are what DOS has
        mov ah, 0Dh
        int 21h

        ; open it denying others write access, so that from now on no
        ; one can change it through DOS (if sharing is enforced, below);
        ; --rw: read/write, denying all (D11 S4); DOS refuses a
        ; read-only file
        mov dx, imgpath
        mov bp, stg
        call open_mode
        int 21h
        jnc .opened
        mov dx, m_noopen
        cmp byte [stg + S.rw], 0
        je .nouse
        mov dx, m_norw
.nouse: jmp fail_name
.opened:
        mov [handle], ax

        ; is sharing enforced (D9)?  The same check every insertion
        ; makes (sharecheck)
        mov bp, stg
        mov dx, imgpath
        call sharecheck
        jnc .sft
        call errmsg
        jmp fail_close

        ; the file's SFT entry, host drive, size, BPB and extents
.sft:   call find_resident              ; (no image on a VFD drive)
        mov ax, es
        jnc .vseg
        xor ax, ax
.vseg:  mov [vfdseg], ax
        test ax, ax                     ; IO.SYS's driver (D11 S2), and
        jz .first                       ; the first DPB's (phantom): the
        mov es, ax                      ; resident copy's, or found now
        mov ax, [es:firstdrv]           ; (VFD is not yet in the chain)
        mov [firstdrv], ax
        mov ax, [es:firstdrv + 2]
        mov [firstdrv + 2], ax
        mov ax, [es:iosysdrv]
        mov dx, [es:iosysdrv + 2]
        jmp .iosys
.first: mov ah, 52h
        int 21h
        les bx, [es:bx]
        mov si, [drvoff]
        mov ax, [es:bx + si]
        mov [firstdrv], ax
        mov ax, [es:bx + si + 2]
        mov [firstdrv + 2], ax
        call find_iosys
.iosys: mov [iosysdrv], ax
        mov [iosysdrv + 2], dx
        push cs
        pop es
        mov ax, [drvoff]
        mov [dpbdrv], ax
        mov bp, stg                     ; examine's and img_read's slot
        call examine
        jnc .examined
        call errmsg
        cmp al, E_NOPROBE
        ja .exnamed
        jmp fail_close
.exnamed: jmp fail_name_close
.examined:
        call verify
        mov ah, 0Dh                     ; DOS's buffers: written, and all
        int 21h                         ; dropped (MS-DOS 4's disk reset),
                                        ; the clean ones from the verify
                                        ; too: none may hold an image
                                        ; sector VFD could write (D11 S5)
        call crit_check                 ; nothing above was ignored

        mov byte [mounted], 1
        mov byte [changed], 1

        call find_resident
        jnc .inst
        mov [rseg], cs                  ; not installed: this copy will be,
        mov word [rslot], stg           ; slot 0
        mov byte [order], 1
        jmp install
.inst:  mov [rseg], es
        mov al, [drive]
        call find_slot
        jnc .same
        jmp attach                      ; a drive VFD does not serve yet

        ; a drive VFD serves: change the image in it
.same:  mov [rslot], bx
        call wfiles                     ; --rw: files open on the old image
        rcl byte [stg + S.openwr], 1    ; to write: only if the user says
        call ask_change                 ; so (or --force); said once done
        jnc .nowf
        mov dx, m_wfiles2
        jmp fail_close
.nowf:  mov es, [rseg]
        call release_leaks              ; handles kept from before first:
        jnc .noleak                     ; none may pile up
        mov dx, m_oldopen
        jmp fail_close
.noleak:
        call res_open                   ; the resident copy's own handle
        jnc .resopen
        mov dx, m_noopen
        jmp fail_close
.resopen:
        mov [imghandle], ax
        mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0           ; the new handle goes again, and
        je .commit                      ; the old image stays
        mov bx, [imghandle]
        call keep_res
        call crit_check
.commit:
        mov es, [rseg]                  ; the old image written: its date
        mov bx, [rslot]                 ; and time now
        call res_stamp
        push ds                         ; no insertion of its own pending
        mov bl, [drive]
        mov ax, MPX_ID << 8 | 2
        int 2Fh
        pop ds
        mov es, [rseg]
        mov di, [rslot]
        mov bx, [es:di + S.imghandle]   ; the old image's handle
        mov si, stg
        mov cx, S.mend
        cli
        rep movsb
        inc word [es:di + S.gen - S.mend]
        sti
        call wfiles_done                ; the change is made
        call keep_res                   ; closed only now: no gap
        jnc .oldclosed
        mov dx, m_closeold
        jmp .oldbad
.oldclosed:
        mov dx, m_critold
        cmp byte [criterr], 0
        je .oldok
.oldbad:
        push dx
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        call mounted_line               ; mounted, but say what went wrong
        mov es, [rseg]
        mov bx, [rslot]
        call cat_commit
        pop dx
        jmp fail
.oldok: mov bx, [handle]
        mov ah, 3Eh
        int 21h
        jmp mounted_cat

; another drive for a resident VFD, in a free slot
attach:
        mov bx, slots                   ; a free slot, and the next order
        xor dx, dx
        mov cx, NSLOT
.slot:  mov al, [es:bx + S.order]
        test al, al
        jnz .used
        mov [rslot], bx
.used:  cmp al, dl
        jbe .next
        mov dl, al
.next:  add bx, S_size
        loop .slot
        cmp word [rslot], 0
        jne .free
        mov dx, m_twodrives
        jmp fail_close
.free:  inc dl
        mov [order], dl
        call attach_check
        call attach_prepare
        mov es, [rseg]
        call release_leaks              ; handles kept from before first
        jnc .noleak
        mov dx, m_oldopen
        jmp fail_close
.noleak:
        call res_open
        jnc .opened
        mov dx, m_noopen
        jmp fail_close
.opened:
        mov [imghandle], ax
        mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0           ; the slot is not taken, DOS's
        je .copy                        ; tables are untouched
        mov bx, [imghandle]
        call keep_res
        call crit_check
.copy:  mov si, stg                     ; the whole slot, then DOS's tables
        mov di, [rslot]
        mov cx, S_size
        cli
        rep movsb
        call attach_commit
        sti
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        jmp mounted_cat

; first MOUNT: become the drive and stay resident
install:
        call attach_check
        call attach_prepare
        mov ah, 34h                     ; InDOS, for the safe point
        int 21h
        mov [indos], bx
        mov [indos + 2], es
        mov ax, 3500h + 2Fh
        int 21h
        mov [old2f], bx
        mov [old2f + 2], es
        mov ax, 3500h + 21h
        int 21h
        mov [old21], bx
        mov [old21 + 2], es
        mov ax, 3500h + 13h
        int 21h
        mov [old13], bx
        mov [old13 + 2], es
        mov ax, 3500h + 09h
        int 21h
        mov [old9], bx
        mov [old9 + 2], es
        mov ax, 3500h + 16h
        int 21h
        mov [old16], bx
        mov [old16 + 2], es
        mov ax, 3500h + 15h
        int 21h
        mov [old15], bx
        mov [old15 + 2], es
        mov ah, 0C0h                    ; does INT 9 call INT 15h AH=4Fh?
        stc
        int 15h
        jc .xt
        test ah, ah
        jnz .xt
        test byte [es:bx + 5], 10h
        jz .xt
        mov byte [kbmode], 1
        jmp .kb
.xt:    mov ax, 0F000h                  ; no: an IBM PC (FFh) or XT (FEh,
        mov es, ax                      ; FBh), by its model byte?  Else
        mov al, [es:0FFFEh]             ; no hotkey: a port 60h read is
        cmp al, 0FFh                    ; not known to be safe
        je .isxt
        cmp al, 0FEh
        je .isxt
        cmp al, 0FBh
        jne .kb
.isxt:  mov byte [kbmode], 2
.kb:
        xor ax, ax                      ; the hotkey: F12 with an enhanced
        mov es, ax                      ; keyboard (it has one), else F10
        test byte [es:496h], 10h
        jnz .f12
        mov byte [hotscan], 44h
.f12:   cli
        call attach_commit
        sti
        mov dx, int2f
        mov ax, 2500h + 2Fh
        int 21h
        mov dx, int13
        mov ax, 2500h + 13h
        int 21h
        mov dx, int9
        mov ax, 2500h + 09h
        int 21h
        mov dx, int16
        mov ax, 2500h + 16h
        int 21h
        mov dx, int15
        mov ax, 2500h + 15h
        int 21h
        mov dx, int21                   ; last: nothing pending before
        mov ax, 2500h + 21h
        int 21h

        call mounted_line
        push cs
        pop es
        mov bx, slots
        call cat_commit
        mov si, m_resident
        call puts
        mov ax, resident_end + 15
        and ax, 0FFF0h
        call putdec
        mov si, m_bytes
        call puts

        ; this PSP stays, and keeps the image open: its handle is ours
        mov ax, [handle]
        mov [imghandle], ax
        xor bx, bx                      ; the standard handles go: they
.std:   cmp bx, [handle]                ; would keep whatever they were
        je .skip                        ; redirected to open for ever
        mov ah, 3Eh
        int 21h
.skip:  inc bx
        cmp bx, 5
        jb .std
        mov es, [2Ch]                   ; the environment
        mov ah, 49h
        int 21h
        mov dx, (resident_end - $$ + 100h + 15) >> 4
        mov ax, 3100h
        int 21h

mounted_msg:
        call mounted_line
        mov al, 0
        jmp exit

; mounted_cat: mounted in slot rslot of the resident copy rseg, with
; the catalog if a directory was mounted
mounted_cat:
        call mounted_line
        mov es, [rseg]
        mov bx, [rslot]
        call cat_commit
        mov al, 0
        jmp exit

; dir_check: if imgpath names a directory, scan it (scan_dir) for the
; catalog, and make imgpath its first image: MOUNT goes on with that.
; Refused if it has none.  Else nothing.
dir_check:
        mov si, imgpath
        call strlen_si
        mov bx, cx
        cmp byte [imgpath + bx - 1], '\'   ; a root
        je .dir
        mov ax, 4300h
        mov dx, imgpath
        int 21h
        jc .r
        test cl, 10h
        jz .r
.dir:   mov si, imgpath
        call strlen_si
        cmp cx, CATDIRSZ - 1
        jb .len
        mov dx, m_dirlong
        jmp fail_name
.len:   push cs
        pop es
        mov di, catdir
        inc cx
        rep movsb
        call scan_dir
        jc fail_scan
        cmp byte [catn], 0
        jne .some
        mov dx, m_noimages
        jmp fail_name
.some:  xor al, al
        call build_path
        mov si, chpath
        mov di, imgpath
        mov cx, CATDIRSZ + 14
        rep movsb
        mov word [argv + 4], imgpath    ; what messages name from now on
        mov byte [dirmode], 1
.r:     ret

; scan_dir: the catalog (catn, catmore, catalog) of the directory catdir,
; in this copy: every file of a standard image size (160K to 2.88M),
; by name; the first MAXCAT kept.  Hidden and system files, and
; directories, are not looked at.  CF and AX = DOS's error if the
; directory could not be read to its end (an empty one can).
scan_dir:
        mov byte [catn], 0
        mov word [catmore], 0
        mov ah, 1Ah
        mov dx, dta
        int 21h
        push cs
        pop es
        mov si, catdir                  ; catdir\*.*
        mov di, chpath
.cp:    lodsb
        stosb
        test al, al
        jnz .cp
        dec di
        cmp byte [di - 1], '\'
        je .star
        mov al, '\'
        stosb
.star:  mov ax, '*.'
        stosw
        mov ax, '*'
        stosw
        mov ah, 4Eh
        xor cx, cx
        mov dx, chpath
        int 21h
        jnc .f
        cmp ax, 2                       ; no file at all: empty
        je .end
        jmp .err
.f:     call scan_one
        mov ah, 4Fh
        int 21h
        jnc .f
.err:   cmp ax, 18                      ; no more files: the end
        stc
        jne .r
.end:   clc
.r:     ret

; fail_scan: "vfd: cannot list the directory 'DIR' (DOS error N)",
; status 2, for scan_dir's error AX
fail_scan:
        push ax
        mov si, m_prefix
        call puts
        mov si, m_cantlist
        call puts
        mov si, m_q1
        call puts
        mov si, catdir
        call puts
        mov si, m_doserr
        call puts
        pop ax
        call putdec
        mov si, m_rparen
        call puts
        mov al, 2
        jmp exit

; scan_one: the file DTA found, into the catalog if it is an image
scan_one:
        mov ax, [dta + 1Ah]             ; its size: a format's?
        mov dx, [dta + 1Ch]
        mov si, fmtsizes
        xor bx, bx
.s:     cmp ax, [si]
        jne .n
        cmp dx, [si + 2]
        je .ok
.n:     add si, 4
        inc bx
        cmp bx, 8
        jb .s
        ret
.ok:    push cs
        pop es
        mov di, nbuf                    ; NAME.EXT as FCB-style NAMEEXT
        mov cx, 11
        mov al, ' '
        rep stosb
        mov [nbuf + 11], bl
        mov si, dta + 1Eh
        mov di, nbuf
.c:     lodsb
        test al, al
        jz .named
        cmp al, '.'
        je .dot
        stosb
        jmp .c
.dot:   mov di, nbuf + 8
        jmp .c
.named: xor dl, dl                      ; DL = where it goes
.p:     cmp dl, [catn]
        jae .at
        mov al, dl
        call entry_si
        mov di, nbuf
        mov cx, 11
        repe cmpsb
        ja .at                          ; the entry is after it
        inc dl
        jmp .p
.at:    cmp dl, MAXCAT
        jb .ins
        inc word [catmore]              ; after the last kept
        ret
.ins:   mov al, [catn]
        cmp al, MAXCAT
        jb .room
        inc word [catmore]              ; the last kept drops out
        dec al
.room:  mov [catn], al                  ; entries DL to AL - 1 move up
        mov ah, al
        sub ah, dl
        mov al, ah
        mov ah, 12
        mul ah
        mov cx, ax
        mov al, [catn]
        call entry_si
        mov di, si
        add di, 11
        dec si
        std
        rep movsb
        cld
        inc byte [catn]
        mov al, dl
        call entry_si
        mov di, si
        mov si, nbuf
        mov cx, 12
        rep movsb
        ret

; cat_commit: if a directory was mounted (dirmode), its catalog goes to
; the copy ES (this one when installing), for slot BX; then the
; catalog's line
cat_commit:
        cmp byte [dirmode], 0
        je .r
        mov ax, es
        mov dx, cs
        cmp ax, dx
        je .own
        mov si, catn
        mov di, si
        mov cx, catalog + MAXCAT * 12 - catn
        cli
        rep movsb
        mov [es:catslot], bx
        sti
        jmp cat_line
.own:   mov [catslot], bx
        jmp cat_line
.r:     ret

; cat_line: "A: chooses from 'DIR': N images, hotkey Ctrl+Alt+F12", for
; the catalog of the resident copy ES
cat_line:
        mov bx, [es:catslot]
        mov al, [es:bx + S.drive]
        call putdrive
        mov si, m_chooses
        call puts
        push ds
        push es
        pop ds
        mov si, catdir
        call puts
        pop ds
        mov si, m_q3
        call puts
        mov al, [es:catn]
        xor ah, ah
        push ax
        call putdec
        mov si, m_images
        pop ax
        cmp ax, 1
        jne .pl
        mov si, m_image
.pl:    call puts
        mov ax, [es:catmore]
        test ax, ax
        jz .hot
        mov si, m_more1
        call puts
        call putdec
        mov si, m_more2
        call puts
.hot:   mov si, m_hotnone
        cmp byte [es:kbmode], 0
        je .k
        mov si, m_comma2
        call puts
        call putcombo
        mov si, m_nl
.k:     jmp puts

; putcombo: the hotkey of resident copy ES, as "Ctrl+Alt+F12"
putcombo:
        mov bl, [es:hotmods]
        mov si, m_ctrl
        test bl, 04h
        jz .a
        call puts
.a:     mov si, m_alt
        test bl, 08h
        jz .s
        call puts
.s:     mov si, m_shift
        test bl, 01h
        jz .k
        call puts
.k:     mov al, [es:hotscan]
        mov si, keytab
.l:     cmp byte [si], 0
        je .r
        cmp al, [si]
        je .p
        add si, 5
        jmp .l
.p:     inc si
        jmp puts
.r:     ret

; ----------------------------------------------------------------------
; VFD HOTKEY [combination]: say the hotkey, or make it another, such as
; Ctrl+Shift+F5 or Alt+V: Ctrl, Alt or Shift, at least Ctrl or Alt, and
; one of F1 to F12, A to Z, 0 to 9, joined by +.  The modifiers must be
; down exactly so.

cmd_hotkey:
        call find_resident
        jnc .inst
        mov dx, m_notinst1
        jmp fail
.inst:  mov [rseg], es
        cmp word [argc], 1
        je .show
        cmp word [argc], 2
        je .set
        mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.set:   mov si, [argv + 2]
        call parse_combo
        jnc .ok
        mov si, [argv + 2]
        jmp usage_error
.ok:    mov es, [rseg]
        cli
        mov [es:hotscan], al
        mov [es:hotmods], ah
        mov byte [es:hotdown], 0
        mov byte [es:popreq], 0
        sti
        cmp al, 57h                     ; F11, F12 on a keyboard that
        jb .show                        ; may have neither
        xor ax, ax
        mov es, ax
        test byte [es:496h], 10h
        jnz .show
        mov si, m_prefix
        call puts
        mov si, m_nof12
        call puts
.show:  mov es, [rseg]
        mov si, m_hotis
        call puts
        call putcombo
        mov si, m_nl
        call puts
        cmp byte [es:kbmode], 0
        jne .done
        mov si, m_prefix
        call puts
        mov si, m_hotnone + 2
        call puts
.done:  mov al, 0
        jmp exit

; parse_combo: SI = a combination, upper case: CF clear and AL = the
; key's scan code, AH = the modifiers; else CF and DX = why
parse_combo:
        xor bx, bx                      ; BL key, BH modifiers
.tok:   mov di, nbuf                    ; a word, to + or the end
        xor cx, cx
.c:     lodsb
        cmp al, '+'
        je .w
        test al, al
        jz .w
        cmp cx, 5
        jae .bad
        mov [di], al
        inc di
        inc cx
        jmp .c
.w:     mov byte [di], 0
        mov dl, al                      ; '+' or 0
        jcxz .bad
        push si
        mov si, nbuf
        mov ah, 04h
        mov di, s_ctrlw
        call streq
        je .mod
        mov ah, 08h
        mov di, s_altw
        call streq
        je .mod
        mov ah, 01h
        mov di, s_shiftw
        call streq
        je .mod
        mov di, keytab                  ; a key
.k:     cmp byte [di], 0
        je .badp
        push di
        inc di
        call streq
        pop di
        je .key
        add di, 5
        jmp .k
.key:   test bl, bl
        jnz .badp                       ; two keys
        mov bl, [di]
        jmp .next
.mod:   test bh, ah
        jnz .badp                       ; twice
        or bh, ah
.next:  pop si
        test dl, dl
        jnz .tok
        test bl, bl
        jz .bad                         ; no key
        test bh, 0Ch
        jz .nomod
        mov ax, bx
        clc
        ret
.badp:  pop si
.bad:   mov dx, m_hkbad
        stc
        ret
.nomod: mov dx, m_hkmod
        stc
        ret

; find_slot: the slot of resident copy ES serving drive AL: CF clear
; and BX = it, or CF
find_slot:
        mov bx, slots
        mov cx, NSLOT
.l:     cmp byte [es:bx + S.order], 0
        je .n
        cmp [es:bx + S.drive], al
        je .f
.n:     add bx, S_size
        loop .l
        stc
        ret
.f:     clc
        ret

; ----------------------------------------------------------------------
; Attaching a drive to DOS, in three steps: attach_check, that DOS can
; spare it (fail_close if not); attach_prepare, the slot's attach part
; and DPB, in stg, for slot rslot of the copy at rseg; attach_commit,
; with interrupts off, the chain link, NUMIO and the CDS entry.
;
; A drive DOS has no DPB for is added at the end of the chain, if it is
; below LASTDRIVE.  A DPB DOS has for the drive is replaced if it is a
; phantom floppy's (see phantom), or, with --replace, a real floppy's
; (A: or B: on IO.SYS's driver, the BIOS has it), either with no file
; open on it; never anything else.  Its CDS entry must be in use only for that
; DPB: not SUBST, JOIN or network.

attach_check:
        mov ah, 52h                     ; the list of lists
        int 21h
        mov [lol], bx
        mov [lol + 2], es
        mov al, [drive]
        cmp al, [es:bx + 21h]           ; LASTDRIVE
        jb .inrange
        mov dx, m_lastdrive
        jmp fail_close
.inrange:
        les di, [es:bx + 16h]           ; the CDS array
        xor ah, ah
        mul word [cdssize]
        add di, ax
        mov [cds], di
        mov [cds + 2], es
        mov ax, [es:di + 45h]           ; the DPB it points at, if any
        mov [cdsdpb], ax
        mov ax, [es:di + 47h]
        mov [cdsdpb + 2], ax
        mov byte [isreplace], 0
        call find_dpb
        jc .nodpb
        call phantom
        jnc .open                       ; a phantom: replaced
        cmp al, 2
        jne .used                       ; not a floppy at all
        cmp byte [replace], 0
        je .used                        ; a real floppy: only if told
.open:  mov ax, [olddpb]                ; either way, with no file open
        mov dx, [olddpb + 2]            ; through it (a phantom B: may be
        call files_open                 ; the one real drive's alias)
        jnc .take
        mov dx, m_filesopen2
        jmp fail_close
.take:  mov byte [isreplace], 1
.nodpb: les di, [cds]
        mov ax, [es:di + 43h]
        test ax, 0B000h                 ; network, JOIN, SUBST
        jnz .used
        test ax, 4000h                  ; in use: only as that DPB
        jz .free
        cmp byte [isreplace], 0
        je .used
        mov ax, [cdsdpb]
        cmp ax, [olddpb]
        jne .used
        mov ax, [cdsdpb + 2]
        cmp ax, [olddpb + 2]
        je .free
.used:  mov dx, m_inuse
        jmp fail_close
.free:  ret

attach_prepare:
        ; keep DOS's CDS entry, for UNLOAD to put back
        push ds
        lds si, [cds]
        push cs
        pop es
        mov di, oldcds
        mov cx, [cs:cdssize]
        rep movsb
        pop ds
        ; the DPB, from the image's BPB
        mov si, bpb
        mov bp, dpb
        mov ah, 53h
        int 21h
        push cs
        pop ds
        mov al, [drive]
        mov [dpb], al
        xor cl, cl                      ; the unit: the slot's number
        cmp word [rslot], slots
        je .unit
        inc cl
.unit:  mov [dpb + 1], cl
        mov bx, [drvoff]
        mov word [dpb + bx], devhdr
        mov ax, [rseg]
        mov [dpb + bx + 2], ax
        mov byte [dpb + bx + 5], 0FFh   ; never accessed: media check
        mov word [dpb + bx + 6], 0FFFFh ; the end of the chain
        mov word [dpb + bx + 8], 0FFFFh
        ; its place in the chain: the DPB it replaces, or the end
        mov si, bx
        add si, 6                       ; dpb_next_dpb
        les bx, [lol]
        mov al, [es:bx + 20h]           ; NUMIO, and what it becomes
        mov [oldnumio], al
        mov ah, [drive]
        inc ah
        cmp ah, al
        jae .numio
        mov ah, al
.numio: mov [setnumio], ah
        cmp byte [isreplace], 0
        je .toend
        les bx, [olddpb]                ; ours goes where it was
        mov ax, [es:bx + si]
        mov dx, [es:bx + si + 2]
        mov [dpb + si], ax
        mov [dpb + si + 2], dx
        ret
.toend: mov di, bx                      ; the last link
        mov cx, 32
.walk:  cmp word [es:di], 0FFFFh
        je .last
        les di, [es:di]
        add di, si
        loop .walk
        mov dx, m_nochain
        jmp fail_close
.last:  mov [oldlink], di
        mov [oldlink + 2], es
        mov word [olddpb], 0
        mov word [olddpb + 2], 0
        ret

; attach_commit: with interrupts off (the caller's), DS = CS
attach_commit:
        les di, [oldlink]
        mov ax, [rslot]
        add ax, S.dpb
        mov [es:di], ax
        mov dx, [rseg]
        mov [es:di + 2], dx
        les bx, [lol]
        mov cl, [setnumio]
        mov [es:bx + 20h], cl
        ; the CDS entry: "X:\", in use, our DPB
        les di, [cds]
        push ax
        mov al, [drive]
        add al, 'A'
        mov ah, ':'
        stosw
        mov ax, '\'
        stosw
        pop ax
        mov di, [cds]
        mov word [es:di + 43h], 4000h   ; curdir_flags: in use
        mov [es:di + 45h], ax           ; curdir_devptr
        mov [es:di + 47h], dx
        mov word [es:di + 49h], 0FFFFh  ; curdir_ID: not yet known
        mov word [es:di + 4Bh], 0FFFFh
        mov word [es:di + 4Dh], 0       ; curdir_user_word
        mov word [es:di + 4Fh], 2       ; curdir_end
        cmp word [cdssize], 58h
        jb .done
        mov byte [es:di + 51h], 0       ; curdir_type
        mov word [es:di + 52h], 0       ; curdir_ifs_hdr
        mov word [es:di + 54h], 0
        mov word [es:di + 56h], 0       ; curdir_fsda
.done:  ret

; find_dpb: look for a DPB for our drive in DOS's chain of DPBs.  CF
; clear if there is one: olddpb is it, and oldlink the link (in the list
; of lists or the DPB before) that points at it; ES:DI = the DPB.
find_dpb:
        les di, [lol]                   ; ES:DI: a link
        mov si, [drvoff]
        add si, 6                       ; dpb_next_dpb
        mov cx, 32
        mov al, [drive]
.walk:  cmp word [es:di], 0FFFFh        ; the end
        je .none
        mov [oldlink], di
        mov [oldlink + 2], es
        les di, [es:di]
        cmp [es:di], al
        je .found
        add di, si
        loop .walk
.none:  stc
        ret
.found: mov [olddpb], di
        mov [olddpb + 2], es
        clc
        ret

; phantom: what the DPB at ES:DI, for our drive, is.  CF clear: a
; floppy drive the BIOS does not have: A: or B: on IO.SYS's own driver,
; IO.SYS's unit of the same number, with fewer floppy drives in the
; BIOS's equipment word than that.  MS-DOS 4.00 keeps A: and B: on a
; machine with no floppy drive, and one drive serves as both A: and B:;
; reading such a drive fails.  Else CF, and AL = 2 for a floppy drive
; the BIOS has, 0 for anything else.
phantom:
        mov al, [drive]
        cmp al, 2
        jae .no
        cmp [es:di], al                 ; for this drive
        jne .no
        cmp [es:di + 1], al             ; IO.SYS's unit of the same number
        jne .no
        mov bx, [drvoff]                ; on IO.SYS's driver (the first
        mov dx, [es:di + bx]            ; DPB's, as DOS's drives were
        cmp dx, [firstdrv]              ; when VFD was installed)
        jne .no
        mov dx, [es:di + bx + 2]
        cmp dx, [firstdrv + 2]
        jne .no
        int 11h                         ; floppy drives in the BIOS
        xor cl, cl
        test al, 1
        jz .count
        mov cl, al
        rol cl, 1
        rol cl, 1
        and cl, 3
        inc cl
.count: mov al, 2
        cmp [drive], cl
        jb .real                        ; a real drive
        clc
        ret
.no:    mov al, 0
.real:  stc
        ret

; "A: is C:\X.IMG, 2880 sectors in 3 extents on C:, read-only" (or
; read-write)
mounted_line:
        mov al, [drive]
        call putdrive
        mov si, m_is
        call puts
        mov si, imgpath
        call puts
        mov si, m_comma
        call puts
        mov ax, [imgsecs]
        call putdec
        mov si, m_secsin
        call puts
        mov ax, [nextent]
        call putdec
        mov si, m_extson
        call puts
        mov al, [hostdrv]
        call putdrive
        mov si, m_ro
        cmp byte [stg + S.rw], 0
        je .p
        mov si, m_rw                    ; --rw; writes refused while the
        mov es, [rseg]                  ; host is no longer on IO.SYS's
        mov ax, [es:iosysdrv]           ; own driver (D11 S2)
        mov [iosysdrv], ax
        mov ax, [es:iosysdrv + 2]
        mov [iosysdrv + 2], ax
        push bp
        mov bp, stg
        call host_ours
        pop bp
        je .p
        mov si, m_rwbad
.p:     call puts
        ret

; crit_check: refuse (fail_close) if a critical error was recorded
crit_check:
        cmp byte [criterr], 0
        jne .bad
        ret
.bad:   mov dx, m_crit
        jmp fail_close

fail_close:
        push dx
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        pop dx
        jmp fail

; "vfd: MESSAGE 'NAME'", status 2
fail_name:
        push dx
        mov si, m_prefix
        call puts
        pop si
        call puts
        mov si, m_q1
        call puts
        mov si, [argv + 4]
        call puts
        mov si, m_q2
        call puts
        mov al, 2
        jmp exit

; errmsg: AL = an E_ code -> DX = its message
errmsg: push bx
        mov bl, al
        xor bh, bh
        shl bx, 1
        mov dx, [errmsgs - 2 + bx]
        pop bx
        ret

fail_name_close:
        push dx
        mov bx, [handle]
        mov ah, 3Eh
        int 21h
        pop dx
        jmp fail_name

; ----------------------------------------------------------------------
; verify: the whole image, read through DOS and through the extents,
; must be the same.

verify:
        mov bx, [handle]
        mov ax, 4200h
        xor cx, cx
        xor dx, dx
        int 21h
        xor ax, ax
        mov [vsec], ax
.loop:  mov cx, [imgsecs]
        sub cx, [vsec]
        jz .done
        cmp cx, 8
        jbe .n
        mov cx, 8
.n:     mov [vcount], cx
        mov dx, cx
        mov cl, 9
        shl dx, cl
        mov cx, dx
        mov bx, [handle]
        mov dx, bufa
        mov ah, 3Fh
        int 21h
        jc .rerr
        cmp ax, cx
        jne .rerr
        mov dx, [vsec]
        mov cx, [vcount]
        push cs
        pop es
        mov di, bufb
        call img_read
        jc .rerr
        push cs
        pop es
        mov cx, [vcount]
        mov ax, cx
        mov cl, 8
        shl ax, cl                      ; words
        mov cx, ax
        mov si, bufa
        mov di, bufb
        repe cmpsw
        jne .differ
        mov ax, [vcount]
        add [vsec], ax
        jmp .loop
.done:  ret
.rerr:  mov dx, m_readimg
        jmp fail_name_close
.differ:
        mov dx, m_differ
        jmp fail_name_close

; ----------------------------------------------------------------------
; VFD EJECT d:

cmd_eject:
        call check_dos
        cmp word [argc], 2
        je .n2
        cmp word [argc], 3
        jne .ops
        mov si, [argv + 4]
        call opt_force
        je .n2
.ops:   mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n2:    mov si, [argv + 2]
        call parse_drive
        mov [drive], al
        call find_resident
        jc .notours
        mov [rseg], es
        mov al, [drive]
        call find_slot
        jc .notours
        mov [rslot], bx
        call guard
        call wfiles                     ; --rw: files open on it to write:
        rcl byte [stg + S.openwr], 1    ; only if the user says so (or
        call ask_change                 ; --force); said once it is out
        jnc .flush
        mov dx, m_wfiles2
        jmp fail
.flush: mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0           ; DOS's buffers may not be written:
        je .eject                       ; the image stays in the drive
        mov dx, m_crit
        jmp fail
.eject: mov es, [rseg]
        call release_leaks
        jnc .noold
        mov dx, m_oldopen
        jmp fail
.noold: mov bx, [rslot]                 ; written: its date and time now
        call res_stamp
        push ds                         ; its pending insertion, if any
        mov bl, [drive]
        mov ax, MPX_ID << 8 | 2
        int 2Fh
        pop ds
        mov es, [rseg]
        mov di, [rslot]
        cli
        mov byte [es:di + S.reason], 0
        mov byte [es:di + S.mounted], 0
        mov byte [es:di + S.changed], 1
        mov byte [es:di + S.wrote], 0
        inc word [es:di + S.gen]
        mov bx, 0FFFFh
        xchg bx, [es:di + S.imghandle]
        sti
        push bx
        call res_close                  ; the image is free again
        pop bx
        jnc .closed
        cli                             ; still open: it stays mounted
        mov [es:di + S.imghandle], bx
        mov byte [es:di + S.mounted], 1
        sti
        mov dx, m_noclose
        jmp fail_drive
.closed:
        mov al, [stg + S.openwr]        ; out: files were open, if so
        mov [es:di + S.openwr], al
        call wfiles_done
        mov al, [drive]
        call putdrive
        mov si, m_ejected
        call puts
        mov dx, m_critold
        cmp byte [criterr], 0
        jne fail
        mov al, 0
        jmp exit
.notours:
        mov dx, m_notours
        jmp fail

; release_leaks: close the handles the resident copy (ES) kept because
; DOS would not close them (leaks).  CF if one still will not.
release_leaks:
        push bx
        push si
        mov si, leaks
.l:     mov bx, [es:si]
        call res_close
        jc .r
        mov word [es:si], 0FFFFh
        inc si
        inc si
        cmp si, leaks + NLEAK * 2
        jb .l
        clc
.r:     pop si
        pop bx
        ret

; keep_res: close handle BX of the resident copy (ES); if DOS will not,
; keep it in a free entry of leaks (MOUNT empties the table first, and
; adds at most one).  CF if it was kept.
keep_res:
        push bx
        call res_close
        pop bx
        jnc .r
        push si
        mov si, leaks
.find:  cmp word [es:si], 0FFFFh
        je .keep
        inc si
        inc si
        cmp si, leaks + NLEAK * 2
        jb .find
        pop si
        stc
        ret
.keep:  mov [es:si], bx
        pop si
        stc
.r:     ret

; opt_force: ZF and force set if SI is --force (EJECT's and INSERT's
; option)
opt_force:
        mov di, s_force
        call streq
        jne .r
        mov byte [force], 1
.r:     ret

; ask_change: CF clear if the change may go on: no files open to write
; ([stg + S.openwr] 0, as wfiles found), --force, or the user's yes:
; "vfd: files are open for writing on A:. ..." and "Change the disk
; anyway (y/N)? ", the answer a line of standard input, yes only if it
; starts with Y or y (its end, or nothing, is no).  When the answer
; comes from a file, its line's end is said, as the console would have
; echoed it.  CF if no.
ask_change:
        test byte [stg + S.openwr], 1   ; (CF clear)
        jz .r
        cmp byte [force], 0
        jne .yes
        mov si, m_prefix
        call puts
        mov si, m_wfq1
        call puts
        mov al, [drive]
        call putdrive
        mov si, m_wfq2
        call puts
        mov byte [answer], 0
.read:  mov ah, 3Fh                     ; a byte at a time, to the line's
        xor bx, bx                      ; end (LF), the file's (0 bytes
        mov cx, 1                       ; read, or ^Z), or an error
        mov dx, abyte
        int 21h
        jc .got
        test ax, ax
        jz .got
        mov al, [abyte]
        cmp al, 1Ah
        je .got
        cmp al, 0Ah
        je .got
        cmp byte [answer], 0            ; the first that is not a blank
        jne .read
        cmp al, ' '
        je .read
        cmp al, 9
        je .read
        mov [answer], al
        jmp .read
.got:   mov ax, 4400h                   ; not the console: its line's end
        xor bx, bx
        int 21h
        jc .nl
        test dl, 80h
        jnz .judge
.nl:    mov si, m_nl
        call puts
.judge: mov al, [answer]
        and al, 0DFh
        cmp al, 'Y'
        je .yes
        stc
        ret
.yes:   clc
.r:     ret

; wfiles_done: "vfd: A: changed its disk with files open for writing on
; it" ([drive]), once the change is made, if wfiles found them
; ([stg + S.openwr]).  Registers but SI kept.
wfiles_done:
        test byte [stg + S.openwr], 1
        jz .r
        push ax
        mov si, m_prefix
        call puts
        mov al, [drive]
        call putdrive
        mov si, m_wfopen
        call puts
        pop ax
.r:     ret

; wfiles: CF if the resident copy's (rseg) slot rslot is a --rw drive
; with an image, and a file is open on it to write: as with a floppy,
; its writes would go to whatever disk is in the drive next, and DOS
; updates its directory entry at the close only if the entry there has
; its name (MS-DOS 4's DOS_CLOSE, MetaCompare).  ES = rseg after.
wfiles: mov es, [rseg]
        mov bx, [rslot]
        cmp byte [es:bx + S.rw], 0
        je .no
        cmp byte [es:bx + S.mounted], 0
        je .no
        lea ax, [bx + S.dpb]
        mov dx, es
        mov byte [fowr], 1
        call files_open
        mov byte [fowr], 0
        mov es, [rseg]
        ret
.no:    clc
        ret

; res_stamp: the resident copy's (ES) slot BX: if its image was
; written, its date and time now (stamp), from the resident PSP, whose
; handle it is.  If DOS will not set them, the command goes on (the
; image is written: only its date is old), and exit reports it
; (stamp_fail).  Registers but AX, CX, DX kept.
res_stamp:
        cmp byte [es:bx + S.mounted], 0
        je .r
        cmp byte [es:bx + S.wrote], 0
        je .r
        push bx
        mov bx, es
        mov ah, 50h
        int 21h
        pop bx
        push bx
        mov bx, [es:bx + S.imghandle]
        call stamp
        pushf
        push ax
        mov bx, cs
        mov ah, 50h
        int 21h
        pop ax
        popf
        pop bx
        jnc .r
        call stamp_fail
.r:     ret

; stamp_fail: DOS error AL setting the date and time of the image in the
; resident copy's (ES) slot BX, kept with its name for exit to report
; (the first, if there are two)
stamp_fail:
        cmp byte [stmperr], 0
        jne .r
        mov [stmperr], al
        push cx
        push si
        push di
        push ds
        push es
        lea si, [bx + S.imgpath]
        push es
        pop ds
        push cs
        pop es
        mov di, stmpname
        mov cx, 128
        rep movsb
        pop es
        pop ds
        pop di
        pop si
        pop cx
.r:     ret

; stamp_line: "vfd: could not set the date and time of 'NAME' (DOS
; error N)", for the image stamp_fail kept
stamp_line:
        mov si, m_prefix
        call puts
        mov si, m_nodate
        call puts
        mov si, m_q1
        call puts
        mov si, stmpname
        call puts
        mov si, m_doserr
        call puts
        mov al, [stmperr]
        xor ah, ah
        call putdec
        mov si, m_rparen
        jmp puts

; ----------------------------------------------------------------------
; VFD INSERT d: image -- what the chooser (M5) will do: the image goes
; in at the next safe point (int21), checked as MOUNT checks it but for
; the compare of every sector (a spot check of each extent instead), and
; DOS sees a changed disk at its next media check.  The safe point comes
; at this command's own next DOS call, so the result is reported.

cmd_insert:
        call check_dos
        cmp word [argc], 3
        je .n3
        cmp word [argc], 4
        jne .ops
        mov si, [argv + 6]
        call opt_force
        je .n3
.ops:   mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n3:    mov si, [argv + 2]
        call parse_drive
        mov [drive], al
        call find_resident
        jc .notours
        mov [rseg], es
        mov al, [drive]
        call find_slot
        jc .notours
        mov [rslot], bx
        mov si, [argv + 4]              ; the image's full name
        push cs
        pop es
        mov di, imgpath
        mov ah, 60h
        int 21h
        jnc .named
        mov dx, m_noopen
        jmp fail_name
.named: mov es, [rseg]                  ; --rw, files open on it to write:
        mov bx, [rslot]                 ; only if the user says so (or
        push word [es:bx + S.gen]       ; --force), for the image in it
        call wfiles                     ; now (its generation, read first)
        rcl byte [stg + S.openwr], 1
        pop dx
        mov ax, MPX_ID << 8 | 1
        test byte [stg + S.openwr], 1
        jz .req
        push dx
        call ask_change
        pop dx
        mov ax, MPX_ID << 8 | 5
        jnc .req
        mov dx, m_wfiles2
        jmp fail
.req:   mov si, imgpath
        mov bl, [drive]
        push ds
        int 2Fh
        pop ds
        test al, al
        jz .asked
        mov dx, m_insbusy               ; (3; a full name always fits)
        jmp fail
.asked: mov es, [rseg]
        mov byte [es:cliact], 0         ; the safe point: at the next call
        mov ah, 30h
        int 21h
        mov es, [rseg]
        mov byte [es:cliact], 1
        mov bx, [rslot]
        cmp byte [es:bx + S.pending], 0
        je .done
        mov al, [drive]                 ; DOS was busy: later
        call putdrive
        mov si, m_later
        call puts
        mov al, 0
        jmp exit
.done:  call get_slot
        call outdate_line               ; the old image's date not set
        mov al, [stg + S.reason]
        test al, al
        jnz .refused
        call mounted_line
        mov al, 0
        cmp byte [stg + S.stamperr], 0
        je .st
        mov al, 2
.st:    jmp exit
.refused:
        cmp al, E_CLEANUP               ; the drive kept its image
        jb .why
        cmp al, E_FLUSH
        ja .why
        call errmsg
        jmp fail
.why:   mov si, m_prefix                ; "vfd: MESSAGE 'NAME'", status 2
        call puts
        call reason_line
        mov al, 2
        jmp exit
.notours:
        mov dx, m_notours
        jmp fail

; outdate_line: "A: could not set the date and time of the image it last
; gave up (DOS error N)", if the last insertion into stg's drive took
; out an image whose date and time DOS would not set
outdate_line:
        cmp byte [stg + S.openwr], 0    ; "A: changed its disk with files
        je .date                        ; open for writing on it"
        mov al, [drive]
        call putdrive
        mov si, m_wfopen
        call puts
.date:  mov al, [stg + S.stamperr]
        test al, al
        jz .r
        mov al, [drive]
        call putdrive
        mov si, m_outdate
        call puts
        mov al, [stg + S.stamperr]
        xor ah, ah
        call putdec
        mov si, m_rparen
        jmp puts
.r:     ret

; reason_line: "MESSAGE 'NAME'" and the line's end, for the refused
; insertion in stg
reason_line:
        mov al, [stg + S.reason]
        call errmsg
        mov si, dx
        call puts
        mov si, m_q1
        call puts
        mov si, imgpath
        call puts
        mov si, m_q2
        jmp puts

; ----------------------------------------------------------------------
; VFD STATUS (also VFD alone): a line for each drive

; ----------------------------------------------------------------------
; VFD REFRESH: scan the mounted directory again, for the chooser

cmd_refresh:
        cmp word [argc], 1
        je .n1
        mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n1:    call find_resident
        jnc .inst
        mov dx, m_notinst1
        jmp fail
.inst:  mov [rseg], es
        mov bx, [es:catslot]
        test bx, bx
        jnz .cat
        mov dx, m_nocat
        jmp fail
.cat:   push bx
        push ds                         ; the directory's name, here
        push es
        pop ds
        push cs
        pop es
        mov si, catdir
        mov di, si
        mov cx, CATDIRSZ
        rep movsb
        pop ds
        call scan_dir                   ; on error the resident catalog
        jc fail_scan                    ; stays as it was
        mov byte [dirmode], 1
        mov es, [rseg]
        pop bx
        call cat_commit
        mov al, 0
        jmp exit

cmd_status:
        call find_resident
        jnc .inst
        mov si, m_notinst
        call puts
        mov al, 0
        jmp exit
.inst:  mov [rseg], es
        mov bx, slots
.slot:  mov es, [rseg]
        cmp byte [es:bx + S.order], 0
        je .next
        push bx
        call get_slot
        cmp byte [mounted], 0
        je .empty
        call mounted_line
        mov al, [stg + S.reason]        ; a disk change refused, the
        cmp al, E_CLEANUP               ; image kept: why
        jb .done
        cmp al, E_FLUSH
        ja .done
        call errmsg
        push dx
        mov al, [drive]
        call putdrive
        mov si, m_keptc
        call puts
        pop si
        call puts
        mov si, m_nl
        call puts
        jmp .done
.empty: mov al, [drive]
        call putdrive
        mov si, m_empty
        cmp byte [stg + S.reason], 0
        jne .refused
        call puts
        jmp .done
.refused:                               ; "A: is empty: MESSAGE 'NAME'"
        mov si, m_emptyc
        call puts
        call reason_line
.done:  call outdate_line
        mov es, [rseg]                  ; "A: takes 'NAME' next"
        pop bx
        push bx
        cmp byte [es:bx + S.pending], 0
        je .nopend
        mov al, [drive]
        call putdrive
        mov si, m_takes
        call puts
        push ds
        mov ds, [rseg]
        mov si, ppath
        call puts
        pop ds
        mov si, m_q2
        call puts
.nopend:
        pop bx
.next:  add bx, S_size
        cmp bx, slots + NSLOT * S_size
        jb .slot
        mov es, [rseg]                  ; handles DOS would not close
        mov bx, leaks
.leak:  cmp word [es:bx], 0FFFFh
        jne .held
        inc bx
        inc bx
        cmp bx, leaks + NLEAK * 2
        jb .leak
        jmp .end
.held:  mov si, m_leaks
        call puts
.end:   mov es, [rseg]                  ; the catalog
        cmp word [es:catslot], 0
        je .nocat
        call cat_line
.nocat: mov al, 0
        jmp exit

; ----------------------------------------------------------------------
; VFD UNLOAD: detach every drive, put back what attaching changed, and
; free the resident copy.  Everything that can be is checked first, and
; refuses with nothing changed: INT 2Fh must still be VFD's; for each
; drive, in the reverse of the order attached, its CDS entry and the
; chain link must still point at VFD's DPB and NUMIO be what VFD left;
; no file may be open on it, and it may not be the current drive; and
; VFD's memory block must be intact and its own.  Then DOS's buffers
; are flushed and invalidated (INT 21h AH=0Dh: "flush and invalidate
; all buffers", MS-DOS 4.00's $DISK_RESET), so that none holds a sector
; of a VFD drive under a letter that is about to be another drive.
; Each drive is ejected and its image closed: if DOS fails a close, the
; image goes back in, still open, and UNLOAD stops there, VFD installed
; and DOS's tables untouched, to be run again (drives ejected before it
; stay empty).  Then the chain, the CDS entries and NUMIO are put back,
; a replaced DPB marked never accessed, so that DOS checks that drive's
; media again before using it; INT 2Fh is put back and the memory
; freed.  A critical error ignored while closing, or a free DOS fails,
; can't be undone by then: they are reported, status 2, after "VFD
; unloaded".

cmd_unload:
        call check_dos
        cmp word [argc], 1
        je .n1
        mov si, [argv]
        mov dx, m_operands
        jmp usage_error
.n1:    call find_resident
        jnc .inst
        mov dx, m_notinst1
        jmp fail
.inst:  mov [rseg], es
        call guard
        mov si, hooks                   ; INT 2Fh, 21h, 13h: still VFD's
.hook:  lodsw
        test ax, ax
        jz .ours
        int 21h                         ; AX=35xxh: get the vector
        lodsw
        cmp bx, ax
        jne .hooked
        lodsw
        mov ax, es
        cmp ax, [rseg]
        je .hook
        dec si
        dec si
.hooked:
        lodsw                           ; its number, for the message
        mov [m_hooknum], ax
        mov dx, m_hooked
        jmp fail
.ours:  mov ah, 19h
        int 21h
        mov [curdrv], al
        mov ah, 52h
        int 21h
        mov [lol], bx
        mov [lol + 2], es
        mov al, [es:bx + 20h]
        mov [numio], al

        mov byte [ord], NSLOT           ; check, latest attached first
.check: mov al, [ord]
        test al, al
        jz .flush
        mov es, [rseg]
        call slot_by_order
        jc .cnext
        call get_slot
        mov al, [drive]
        cmp al, [curdrv]
        jne .notcur
        mov dx, m_curdrv
        jmp fail_drive
.notcur:
        call cds_of
        mov ax, [es:di + 43h]
        and ax, 0F000h
        cmp ax, 4000h
        jne .changed
        mov ax, [rslot]
        add ax, S.dpb
        mov dx, [rseg]
        cmp [es:di + 45h], ax
        jne .changed
        cmp [es:di + 47h], dx
        jne .changed
        les di, [oldlink]
        cmp [es:di], ax
        jne .changed
        cmp [es:di + 2], dx
        jne .changed
        mov cl, [numio]
        cmp cl, [setnumio]
        jne .changed
        mov cl, [oldnumio]
        mov [numio], cl
        call files_open
        jnc .cnext
        mov dx, m_filesopen
        jmp fail_drive
.changed:
        mov dx, m_changed
        jmp fail_drive
.cnext: dec byte [ord]
        jmp .check

.flush: mov ax, [rseg]                  ; its memory block: AH=49h frees
        dec ax                          ; it at the end, when nothing can
        mov es, ax                      ; be undone
        mov al, [es:0]
        cmp al, 'M'
        je .mcb
        cmp al, 'Z'
        jne .badmcb
.mcb:   mov ax, [rseg]
        cmp [es:1], ax                  ; its own
        je .reset
.badmcb:
        mov dx, m_badmcb
        jmp fail
.reset: mov ah, 0Dh
        int 21h
        cmp byte [criterr], 0
        je .drop
        mov dx, m_crit
        jmp fail
.drop:  mov bx, slots                   ; eject each, and close its image:
.dslot: mov es, [rseg]                  ; if one will not close, it stays
        cmp byte [es:bx + S.order], 0   ; in, and UNLOAD stops (any drive
        je .dnext                       ; before it stays empty)
        call release_leaks              ; images VFD is done with first
        mov al, [es:bx + S.drive]
        mov [drive], al
        mov dx, m_oldopen
        jc .nogo1
        push bx
        push ds                         ; its pending insertion, if any
        mov bl, al
        mov ax, MPX_ID << 8 | 2
        int 2Fh
        pop ds
        pop bx
        mov es, [rseg]
        call res_stamp                  ; written: its date and time now
        push bx
        cli
        mov byte [es:bx + S.mounted], 0
        mov byte [es:bx + S.changed], 1
        mov ax, 0FFFFh
        xchg ax, [es:bx + S.imghandle]
        sti
        mov di, ax                      ; the handle
        mov bx, ax
        call res_close
        pop bx
        jnc .dnext
        cli                             ; still open: it stays in
        mov [es:bx + S.imghandle], di
        mov byte [es:bx + S.mounted], 1
        sti
        mov dx, m_noclose
.nogo:  jmp fail_drive
.nogo1: jmp fail
.dnext: add bx, S_size
        cmp bx, slots + NSLOT * S_size
        jb .dslot

        mov byte [ord], NSLOT           ; put back, latest attached first
.rest:  mov al, [ord]
        test al, al
        jz .unhook
        mov es, [rseg]
        call slot_by_order
        jc .rnext
        call get_slot                   ; now: a later one changed its link
        cli
        mov si, [drvoff]
        add si, 6                       ; dpb_next_dpb
        mov ax, [dpb + si]              ; what follows ours
        mov dx, [dpb + si + 2]
        mov cx, [olddpb]
        or cx, [olddpb + 2]
        jz .link                        ; ours was added: unlink it
        les bx, [olddpb]                ; ours replaced one: it is back
        mov [es:bx + si], ax
        mov [es:bx + si + 2], dx
        mov di, [drvoff]
        mov byte [es:bx + di + 5], 0FFh ; dpb_first_access
        mov ax, bx
        mov dx, es
.link:  les di, [oldlink]
        mov [es:di], ax
        mov [es:di + 2], dx
        mov al, [drive]
        call cds_of
        mov si, oldcds
        mov cx, [cdssize]
        rep movsb
        les bx, [lol]
        mov al, [oldnumio]
        mov [es:bx + 20h], al
        mov es, [rseg]
        mov bx, [rslot]
        mov byte [es:bx + S.order], 0
        sti
.rnext: dec byte [ord]
        jmp .rest

.unhook:
        mov es, [rseg]
        push ds
        lds dx, [es:old21]
        mov ax, 2521h
        int 21h
        pop ds
        push ds
        lds dx, [es:old13]
        mov ax, 2513h
        int 21h
        pop ds
        push ds
        lds dx, [es:old2f]
        mov ax, 252Fh
        int 21h
        pop ds
        push ds
        lds dx, [es:old16]
        mov ax, 2516h
        int 21h
        pop ds
        push ds
        lds dx, [es:old9]
        mov ax, 2509h
        int 21h
        pop ds
        push ds
        lds dx, [es:old15]
        mov ax, 2515h
        int 21h
        pop ds
        mov es, [rseg]                  ; its PSP and memory
        mov ah, 49h
        int 21h
        sbb al, al                      ; FFh: not freed
        push ax
        mov si, m_unloaded
        call puts
        pop ax
        mov [ord], al
        cmp byte [criterr], 0           ; DOS's drives are back either way,
        je .freed                       ; so these are reported, as
        mov si, m_prefix                ; failures, after the fact
        call puts
        mov si, m_critclose
        call puts
        mov si, m_nl
        call puts
.freed: mov dx, m_nofree
        cmp byte [ord], 0
        jne .nofree
        mov al, [criterr]
        add al, al                      ; status 2 after a disk error
        jmp exit
.nofree:
        jmp fail

; slot_by_order: the slot of resident copy ES attached AL-th: CF clear
; and BX = it, or CF
slot_by_order:
        mov bx, slots
        mov cx, NSLOT
.l:     cmp [es:bx + S.order], al
        je .f
        add bx, S_size
        loop .l
        stc
        ret
.f:     clc
        ret

; get_slot: copy slot BX of the resident copy (rseg) into stg; rslot = BX
get_slot:
        mov [rslot], bx
        push ds
        push es
        mov si, bx
        push cs
        pop es
        mov di, stg
        mov ds, [cs:rseg]
        mov cx, S_size
        rep movsb
        pop es
        pop ds
        ret

; cds_of: AL = drive -> ES:DI = its CDS entry
cds_of: les di, [lol]
        les di, [es:di + 16h]
        xor ah, ah
        mul word [cdssize]
        add di, ax
        ret

; fail_drive: "vfd: MESSAGE X:", status 2 (X: = drive)
fail_drive:
        mov si, m_prefix
        call puts
        mov si, dx
        call puts
        mov al, ' '
        mov [drvbuf], al
        mov byte [drvbuf + 1], 0
        mov si, drvbuf
        call puts
        mov al, [drive]
        call putdrive
        mov si, m_nl
        call puts
        mov al, 2
        jmp exit

; ----------------------------------------------------------------------
; helpers

; parse_args: the command tail as argc / argv[], upper case
parse_args:
        mov si, 81h
        mov cl, [80h]
        xor ch, ch
        mov di, argbuf
        mov word [argc], 0
        xor bx, bx                      ; 1 while in a word
.ch:    jcxz .end
        lodsb
        dec cx
        cmp al, 0Dh
        je .end
        cmp al, ' '
        je .sep
        cmp al, 9
        je .sep
        cmp al, 'a'
        jb .keep
        cmp al, 'z'
        ja .keep
        sub al, 20h
.keep:  test bx, bx
        jnz .store
        mov dx, [argc]
        cmp dx, 5
        jae .store                      ; extra words join the last
        shl dx, 1
        mov bx, dx
        mov [argv + bx], di
        inc word [argc]
        mov bx, 1
.store: stosb
        jmp .ch
.sep:   test bx, bx
        jz .ch
        xor al, al
        stosb
        xor bx, bx
        jmp .ch
.end:   xor al, al
        stosb
        ret

; streq: ZF if the strings at SI and DI are equal
streq:  push si
        push di
.l:     mov al, [si]
        cmp al, [di]
        jne .r
        inc si
        inc di
        test al, al
        jnz .l
.r:     pop di
        pop si
        ret

; puts: write the string at SI to standard output
puts:   push ax
        push bx
        push cx
        push dx
        mov dx, si
.len:   lodsb
        test al, al
        jnz .len
        mov cx, si
        sub cx, dx
        dec cx
        mov bx, 1
        mov ah, 40h
        int 21h
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; putdec: AX in decimal
putdec: push bx
        push cx
        push dx
        push si
        mov si, numbuf + 6
        mov byte [si], 0
        mov bx, 10
.d:     xor dx, dx
        div bx
        add dl, '0'
        dec si
        mov [si], dl
        test ax, ax
        jnz .d
        call puts
        pop si
        pop dx
        pop cx
        pop bx
        ret

; putdrive: AL = drive index, as "A:"
putdrive:
        add al, 'A'
        mov [drvbuf], al
        mov byte [drvbuf + 1], ':'
        mov byte [drvbuf + 2], 0
        mov si, drvbuf
        jmp puts

; ----------------------------------------------------------------------
; data

; standard BPBs: bytes/sector, sectors/cluster, reserved, FATs, root
; entries, total sectors, media, FAT sectors, sectors/track, heads,
; hidden (dword), big total (dword)

s_help:    db '--HELP', 0
s_h:       db '-H', 0
s_q:       db '-?', 0
s_sq:      db '/?', 0
s_version: db '--VERSION', 0
s_mount:   db 'MOUNT', 0
s_eject:   db 'EJECT', 0
s_statusw: db 'STATUS', 0
s_unload:  db 'UNLOAD', 0
s_insert:  db 'INSERT', 0
s_refresh: db 'REFRESH', 0
s_hotkey:  db 'HOTKEY', 0
s_replace: db '--REPLACE', 0
s_rw:      db '--RW', 0
s_force:   db '--FORCE', 0

m_usage:
        db 'Usage: VFD MOUNT d: image|directory [--replace] [--rw] [--force]', 13, 10
        db '       VFD INSERT d: image [--force]', 13, 10
        db '       VFD EJECT d: [--force]', 13, 10
        db '       VFD REFRESH', 13, 10
        db '       VFD HOTKEY [combination]', 13, 10
        db '       VFD STATUS', 13, 10
        db '       VFD UNLOAD', 13, 10
        db 'Put a raw floppy image file in virtual drive d:, read-only', 13, 10
        db 'unless --rw; two drives at most.  SHARE must be loaded: the', 13, 10
        db 'image stays open, and protected, until it is ejected or', 13, 10
        db 'replaced.', 13, 10
        db 'INSERT changes the image as a disk change: at the next safe', 13, 10
        db 'point, checked then, and seen by DOS as a changed disk.', 13, 10
        db 'MOUNT of a directory puts in its first image, and lists them', 13, 10
        db 'all (160K to 2.88M, by name) for the chooser, which Ctrl+Alt+F12', 13, 10
        db '(Ctrl+Alt+F10 without F12) opens in any text-mode program:', 13, 10
        db 'arrows, PgUp, PgDn, Home, End; Enter changes the disk, Esc', 13, 10
        db 'does not.  REFRESH lists the directory again.  HOTKEY says', 13, 10
        db 'the hotkey, or makes it another: Ctrl, Alt, Shift (Ctrl or', 13, 10
        db 'Alt at least) and one of F1-F12, A-Z, 0-9, joined by +, such', 13, 10
        db 'as Ctrl+Shift+F5.', 13, 10
        db 13, 10
        db '      --replace  let d: be a real floppy drive, until UNLOAD', 13, 10
        db '      --rw       writable: every image put in d: is written in', 13, 10
        db '                 place (use working copies of valuable ones)', 13, 10
        db '      --force    change a --rw disk with files open for writing', 13, 10
        db '                 on it without asking (MOUNT, INSERT and EJECT', 13, 10
        db '                 ask, as the chooser does)', 13, 10
        db '  -h, --help     display this help and exit', 13, 10
        db '      --version  output version information and exit', 13, 10, 0
m_chooses: db " chooses from '", 0
m_q3:      db "': ", 0
m_images:  db ' images', 0
m_image:   db ' image', 0
m_more1:   db ' (', 0
m_more2:   db ' more not listed)', 0
m_comma2:  db ', ', 0
m_ctrl:    db 'Ctrl+', 0
m_alt:     db 'Alt+', 0
m_shift:   db 'Shift+', 0
m_hotis:   db 'hotkey ', 0
m_nof12:   db 'the BIOS reports no enhanced keyboard, but many send F11 and F12 anyway:', 13, 10
           db '     if this hotkey does nothing, choose one without them (Ctrl+Alt+F10)', 13, 10, 0
m_hkbad:   db 'not a hotkey (Ctrl, Alt, Shift and one of F1-F12, A-Z, 0-9, joined by +):', 0
m_hkmod:   db 'a hotkey needs Ctrl or Alt, or it would take ordinary typing:', 0
s_ctrlw:   db 'CTRL', 0
s_altw:    db 'ALT', 0
s_shiftw:  db 'SHIFT', 0
; the keys a hotkey may use: scan code, name (4 bytes, 0-padded)
keytab: db 3Bh, 'F1',0,0, 3Ch, 'F2',0,0, 3Dh, 'F3',0,0, 3Eh, 'F4',0,0
        db 3Fh, 'F5',0,0, 40h, 'F6',0,0, 41h, 'F7',0,0, 42h, 'F8',0,0
        db 43h, 'F9',0,0, 44h, 'F10',0, 57h, 'F11',0, 58h, 'F12',0
        db 1Eh, 'A',0,0,0, 30h, 'B',0,0,0, 2Eh, 'C',0,0,0, 20h, 'D',0,0,0
        db 12h, 'E',0,0,0, 21h, 'F',0,0,0, 22h, 'G',0,0,0, 23h, 'H',0,0,0
        db 17h, 'I',0,0,0, 24h, 'J',0,0,0, 25h, 'K',0,0,0, 26h, 'L',0,0,0
        db 32h, 'M',0,0,0, 31h, 'N',0,0,0, 18h, 'O',0,0,0, 19h, 'P',0,0,0
        db 10h, 'Q',0,0,0, 13h, 'R',0,0,0, 1Fh, 'S',0,0,0, 14h, 'T',0,0,0
        db 16h, 'U',0,0,0, 2Fh, 'V',0,0,0, 11h, 'W',0,0,0, 2Dh, 'X',0,0,0
        db 15h, 'Y',0,0,0, 2Ch, 'Z',0,0,0
        db 0Bh, '0',0,0,0, 02h, '1',0,0,0, 03h, '2',0,0,0, 04h, '3',0,0,0
        db 05h, '4',0,0,0, 06h, '5',0,0,0, 07h, '6',0,0,0, 08h, '7',0,0,0
        db 09h, '8',0,0,0, 0Ah, '9',0,0,0
        db 0
m_hotnone: db ', no hotkey (the keyboard BIOS offers no safe way to take it)', 13, 10, 0
m_cantlist: db 'cannot list the directory', 0
m_doserr: db "' (DOS error ", 0
m_rparen: db ')', 13, 10, 0
m_noimages: db 'no floppy images (160K to 2.88M) in', 0
m_dirlong: db 'the directory', 39, 's name is too long', 0
m_nocat:   db 'no directory is mounted', 0
fmtsizes:  dw 8000h, 2, 0D000h, 2, 0, 5, 0A000h, 5
           dw 4000h, 0Bh, 0C000h, 12h, 8000h, 16h, 0, 2Dh
m_version: db 'vfd (vfd16) ', VERSION, 13, 10, 0
m_prefix:  db 'vfd: ', 0
m_q1:      db " '", 0
m_q2:      db "'", 13, 10, 0
m_nl:      db 13, 10, 0
m_try:     db "Try 'vfd --help' for more information.", 13, 10, 0
m_badcmd:  db 'unrecognized command', 0
m_operands: db 'wrong number of operands for', 0
m_baddrive: db 'not a drive', 0
m_olddos:  db 'needs DOS 3.10 or later', 0
m_noopen:  db 'cannot open', 0
m_nosft:   db 'cannot find the open file in DOS', 0
m_notlocal: db 'the image must be on a local disk', 0
m_selfhost: db 'the image cannot be on the drive it is put in', 0
m_onvfd:   db 'the image cannot be on a VFD drive', 0
m_secsize: db 'the image must be on a disk of 512-byte sectors', 0
m_badsize: db 'not a floppy image of a standard size', 0
m_badbpb:  db 'its boot sector', 39, 's BPB is damaged or does not match its size', 0
m_nobpb:   db 'no BPB in its boot sector, and not a DOS 1 disk', 0
m_fragmented: db 'too fragmented (more than 64 pieces); copy it to defragment', 0
m_badchain: db 'its clusters in the FAT do not match its size', 0
m_fatcopies: db 'the copies of the FAT disagree on the disk holding', 0
m_readfat: db 'cannot read the FAT of the disk holding', 0
m_readimg: db 'cannot read', 0
m_differ:  db 'reading its sectors directly does not give the file', 0
m_critins: db 'a disk error while it was checked', 0
m_cleanup: db 'DOS would still not close an image VFD is done with', 0
m_wfiles2: db 'files are open for writing on the drive', 0
m_wfq1:    db 'files are open for writing on ', 0
m_wfq2:    db '.  A program writing through them after', 13, 10
           db 'the change writes to the next disk, which can damage its image.', 13, 10
           db 'Change the disk anyway (y/N)? ', 0
m_flush:   db "DOS's buffers could not be written to the disk in the drive", 0
m_rwdos:   db 'read-write mounts need a DOS version VFD has been tested on (4.00)', 0
m_rwdrv:   db "read-write mounts need the host drive on IO.SYS's own driver", 0
m_norw:    db 'cannot open the image to write (read-only, or open elsewhere)', 0
m_xlink:   db 'another file or directory on its disk shares its clusters (cross-linked: run CHKDSK)', 0
m_volchk:  db 'cannot check that no other file shares its clusters: the directories of its disk are damaged or nested too deep', 0
m_keptc:   db ' kept its disk: ', 0
m_nodate:  db 'could not set the date and time of', 0
m_wfopen:  db ' changed its disk with files open for writing on it', 13, 10, 0
m_outdate: db ' could not set the date and time of the image it last gave up (DOS error ', 0
errmsgs:   dw m_nosft, m_notlocal, m_selfhost, m_onvfd, m_secsize
           dw m_noshare, m_noprobe, m_noopen
           dw m_badsize, m_badbpb, m_nobpb, m_fragmented, m_badchain
           dw m_fatcopies, m_readfat, m_readimg, m_differ, m_critins
           dw m_cleanup, m_wfiles2, m_flush, m_rwdos, m_rwdrv, m_norw
           dw m_xlink, m_volchk
m_twodrives: db 'VFD serves two drives at most', 0
m_badopt:  db 'unrecognized option', 0
m_filesopen: db 'files are open on', 0
m_filesopen2: db 'files are open on the drive', 0
m_curdrv:  db 'the current drive is', 0
m_changed: db 'DOS', 39, 's drives were changed after VFD attached', 0
m_hooked:  db 'another program hooked INT '
m_hooknum: db '2Fh after VFD: unload it first', 0
hooks:     dw 352Fh, int2f, '2F', 3521h, int21, '21', 3513h, int13, '13'
           dw 3509h, int9, '09', 3516h, int16, '16', 3515h, int15, '15', 0
m_notinst1: db 'VFD is not installed', 0
m_unloaded: db 'VFD unloaded', 13, 10, 0
m_nofree:  db 'but DOS did not free its memory: it is lost until DOS restarts', 0
m_critclose: db 'but a disk error was ignored closing an image', 0
m_badmcb:  db 'VFD', 39, 's memory block is damaged: nothing was changed', 0
m_noshare: db 'file sharing is not enforced: load SHARE first', 0
m_noprobe: db 'cannot check that file sharing is enforced', 0
m_crit:    db 'a disk error was ignored; nothing was changed', 0
m_critold: db 'a disk error was ignored releasing the old image', 0
m_closeold: db 'the old image could not be closed yet: EJECT, MOUNT or UNLOAD will try again', 0
m_noclose: db 'cannot close the image, so it stays in', 0
m_lastdrive: db 'drive letter beyond LASTDRIVE', 0
m_nochain: db 'cannot find the end of DOS', 39, 's chain of drives', 0
m_inuse:   db 'drive is in use by DOS (only a floppy drive can be replaced, with --replace)', 0
m_notours: db 'not a VFD drive', 0
m_notinst: db 'VFD is not installed', 13, 10, 0
m_empty:   db ' is empty', 13, 10, 0
m_emptyc:  db ' is empty: ', 0
m_takes:   db " takes '", 0
m_leaks:   db 'VFD still holds an image DOS would not close (EJECT, MOUNT and UNLOAD try again)', 13, 10, 0
m_insbusy: db 'another drive', 39, 's disk change is going on: try again', 0
m_later:   db ' takes the image at the next safe point (DOS is busy)', 13, 10, 0
m_oldopen: db 'DOS will not close an image VFD is done with', 0
m_ejected: db ' ejected', 13, 10, 0
m_is:      db ' is ', 0
m_comma:   db ', ', 0
m_secsin:  db ' sectors in ', 0
m_extson:  db ' extents on ', 0
m_ro:      db ', read-only', 13, 10, 0
m_rw:      db ', read-write', 13, 10, 0
m_rwbad:   db ", read-write, writes refused: the host drive is no longer on IO.SYS's own driver", 13, 10, 0
m_resident: db 'VFD installed, resident ', 0
m_bytes:   db ' bytes', 13, 10, 0

        section .bss
bss_start:
dirmode:  resb 1                ; 1: MOUNT of a directory (its catalog)
nbuf:     resb 12               ; an image's catalog entry
dta:      resb 43               ; FindFirst's
dosmaj:   resb 1
criterr:  resb 1
dosmin:   resb 1
cdssize:  resw 1
drvoff:   resw 1
argc:     resw 1
argv:     resw 5
cds:      resd 1
cdsdpb:   resd 1
lol:      resd 1
isreplace: resb 1
replace:  resb 1
force:    resb 1                  ; --force: a change with files open to
                                  ; write goes on without asking
answer:   resb 1                  ; ask_change: the answer's first letter
abyte:    resb 1                  ; and a byte of it
rseg:     resw 1
gr_rseg:  resw 1                  ; give_res's
gr_h:     resw 1
gr_jft:   resd 1
actseg:   resw 1                  ; the resident copy whose cliact is set
rslot:    resw 1
stmperr:  resb 1                  ; stamp_fail's DOS error (0: none)
stmpname: resb 128                ; and the image's name
curdrv:   resb 1
numio:    resb 1
ord:      resb 1
          resb 1
vsec:     resw 1
vcount:   resw 1
numbuf:   resb 8
drvbuf:   resb 3
argbuf:   resb 130
bufa:     resb 4096
bufb:     resb 4096
bss_end:
