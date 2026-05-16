include ../../common.mk

TARGETS := aesround

.PHONY: all clean test

all: $(TARGETS)

aesround: aesround.o
	$(LD) $(LDFLAGS) $< -o $@

aesround.o: aesround.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)
