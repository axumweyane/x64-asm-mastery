# 14 — elf-parser

A pure-asm `readelf`-style ELF64 inspector. Reads the file with one
`read(2)`, then walks the ELF / program / section headers from raw
offsets. The challenge adds a symbol-table dump (`.symtab` or
`.dynsym`).

## What you'll learn

- The full Elf64_Ehdr layout (class, data, OS-ABI, type, machine,
  entry, phoff, shoff, …).
- Program-header walk: iterating `e_phnum` records of `e_phentsize`
  bytes starting at `buf + e_phoff`.
- Section-header walk and how `.shstrtab` (named by `e_shstrndx`)
  supplies section names.
- Symbol-table walk and how `sh_link` of `.symtab` / `.dynsym` points
  to the matching string table.

## Files

| file              | builds         | what it does                          |
| ----------------- | -------------- | ------------------------------------- |
| `asmelf.asm`      | `asmelf`       | ELF header + ph + sh dump             |
| `challenge.asm`   | `asmelf_hard`  | adds full symbol-table dump          |

## Build & test

```bash
make
./test.sh
```

## Quick poke

```
$ ./asmelf /bin/ls
ELF Header
  Class:                 ELFCLASS64
  Data:                  little-endian (2's complement)
  ...
  Section name index:    30

Program Headers
  idx  type        offset       vaddr        filesz       memsz        flags  align
    0  PHDR     000000000040 000000000040 0000000002d8 0000000002d8 R-- 0000000000000008
    ...

Section Headers
  idx  type      flags   addr         offset       size         name
    1  PROGBITS -A- 000000000318 000000000318 00000000001c .interp
    ...
```

```
$ ./asmelf_hard /bin/ls
Symbol Tables
  in section #6
   idx  bind   type    shndx      value             size  name
     0 LOCAL   NOTYPE  UND   0000000000000000         0
     1 GLOBAL  FUNC    UND   0000000000000000         0 __ctype_toupper_loc
     2 GLOBAL  FUNC    UND   0000000000000000         0 getenv
     ...
```

Cross-check with `readelf -h /bin/ls`, `readelf -l /bin/ls`,
`readelf -S /bin/ls`, and `readelf --dyn-syms /bin/ls`.

See `notes.md` for the field-offset cheatsheets and the section-name /
symbol-name lookup mechanics.
