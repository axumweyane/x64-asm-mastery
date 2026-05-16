include ../common.mk

# Four variants of hello-world + one harder challenge.
TARGETS := hello_syscall hello_libc hello_pie hello_inline hello_syscall_hard

.PHONY: all clean test debug
all: $(TARGETS)

# ---- variant 1: pure syscall ------------------------------------------
hello_syscall: hello_syscall.o
	$(LD) $(LDFLAGS) $< -o $@

hello_syscall.o: hello_syscall.asm
	$(NASM) $(NASMFLAGS) $< -o $@

# ---- variant 2: libc puts() -------------------------------------------
hello_libc: hello_libc.o
	$(CC) $(CFLAGS) $< -o $@

hello_libc.o: hello_libc.asm
	$(NASM) $(NASMFLAGS) $< -o $@

# ---- variant 3: PIE ---------------------------------------------------
# PIE needs the dynamic-linker stub even with no libc, otherwise the kernel
# won't run it. We set --dynamic-linker explicitly so this isn't magic.
hello_pie: hello_pie.o
	$(LD) -pie -e _start \
	    --dynamic-linker /lib64/ld-linux-x86-64.so.2 \
	    $< -o $@

hello_pie.o: hello_pie.asm
	$(NASM) $(NASMFLAGS) $< -o $@

# ---- variant 4: inline asm in C ---------------------------------------
hello_inline: hello_inline.c
	$(CC) $(CFLAGS) $< -o $@

# ---- challenge --------------------------------------------------------
hello_syscall_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

# ---- meta -------------------------------------------------------------
test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: gdb ./hello_syscall ; (gdb) starti ; (gdb) layout asm ; (gdb) si"
