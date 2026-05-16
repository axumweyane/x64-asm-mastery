include ../common.mk

TARGETS := libasm_demo libasm_demo_hard

.PHONY: all clean test debug

all: $(TARGETS)

# --- basic: C driver calls asm library, asm calls C callback ---------
libasm_demo: libasm.o c_driver.o callback.o
	$(CC) $(CFLAGS) $^ -o $@

libasm.o: libasm.asm
	$(NASM) $(NASMFLAGS) $< -o $@

c_driver.o: c_driver.c libasm.h
	$(CC) $(CFLAGS) -c c_driver.c -o $@

callback.o: callback.c
	$(CC) $(CFLAGS) -c callback.c -o $@

# --- challenge: asm-only program that calls libc -------------------
libasm_demo_hard: challenge.o
	$(CC) $(CFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: gdb ./libasm_demo ; (gdb) b main ; r"
