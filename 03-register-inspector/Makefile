include ../common.mk

TARGETS := reginsp reginsp_hard

.PHONY: all clean test debug

all: $(TARGETS)

reginsp: reginsp.o
	$(LD) $(LDFLAGS) $< -o $@

reginsp.o: reginsp.asm
	$(NASM) $(NASMFLAGS) $< -o $@

reginsp_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: gdb ./reginsp ; (gdb) starti ; (gdb) layout asm ; (gdb) si"
