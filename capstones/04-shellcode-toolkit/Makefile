include ../../common.mk

SC_BINS := exit42.bin execve.bin reverse_tcp.bin staged.bin

.PHONY: all clean test

all: sc_test $(SC_BINS)

sc_test: sc_test.c
	$(CC) -O0 -g -no-pie -Wall sc_test.c -o $@

%.bin: %.asm
	$(NASM) $(NASMFLAGS_BIN) $< -o $@

test: all
	./test.sh

clean:
	rm -f sc_test $(SC_BINS)
