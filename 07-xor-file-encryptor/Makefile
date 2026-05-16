include ../common.mk

TARGETS := xorcrypt xorcrypt_hard

.PHONY: all clean test debug

all: $(TARGETS)

xorcrypt: xorcrypt.o
	$(LD) $(LDFLAGS) $< -o $@

xorcrypt.o: xorcrypt.asm
	$(NASM) $(NASMFLAGS) $< -o $@

xorcrypt_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: strace -e trace=read,write,open,close ./xorcrypt key in out"
