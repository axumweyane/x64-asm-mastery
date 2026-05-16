# Lecture 14 — notes for GDB

## ELF in one paragraph

An ELF file is a header followed by two tables of metadata describing
the same content from different angles:

- **Program headers** describe **segments**: contiguous file ranges
  that get `mmap`ped into virtual memory at load time. The dynamic
  linker cares about these.
- **Section headers** describe **sections**: granular logical chunks
  (.text, .rodata, .symtab, …). The static linker cares about these.

A finished executable has both. A stripped one keeps program headers
(needed to run) and drops some sections.

## Field offsets used by this lecture

Elf64_Ehdr (64 bytes):

```
0   e_ident[16]
16  e_type      (REL/EXEC/DYN/CORE)
18  e_machine
20  e_version
24  e_entry      (virtual address of entry point)
32  e_phoff      (file offset of program header table)
40  e_shoff      (file offset of section header table)
48  e_flags
52  e_ehsize
54  e_phentsize, 56 e_phnum
58  e_shentsize, 60 e_shnum, 62 e_shstrndx
```

Elf64_Phdr (56 bytes):
```
0   p_type
4   p_flags  (R=4, W=2, X=1)
8   p_offset, 16 p_vaddr, 24 p_paddr
32  p_filesz, 40 p_memsz
48  p_align
```

Elf64_Shdr (64 bytes):
```
0   sh_name      (offset into section-name string table)
4   sh_type
8   sh_flags     (W=1, A=2, X=4, ...)
16  sh_addr, 24 sh_offset, 32 sh_size
40  sh_link, 44 sh_info
48  sh_addralign, 56 sh_entsize
```

Elf64_Sym (24 bytes):
```
0   st_name       (offset into linked strtab)
4   st_info       ((bind << 4) | type)
5   st_other
6   st_shndx
8   st_value
16  st_size
```

## How section names are stored

There's a dedicated section whose only job is to hold ASCIIZ section
names — `.shstrtab`. The ELF header field `e_shstrndx` tells you which
section index THAT is. Each section's `sh_name` is a byte offset into
`.shstrtab`'s content. So:

```
strtab = section_header[e_shstrndx]
strtab_base = file_base + strtab.sh_offset
for each section s:
    name = strtab_base + s.sh_name      // C string
```

## How symbols reference their strtab

The .symtab section has a `sh_link` field pointing to the section
index of its associated string table (.strtab). So you can have
multiple symbol tables each with their own string table. Most binaries
have:

- `.dynsym` → `.dynstr`     (dynamically-resolved symbols)
- `.symtab` → `.strtab`     (full debug symbols; absent if stripped)

## Compare against `readelf`

```bash
readelf -h /bin/ls
readelf -l /bin/ls
readelf -S /bin/ls
readelf --dyn-syms /bin/ls
```

Each section of asmelf's output corresponds to one of these flags.
asmelf_hard's symbol dump is equivalent to `readelf --dyn-syms`.

## Watching the walks in GDB

```bash
gdb --args ./asmelf /bin/ls
(gdb) b _start
(gdb) r
(gdb) layout asm
(gdb) ni
(gdb) p/x ((unsigned char[4])buf)
```

The interesting registers during the section-header walk:
- `r12` = number of section headers remaining
- `r13` = current section header pointer (advances by sh_entsize)
- `r14` = sh_entsize
- `r15` = base of .shstrtab content (for resolving names)
