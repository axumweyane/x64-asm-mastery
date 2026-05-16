include ../common.mk

TARGETS := floatviz floatviz_hard

.PHONY: all clean test debug

all: $(TARGETS)

floatviz: floatviz.o
	$(LD) $(LDFLAGS) $< -o $@

floatviz.o: floatviz.asm
	$(NASM) $(NASMFLAGS) $< -o $@

floatviz_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: gdb ./floatviz ; (gdb) starti ; (gdb) layout asm ; (gdb) si"
