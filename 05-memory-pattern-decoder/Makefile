include ../common.mk

TARGETS := magicdec magicdec_hard

.PHONY: all clean test debug

all: $(TARGETS)

magicdec: magicdec.o
	$(LD) $(LDFLAGS) $< -o $@

magicdec.o: magicdec.asm
	$(NASM) $(NASMFLAGS) $< -o $@

magicdec_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: gdb --args ./magicdec /bin/ls ; (gdb) b classify ; r"
