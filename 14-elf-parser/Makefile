include ../common.mk

TARGETS := asmelf asmelf_hard

.PHONY: all clean test debug

all: $(TARGETS)

asmelf: asmelf.o
	$(LD) $(LDFLAGS) $< -o $@

asmelf.o: asmelf.asm
	$(NASM) $(NASMFLAGS) $< -o $@

asmelf_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: ./asmelf /bin/ls ; ./asmelf_hard /bin/ls"
