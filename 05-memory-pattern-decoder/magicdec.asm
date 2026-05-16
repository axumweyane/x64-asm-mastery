; magicdec.asm — sniff a file's magic bytes and name the format.
;
; Build:   nasm -f elf64 -g -F dwarf magicdec.asm -o magicdec.o
;          ld -no-pie magicdec.o -o magicdec
; Run:     ./magicdec /bin/ls /etc/hosts boot.bin some.zip some.png
;
; Walks each argv path, opens the file with sys_open, reads the first 16
; bytes, and identifies the format. Currently recognizes:
;   * ELF     7F 45 4C 46
;   * PE/MZ   4D 5A
;   * ZIP     50 4B 03 04 (also 05 06 for empty / 07 08 for spanned)
;   * PNG     89 50 4E 47 0D 0A 1A 0A
;
; Plus a few bonus recognizers (BMP, GIF87a/89a, JPEG, gzip, xz, 7z,
; bzip2, WebAssembly, Mach-O thin/fat) so the basic project is
; actually useful as a quick `file(1)`-lite.
;
; What this teaches:
;   * open(2) / read(2) / close(2) via SYSCALL.
;   * Walking argv from the raw stack.
;   * Comparing fixed-size byte patterns with `cmp dword [buf], <imm32>`
;     (and `cmp word`, `cmp qword`) — branchless byte matching.

bits 64
default rel

%define SYS_READ   0
%define SYS_WRITE  1
%define SYS_OPEN   2
%define SYS_CLOSE  3
%define SYS_EXIT   60
%define O_RDONLY   0
%define STDOUT     1
%define STDERR     2
%define BUFSZ      16

section .bss
align 8
buf:    resb 64
nread:  resq 1

section .rodata
; --- formatting strings -----------------------------------------------
prefix_colon:   db ":  ", 0
nl:             db 10, 0
empty_str:      db "(empty file)", 10, 0
unknown_str:    db "unknown / data", 10, 0
err_open:       db "  <open failed>", 10, 0

; --- format labels ----------------------------------------------------
fmt_elf:   db "ELF", 10, 0
fmt_mz:    db "PE/MZ (DOS executable; may be Windows PE)", 10, 0
fmt_zip:   db "ZIP archive", 10, 0
fmt_png:   db "PNG image", 10, 0
fmt_bmp:   db "BMP image", 10, 0
fmt_gif87: db "GIF image (87a)", 10, 0
fmt_gif89: db "GIF image (89a)", 10, 0
fmt_jpg:   db "JPEG image", 10, 0
fmt_gz:    db "gzip compressed", 10, 0
fmt_xz:    db "xz compressed", 10, 0
fmt_7z:    db "7-Zip archive", 10, 0
fmt_bz:    db "bzip2 compressed", 10, 0
fmt_wasm:  db "WebAssembly module", 10, 0
fmt_macho32: db "Mach-O (32-bit)", 10, 0
fmt_macho64: db "Mach-O (64-bit)", 10, 0
fmt_machofat: db "Mach-O universal binary", 10, 0
fmt_pdf:   db "PDF document", 10, 0
fmt_text:  db "ASCII text (first 16 bytes printable)", 10, 0

usage_msg: db "usage: magicdec <file> [file ...]", 10, 0

section .text
global _start

_start:
    pop     r12                      ; r12 = argc
    pop     rax                      ; argv[0] discard
    cmp     r12, 2
    jl      .usage

    dec     r12                      ; r12 = remaining files to process
.next_file:
    test    r12, r12
    jz      .done
    pop     r13                      ; r13 = argv[i]
    call    process_file
    dec     r12
    jmp     .next_file
.done:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall
.usage:
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall

; ---- process_file -----------------------------------------------------
; In: r13 = pointer to NUL-terminated filename.
; Side effects: prints "<filename>:  <format>\n" or an error line.
process_file:
    push    rbx

    ; Print the filename + ":  "
    mov     rdi, r13
    call    print_cstr
    lea     rdi, [prefix_colon]
    call    print_cstr

    ; open(path, O_RDONLY, 0)
    mov     eax, SYS_OPEN
    mov     rdi, r13
    mov     esi, O_RDONLY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .open_failed
    mov     ebx, eax                 ; ebx = fd

    ; read(fd, buf, BUFSZ)
    mov     eax, SYS_READ
    mov     edi, ebx
    lea     rsi, [buf]
    mov     edx, BUFSZ
    syscall
    cmp     rax, 0
    jl      .read_failed
    je      .empty
    mov     [nread], rax

    ; close(fd)
    push    rax
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
    pop     rax

    call    classify
    jmp     .end

.open_failed:
.read_failed:
    lea     rdi, [err_open]
    call    print_cstr
    jmp     .end

.empty:
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
    lea     rdi, [empty_str]
    call    print_cstr

.end:
    pop     rbx
    ret

; ---- classify ---------------------------------------------------------
; Reads the buf + [nread] bytes available and prints the label.
classify:
    mov     r8, [nread]
    lea     r9, [buf]

    ; Need at least 4 bytes for most magic checks
    cmp     r8, 2
    jb      .check_text_only

    ; ---- ELF: 7F 45 4C 46 ---------------------------------------
    cmp     r8, 4
    jb      .skip_elf
    mov     eax, [r9]
    cmp     eax, 0x464C457F          ; "\x7FELF" little-endian
    jne     .skip_elf
    lea     rdi, [fmt_elf]
    jmp     .out
.skip_elf:

    ; ---- PNG: 89 50 4E 47 0D 0A 1A 0A ---------------------------
    cmp     r8, 8
    jb      .skip_png
    mov     rax, [r9]
    mov     rcx, 0x0A1A0A0D474E5089   ; PNG signature, little-endian
    cmp     rax, rcx
    jne     .skip_png
    lea     rdi, [fmt_png]
    jmp     .out
.skip_png:

    ; ---- ZIP: 50 4B [03 04 / 05 06 / 07 08] ---------------------
    cmp     r8, 4
    jb      .skip_zip
    mov     eax, [r9]
    cmp     eax, 0x04034B50          ; PK\x03\x04
    je      .is_zip
    cmp     eax, 0x06054B50          ; empty zip
    je      .is_zip
    cmp     eax, 0x08074B50          ; spanned zip
    je      .is_zip
    jmp     .skip_zip
.is_zip:
    lea     rdi, [fmt_zip]
    jmp     .out
.skip_zip:

    ; ---- BMP: 'BM' ----------------------------------------------
    mov     ax, [r9]
    cmp     ax, 0x4D42               ; 'B' 'M'
    jne     .skip_bmp
    lea     rdi, [fmt_bmp]
    jmp     .out
.skip_bmp:

    ; ---- GIF: "GIF87a" / "GIF89a" -------------------------------
    cmp     r8, 6
    jb      .skip_gif
    mov     eax, [r9]
    cmp     eax, 0x38464947          ; "GIF8" little-endian
    jne     .skip_gif
    mov     al, [r9 + 4]
    cmp     al, '7'
    je      .is_gif87
    cmp     al, '9'
    je      .is_gif89
    jmp     .skip_gif
.is_gif87:
    lea     rdi, [fmt_gif87]
    jmp     .out
.is_gif89:
    lea     rdi, [fmt_gif89]
    jmp     .out
.skip_gif:

    ; ---- JPEG: FF D8 FF ----------------------------------------
    cmp     r8, 3
    jb      .skip_jpg
    cmp     byte [r9],     0xFF
    jne     .skip_jpg
    cmp     byte [r9 + 1], 0xD8
    jne     .skip_jpg
    cmp     byte [r9 + 2], 0xFF
    jne     .skip_jpg
    lea     rdi, [fmt_jpg]
    jmp     .out
.skip_jpg:

    ; ---- gzip: 1F 8B -------------------------------------------
    mov     ax, [r9]
    cmp     ax, 0x8B1F
    jne     .skip_gz
    lea     rdi, [fmt_gz]
    jmp     .out
.skip_gz:

    ; ---- xz: FD 37 7A 58 5A 00 ---------------------------------
    cmp     r8, 6
    jb      .skip_xz
    mov     eax, [r9]
    cmp     eax, 0x587A37FD
    jne     .skip_xz
    mov     ax, [r9 + 4]
    cmp     ax, 0x005A
    jne     .skip_xz
    lea     rdi, [fmt_xz]
    jmp     .out
.skip_xz:

    ; ---- 7z: 37 7A BC AF 27 1C ---------------------------------
    cmp     r8, 6
    jb      .skip_7z
    mov     eax, [r9]
    cmp     eax, 0xAFBC7A37
    jne     .skip_7z
    mov     ax, [r9 + 4]
    cmp     ax, 0x1C27
    jne     .skip_7z
    lea     rdi, [fmt_7z]
    jmp     .out
.skip_7z:

    ; ---- bzip2: 42 5A 68 ---------------------------------------
    cmp     r8, 3
    jb      .skip_bz
    cmp     byte [r9],     'B'
    jne     .skip_bz
    cmp     byte [r9 + 1], 'Z'
    jne     .skip_bz
    cmp     byte [r9 + 2], 'h'
    jne     .skip_bz
    lea     rdi, [fmt_bz]
    jmp     .out
.skip_bz:

    ; ---- WebAssembly: 00 61 73 6D ------------------------------
    cmp     r8, 4
    jb      .skip_wasm
    mov     eax, [r9]
    cmp     eax, 0x6D736100
    jne     .skip_wasm
    lea     rdi, [fmt_wasm]
    jmp     .out
.skip_wasm:

    ; ---- PDF: "%PDF-"   (bytes 25 50 44 46 2D) -----------------
    ; bytes in memory:    25  50  44  46
    ; little-endian dword: 0x46 44 50 25
    cmp     r8, 5
    jb      .skip_pdf
    mov     eax, [r9]
    cmp     eax, 0x46445025
    jne     .skip_pdf
    mov     al, [r9 + 4]
    cmp     al, '-'
    jne     .skip_pdf
    lea     rdi, [fmt_pdf]
    jmp     .out
.skip_pdf:

    ; ---- Mach-O: FE ED FA CE (32-bit BE), CE FA ED FE (32-bit LE)
    ;     FE ED FA CF (64-bit BE), CF FA ED FE (64-bit LE)
    ;     CA FE BA BE (fat universal)
    cmp     r8, 4
    jb      .skip_macho
    mov     eax, [r9]
    cmp     eax, 0xFEEDFACE
    je      .macho32
    cmp     eax, 0xCEFAEDFE
    je      .macho32
    cmp     eax, 0xFEEDFACF
    je      .macho64
    cmp     eax, 0xCFFAEDFE
    je      .macho64
    cmp     eax, 0xCAFEBABE
    je      .machofat
    jmp     .skip_macho
.macho32:
    lea     rdi, [fmt_macho32]
    jmp     .out
.macho64:
    lea     rdi, [fmt_macho64]
    jmp     .out
.machofat:
    lea     rdi, [fmt_machofat]
    jmp     .out
.skip_macho:

    ; ---- PE/MZ ('MZ') ------------------------------------------
    mov     ax, [r9]
    cmp     ax, 0x5A4D
    jne     .skip_mz
    lea     rdi, [fmt_mz]
    jmp     .out
.skip_mz:

.check_text_only:
    ; All printable ASCII or whitespace in the first N bytes -> "text"
    call    looks_like_text
    test    rax, rax
    jz      .unknown
    lea     rdi, [fmt_text]
    jmp     .out

.unknown:
    lea     rdi, [unknown_str]
.out:
    call    print_cstr
    ret

; ---- looks_like_text(0/1) --------------------------------------------
; Returns 1 in rax if every byte in buf[0..nread] is one of:
;   0x09 (tab), 0x0A (LF), 0x0D (CR), 0x20..0x7E printable
looks_like_text:
    mov     rcx, [nread]
    test    rcx, rcx
    jz      .no                      ; empty doesn't qualify
    lea     rdi, [buf]
.loop:
    mov     al, [rdi]
    inc     rdi
    cmp     al, 9
    je      .ok
    cmp     al, 10
    je      .ok
    cmp     al, 13
    je      .ok
    cmp     al, 0x20
    jb      .no
    cmp     al, 0x7E
    ja      .no
.ok:
    dec     rcx
    jnz     .loop
    mov     eax, 1
    ret
.no:
    xor     eax, eax
    ret

; ---- print_cstr -------------------------------------------------------
print_cstr:
    push    rdi
    mov     rsi, rdi
    mov     rcx, rdi
.scan:
    cmp     byte [rcx], 0
    je      .got
    inc     rcx
    jmp     .scan
.got:
    mov     rdx, rcx
    sub     rdx, rdi
    test    rdx, rdx
    jz      .done
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
.done:
    pop     rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
