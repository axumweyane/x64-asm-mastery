include ../common.mk

TARGETS := ofcalc ofcalc_hard

.PHONY: all clean test debug

all: $(TARGETS)

ofcalc: ofcalc.o
	$(LD) $(LDFLAGS) $< -o $@

ofcalc.o: ofcalc.asm
	$(NASM) $(NASMFLAGS) $< -o $@

ofcalc_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: gdb --args ./ofcalc 0x7fffffffffffffff + 1 ; (gdb) b _start.do_add"
